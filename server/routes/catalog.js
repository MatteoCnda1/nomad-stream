// Catalogue : statut, accueil, listes (films, séries, artistes), fiches détaillées et rapport
// de progression (scrobble). La recherche est dans routes/search.js.
import express from "express";
import { SECTIONS, PLEX_WEB_PROFILE, plexClientId, fetchPlex, formatMediaItem, formatListItem, formatTrack, episodesAfter, creditsStart } from "../plex.js";
import { isNumericId } from "../validate.js";
import { partMissing, preferExistingMedia } from "../availability.js";
import { SHOW_KINDS, matchesKind, isAnime, genreKind } from "../anime.js";
import { arcTableFor, assignArcs } from "../arcs.js";

// Séries demandées à Plex pour les rangées de l'accueil : assez pour remplir à la fois
// « Séries récentes » et « Animés récents » (12 chacune) quand l'un des deux domine les ajouts
const RECENT_SHOWS_FETCH = 48;
const RECENT_MAX = 12;

// Sans `availability` (tests, passerelle sans accès aux fichiers) : rien n'est masqué
const NO_FILTER = { filter: async (items) => items, hiddenMovieCount: async () => 0 };

export function catalogRoutes({ plex, cache, availability = NO_FILTER, progress = null }) {
  const { plexFetch, plexUrl } = plex;
  const router = express.Router();

  // Liste paginée d'une bibliothèque (Cache `ttl` secondes)
  const sectionList = (name, section, ttl, defaultLimit) => async (req, res) => {
    const offset = parseInt(req.query.offset) || 0;
    const limit = parseInt(req.query.limit) || defaultLimit;
    const sort = req.query.sort || "titleSort:asc";
    const cacheKey = `${name}_${offset}_${limit}_${sort}`;

    const cached = cache.get(cacheKey);
    if (cached) return res.json(cached);

    try {
      const data = await plexFetch(`/library/sections/${section}/all?sort=${encodeURIComponent(sort)}&X-Plex-Container-Start=${offset}&X-Plex-Container-Size=${limit}`);
      // Films sans fichier retirés ; le total l'est aussi, sinon la liste réclamerait sans fin
      // les éléments manquants (pages numérotées côté Plex, inchangées)
      const hiddenCount = section === SECTIONS.movies ? await availability.hiddenMovieCount() : 0;
      const totalSize = Math.max(0, (data.MediaContainer?.totalSize || 0) - hiddenCount);
      const items = await availability.filter((data.MediaContainer?.Metadata || []).map(formatListItem));

      const result = {
        items,
        offset,
        limit,
        totalSize,
      };
      cache.set(cacheKey, result, ttl);
      res.json(result);
    } catch (error) {
      res.status(500).json({ error: error.message });
    }
  };

  // Toute la bibliothèque de séries dans l'ordre `sort` (Cache 60s), pour les listes filtrées
  // (animés, séries) : Plex ne connaît pas cette règle, on filtre et on pagine ici. Environ 200
  // séries : une seule requête, partagée par les demandes simultanées.
  // Séries ayant le genre « Animation » ou « Anime », genres complets (la liste /all les tronque,
  // voir anime.js) : filtre de genre de Plex, 3 requêtes, cache 5 min. Échec : null (règle de repli).
  let pendingGenres = null;
  const genreSets = () => {
    const cached = cache.get("show_genre_sets");
    if (cached) return Promise.resolve(cached);
    if (pendingGenres) return pendingGenres;
    pendingGenres = (async () => {
      const dirs = (await plexFetch(`/library/sections/${SECTIONS.shows}/genre?type=2`)).MediaContainer?.Directory || [];
      const sets = { animation: new Set(), anime: new Set() };
      for (const d of dirs) {
        const kind = genreKind(d.title);
        if (!kind) continue;
        const data = await plexFetch(`/library/sections/${SECTIONS.shows}/all?type=2&genre=${encodeURIComponent(d.key)}`);
        for (const m of data.MediaContainer?.Metadata || []) sets[kind].add(String(m.ratingKey));
      }
      cache.set("show_genre_sets", sets, 300);
      return sets;
    })()
      .catch((e) => {
        console.warn("Genres des séries :", e.message);
        return null;
      })
      .finally(() => (pendingGenres = null));
    return pendingGenres;
  };
  // Séries Plex brutes → mises en forme, `anime` calculé avec les genres complets
  const formatShows = async (raw, format) => {
    const sets = await genreSets();
    return raw.map((item) => {
      const formatted = format(item);
      return formatted && item.type === "show" ? { ...formatted, anime: isAnime(item, sets) } : formatted;
    });
  };

  const pendingShows = new Map();
  const allShows = (sort) => {
    const cacheKey = `shows_all_${sort}`;
    const cached = cache.get(cacheKey);
    if (cached) return Promise.resolve(cached);
    if (pendingShows.has(cacheKey)) return pendingShows.get(cacheKey);
    const pending = plexFetch(`/library/sections/${SECTIONS.shows}/all?type=2&sort=${encodeURIComponent(sort)}`)
      .then(async (data) => {
        const items = await formatShows(data.MediaContainer?.Metadata || [], formatListItem);
        cache.set(cacheKey, items, 60);
        return items;
      })
      .finally(() => pendingShows.delete(cacheKey));
    pendingShows.set(cacheKey, pending);
    return pending;
  };

  // Séries ou animés seulement (?kind=series|anime), paginés après le filtre
  const showsByKind = async (req, res) => {
    const { kind } = req.query;
    if (!SHOW_KINDS.has(kind)) return res.status(400).json({ error: "kind invalide (anime ou series)" });
    const offset = Math.max(0, parseInt(req.query.offset) || 0);
    const limit = Math.max(0, parseInt(req.query.limit) || 30);
    const sort = req.query.sort || "titleSort:asc";
    try {
      const matching = (await allShows(sort)).filter((show) => matchesKind(show, kind));
      res.json({ items: matching.slice(offset, offset + limit), offset, limit, totalSize: matching.length });
    } catch (error) {
      res.status(500).json({ error: error.message });
    }
  };

  // Épisodes de « Continuer la lecture » : animé ou non selon leur série (filtre de l'accueil,
  // fiche ouverte dans le bon onglet). Liste des séries indisponible : rien n'est indiqué.
  const markAnimeEpisodes = async (items) => {
    if (!items.some((i) => i.type === "episode" && i.showId)) return items;
    const shows = await allShows("titleSort:asc").catch(() => null);
    if (!shows) return items;
    const anime = new Set(shows.filter((show) => show.anime).map((show) => show.id));
    return items.map((i) => (i.type === "episode" && i.showId ? { ...i, anime: anime.has(i.showId) } : i));
  };

  // 1. Statut & Infos du serveur (Cache 15s)
  router.get("/api/status", async (req, res) => {
    const cached = cache.get("api_status");
    if (cached) return res.json(cached);

    try {
      const data = await plexFetch("/");
      const serverName = data.MediaContainer?.friendlyName || "Plex Nomad Server";
      const result = {
        status: "online",
        serverName,
        plexUrl: plex.url,
        version: data.MediaContainer?.version,
      };
      cache.set("api_status", result, 15);
      res.json(result);
    } catch (error) {
      res.status(502).json({ status: "error", message: error.message });
    }
  });

  // 2. Hubs d'accueil (Cache 30s)
  router.get("/api/hubs", async (req, res) => {
    // Profil à progression propre (#39) : son « Continuer la lecture » à la place de celui de Plex
    const send = async (result) => {
      if (!req.nomadProfile?.private || !progress) return res.json(result);
      const onDeck = await progress.onDeck(req.nomadProfile.id).catch((e) => {
        console.warn("Continuer la lecture du profil :", e.message);
        return [];
      });
      res.json({ ...result, onDeck: await markAnimeEpisodes(onDeck) });
    };
    const cached = cache.get("api_hubs");
    if (cached) return send(cached);

    try {
      const [onDeckRes, moviesRes, showsRes, musicRes] = await Promise.allSettled([
        plexFetch("/library/onDeck"),
        plexFetch(`/library/sections/${SECTIONS.movies}/recentlyAdded?X-Plex-Container-Start=0&X-Plex-Container-Size=12`),
        // recentlyAdded renvoie des épisodes pour une bibliothèque de séries : on demande les séries
        // elles-mêmes, triées par date d'ajout de leur dernier épisode
        plexFetch(`/library/sections/${SECTIONS.shows}/all?type=2&sort=episode.addedAt:desc&X-Plex-Container-Start=0&X-Plex-Container-Size=${RECENT_SHOWS_FETCH}`),
        plexFetch(`/library/sections/${SECTIONS.music}/recentlyAdded?X-Plex-Container-Start=0&X-Plex-Container-Size=12`),
      ]);

      // Plex ne répond pas du tout : une erreur (« Réessayer »), pas un accueil vide
      const results = [onDeckRes, moviesRes, showsRes, musicRes];
      if (results.every((r) => r.status === "rejected")) {
        return res.status(503).json({ error: "Plex ne répond pas. Réessayez dans un instant." });
      }

      const items = (r, max) =>
        r.status === "fulfilled" ? (r.value.MediaContainer?.Metadata || []).slice(0, max).map(formatMediaItem) : [];

      const shows =
        showsRes.status === "fulfilled"
          ? await formatShows((showsRes.value.MediaContainer?.Metadata || []).slice(0, RECENT_SHOWS_FETCH), formatMediaItem)
          : [];
      const result = {
        onDeck: await markAnimeEpisodes(await availability.filter(items(onDeckRes))),
        recentMovies: await availability.filter(items(moviesRes)),
        // Animés et séries mêlés, comme avant : appli télé et appli Apple
        recentShows: shows.slice(0, RECENT_MAX),
        recentSeries: shows.filter((show) => matchesKind(show, "series")).slice(0, RECENT_MAX),
        recentAnime: shows.filter((show) => matchesKind(show, "anime")).slice(0, RECENT_MAX),
        recentMusic: items(musicRes),
      };
      // Réponse partielle : pas gardée, pour retrouver l'accueil complet dès la demande suivante
      if (results.every((r) => r.status === "fulfilled")) cache.set("api_hubs", result, 30);
      await send(result);
    } catch (error) {
      res.status(500).json({ error: error.message });
    }
  });

  // 3. Films (Cache 60s)
  router.get("/api/movies", sectionList("movies", SECTIONS.movies, 60, 30));

  // 4. Séries (Cache 60s). Sans `kind`, toute la bibliothèque, animés compris (appli télé,
  // appli Apple) ; avec `kind`, les séries ou les animés seulement.
  const allShowsList = sectionList("shows", SECTIONS.shows, 60, 30);
  router.get("/api/shows", (req, res) => (req.query.kind === undefined ? allShowsList(req, res) : showsByKind(req, res)));

  // 5. Détail d'une Série avec ses Saisons et Épisodes (Cache 120s)
  router.get("/api/shows/:id", async (req, res) => {
    const showId = req.params.id;
    if (!isNumericId(showId)) return res.status(400).json({ error: "id invalide" });
    const cacheKey = `show_detail_${showId}`;
    const cached = cache.get(cacheKey);
    if (cached) return res.json(cached);

    try {
      const [showData, seasonsData, episodesData] = await Promise.all([
        // includeGuids : identifiant TheTVDB de la série, pour ses arcs (arcs.js)
        plexFetch(`/library/metadata/${showId}?includeGuids=1`),
        plexFetch(`/library/metadata/${showId}/children`),
        plexFetch(`/library/metadata/${showId}/allLeaves`),
      ]);

      const rawShow = showData.MediaContainer?.Metadata?.[0];
      const [show] = await formatShows([rawShow], formatMediaItem);
      const seasons = (seasonsData.MediaContainer?.Metadata || []).map((s) => ({
        id: s.ratingKey,
        key: s.key,
        title: s.title,
        seasonNumber: s.index,
        episodeCount: s.leafCount,
        thumb: s.thumb ? `/api/image?path=${encodeURIComponent(s.thumb)}&width=300&height=450` : show.thumb,
      }));
      let episodes = await availability.filter((episodesData.MediaContainer?.Metadata || []).map(formatMediaItem));

      // Série rangée par arcs (One Piece) : arc de chaque épisode et liste des arcs présents
      const arcTable = arcTableFor(rawShow);
      let arcs;
      if (arcTable) ({ episodes, arcs } = assignArcs(arcTable, episodes));

      const result = {
        show,
        seasons,
        episodes,
        ...(arcs && { arcs }),
      };
      cache.set(cacheKey, result, 120);
      res.json(result);
    } catch (error) {
      res.status(500).json({ error: error.message });
    }
  });

  // 6. Musique (Artistes) (Cache 120s)
  router.get("/api/music/artists", sectionList("music_artists", SECTIONS.music, 120, 40));

  // 7. Détail d'un Artiste avec ses Albums (Cache 120s)
  router.get("/api/music/artists/:id", async (req, res) => {
    const artistId = req.params.id;
    if (!isNumericId(artistId)) return res.status(400).json({ error: "id invalide" });
    const cacheKey = `artist_detail_${artistId}`;
    const cached = cache.get(cacheKey);
    if (cached) return res.json(cached);

    try {
      const [artistData, albumsData] = await Promise.all([
        plexFetch(`/library/metadata/${artistId}`),
        plexFetch(`/library/metadata/${artistId}/children`),
      ]);

      const artist = formatMediaItem(artistData.MediaContainer?.Metadata?.[0]);
      const albums = (albumsData.MediaContainer?.Metadata || []).map(formatListItem);

      const result = {
        artist,
        albums,
      };
      cache.set(cacheKey, result, 120);
      res.json(result);
    } catch (error) {
      res.status(500).json({ error: error.message });
    }
  });

  // 8. Détail d'un Album avec ses Pistes (Cache 120s)
  router.get("/api/music/albums/:id", async (req, res) => {
    const albumId = req.params.id;
    if (!isNumericId(albumId)) return res.status(400).json({ error: "id invalide" });
    const cacheKey = `album_detail_${albumId}`;
    const cached = cache.get(cacheKey);
    if (cached) return res.json(cached);

    try {
      const [albumData, tracksData] = await Promise.all([
        plexFetch(`/library/metadata/${albumId}`),
        plexFetch(`/library/metadata/${albumId}/children`),
      ]);

      const album = formatMediaItem(albumData.MediaContainer?.Metadata?.[0]);
      const tracks = (tracksData.MediaContainer?.Metadata || []).map(formatTrack);

      const result = {
        album,
        tracks,
      };
      cache.set(cacheKey, result, 120);
      res.json(result);
    } catch (error) {
      res.status(500).json({ error: error.message });
    }
  });

  // 10. Détail complet d'un média (Streams audio, sous-titres, etc.) (Cache 300s)
  router.get("/api/metadata/:id", async (req, res) => {
    const id = req.params.id;
    if (!isNumericId(id)) return res.status(400).json({ error: "id invalide" });
    const cacheKey = `metadata_${id}`;
    const cached = cache.get(cacheKey);
    if (cached) return res.json(cached);

    try {
      // checkFiles : Plex vérifie que le fichier est encore sur le disque (une fiche peut survivre
      // à un fichier perdu ou déplacé tant que la bibliothèque n'a pas été réanalysée)
      // includeMarkers : début du générique de fin, pour proposer l'épisode suivant à ce moment-là
      const data = await plexFetch(`/library/metadata/${id}?checkFiles=1&includeMarkers=1`);
      const item = data.MediaContainer?.Metadata?.[0];
      if (!item) return res.status(404).json({ error: "Item not found" });
      const mediaIndex = preferExistingMedia(item);

      const formatted = formatMediaItem(item);
      const media = item.Media?.[0];
      const part = media?.Part?.[0];

      // Extraire les flux audio et sous-titres
      const streams = part?.Stream || [];
      const audioStreams = streams
        .filter((s) => s.streamType === 2)
        .map((s) => ({
          id: s.id,
          index: s.index,
          language: s.language || "Inconnu",
          languageCode: s.languageCode || "und",
          title: s.displayTitle || s.extendedDisplayTitle || s.language || "Audio",
          codec: s.codec,
          channels: s.channels,
          selected: s.selected === true || s.selected === 1,
        }));

      const subtitleStreams = streams
        .filter((s) => s.streamType === 3)
        .map((s) => ({
          id: s.id,
          index: s.index,
          language: s.language || "Inconnu",
          languageCode: s.languageCode || "und",
          title: s.displayTitle || s.extendedDisplayTitle || s.language || "Sous-titres",
          codec: s.codec,
          selected: s.selected === true || s.selected === 1,
          forced: s.forced === true || s.forced === 1,
        }));

      // URL de flux direct (MP4/MKV) ou HLS
      const directStreamUrl = `/api/stream/file?key=${encodeURIComponent(part?.key)}`;
      const hlsStreamUrl = `/api/stream/hls/start.m3u8?id=${id}`;

      const result = {
        ...formatted,
        // Fichier absent du disque : la lecture et le téléchargement sont impossibles
        missing: partMissing(part),
        mediaIndex,
        creditsStart: creditsStart(item),
        audioStreams,
        subtitleStreams,
        directStreamUrl,
        hlsStreamUrl,
      };
      cache.set(cacheKey, result, 300);
      res.json(result);
    } catch (error) {
      res.status(500).json({ error: error.message });
    }
  });

  // 10 bis. Épisode suivant d'un épisode (proposé à la fin de la lecture), en sautant ceux dont le
  // fichier a disparu ; { next: null } pour le dernier épisode, un film ou une musique
  router.get("/api/metadata/:id/next", async (req, res) => {
    const id = req.params.id;
    if (!isNumericId(id)) return res.status(400).json({ error: "id invalide" });
    try {
      const following = (await episodesAfter(plexFetch, id)).slice(0, 10).map(formatMediaItem);
      const [next] = await availability.filter(following);
      res.json({ next: next ?? null });
    } catch (error) {
      res.status(500).json({ error: error.message });
    }
  });

  // 11. Reporting Timeline (Scrobble / Reprise de lecture synchronisée avec Plex)
  router.post("/api/timeline", async (req, res) => {
    try {
      const { ratingKey, key, state, time, duration, client, type } = req.body;
      if (!isNumericId(String(ratingKey))) return res.status(400).json({ error: "ratingKey invalide" });
      // Profil à progression propre (#39) : gardée par la passerelle, Plex n'en sait rien. La
      // musique n'a pas de position de reprise : rien à garder.
      if (req.nomadProfile?.private && progress) {
        if (type !== "track") await progress.record(req.nomadProfile.id, { ratingKey: String(ratingKey), state, time, duration });
        return res.json({ success: true, profile: true });
      }
      // state: 'playing', 'paused', 'stopped'
      const url = plexUrl("/:/timeline", {
        ratingKey: String(ratingKey),
        key: key || `/library/metadata/${ratingKey}`,
        state: state || "playing",
        time: String(Math.round(time || 0)),
        duration: String(Math.round(duration || 0)),
        ...PLEX_WEB_PROFILE,
      }, plexClientId(client));
      await fetchPlex(url, { timeoutMs: 10000, retries: 1 });
      // Invalider les caches qui contiennent la position de reprise (sinon "Reprendre" repart d'un point ancien)
      cache.delete("api_hubs");
      cache.delete(`metadata_${ratingKey}`);
      cache.deletePrefix("show_detail_");
      res.json({ success: true });
    } catch (error) {
      res.status(500).json({ error: error.message });
    }
  });

  return router;
}
