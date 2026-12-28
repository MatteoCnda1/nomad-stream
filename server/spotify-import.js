// Import d'une playlist Spotify dans un profil (voir spotify.js pour la lecture de Spotify et
// spotify-playlist.js pour ce que Nomad retient et l'ordre des titres).
//
// 1. Les titres déjà dans la bibliothèque sont mis dans la playlist, dans l'ordre Spotify
//    (rapprochement : matchLibraryTrack, comme la disponibilité de la page « Demander »).
// 2. Les autres partent au service de musique du LXC 103 en un seul lot (kind « tracks »,
//    id sp_<id Spotify>) : il cherche chacun sur YouTube Music et le télécharge, lentement.
// 3. Chaque titre téléchargé est rangé à sa place dans la playlist dès que l'index de la
//    bibliothèque le voit : à chaque consultation de l'avancement (les applis la demandent
//    pendant qu'elles affichent la playlist), et toutes les 5 minutes sinon (sweep).
// 4. Importer à nouveau le même lien met à jour la même playlist (identifiant Spotify retenu).
import { parsePlaylistId, spotifyCoverPath, SpotifyError } from "./spotify.js";
import { matchLibraryTrack } from "./music-requests.js";
import { insertArrived, layoutUpdate, spotifyProgress } from "./spotify-playlist.js";

const lotId = (spotifyId) => `sp_${spotifyId}`;
const REBUILD_EVERY_MS = 60 * 1000; // index reconstruit au plus une fois par minute pour l'import
const STALE_INDEX_MS = 3 * 60 * 1000;

// Élément de l'index → titre de playlist (comme addTrackToPlaylist de l'appli web)
function playlistTrack(item) {
  return {
    id: item.id,
    key: item.key,
    type: "track",
    title: item.title,
    parentTitle: item.parentTitle,
    grandparentTitle: item.grandparentTitle,
    originalTitle: item.originalTitle,
    thumb: item.thumb,
    parentThumb: item.parentThumb,
    grandparentThumb: item.grandparentThumb,
    duration: item.duration,
    durationMinutes: item.durationMinutes || Math.round((item.duration || 0) / 60000),
    partKey: item.partKey,
    partId: item.partId || /^\/library\/parts\/(\d+)\//.exec(item.partKey || "")?.[1] || null,
    genres: item.genres || [],
    addedAt: Date.now(),
  };
}

export function createSpotifyImports({ userData, librarySearch, music, spotify }) {
  const lastDone = new Map(); // lot -> titres faits au dernier passage
  let lastRebuild = 0;

  async function library() {
    const index = await librarySearch.ready(8000).catch(() => null);
    if (!index) throw new SpotifyError("La bibliothèque n'est pas encore prête, réessayez dans un instant", 503);
    return index;
  }

  async function read(input) {
    const id = parsePlaylistId(input);
    if (!id) throw new SpotifyError("Lien invalide : collez le lien d'une playlist (open.spotify.com/playlist/…)", 400);
    return spotify.getPlaylist(id);
  }

  const matchAll = (index, tracks) => {
    const found = new Map();
    for (const t of tracks) {
      const item = matchLibraryTrack(index, t);
      if (item) found.set(t.sid, item);
    }
    return found;
  };

  // Aperçu avant import : nom, pochette, nombre de titres et combien sont déjà dans Nomad
  async function preview(pid, input) {
    const [sp, index] = await Promise.all([read(input), library()]);
    const found = matchAll(index, sp.tracks);
    const doc = await userData.getData(pid);
    const existing = doc.playlists.find((p) => p.spotify?.id === sp.id);
    const wanted = new Set(sp.tracks.map((t) => t.sid));
    for (const t of existing?.tracks || []) if (t.spotifyId && !t.unavailable && wanted.has(t.spotifyId)) found.set(t.spotifyId, t);
    return {
      id: sp.id,
      url: sp.url,
      name: sp.name,
      owner: sp.owner,
      cover: spotifyCoverPath(sp.cover),
      readable: sp.tracks.length,
      total: sp.total,
      truncated: sp.truncated,
      inLibrary: found.size,
      missing: sp.tracks.length - found.size,
      canDownload: music.enabled,
      existing: existing ? { id: existing.id, title: existing.title } : null,
    };
  }

  // Import, ou mise à jour de la playlist déjà importée depuis ce lien
  async function importPlaylist(pid, input) {
    const [sp, index] = await Promise.all([read(input), library()]);
    const found = matchAll(index, sp.tracks);
    // Titres déjà rangés dans la playlist importée (arrivés par téléchargement, durée parfois
    // différente de celle de Spotify) : déjà là, rien à redemander
    const before = (await userData.getData(pid)).playlists.find((p) => p.spotify?.id === sp.id);
    const wanted = new Set(sp.tracks.map((t) => t.sid));
    for (const t of before?.tracks || []) {
      if (t.spotifyId && !t.unavailable && wanted.has(t.spotifyId) && !found.has(t.spotifyId)) found.set(t.spotifyId, t);
    }
    const missing = sp.tracks.filter((t) => !found.has(t.sid));
    let requested = false;
    let lotError = null;
    if (missing.length && music.enabled) {
      try {
        await music.requestTracks(
          lotId(sp.id),
          sp.name,
          missing.map((t) => ({ ref: t.sid, title: t.title, artists: t.artists, durationMs: t.durationMs })),
        );
        requested = true;
      } catch (e) {
        lotError = e.message;
        console.warn("Import Spotify : demande de téléchargement refusée :", e.message);
      }
    }
    let created = false;
    const playlist = await userData.changePlaylist(pid, (playlists) => {
      const prev = playlists.find((p) => p.spotify?.id === sp.id);
      created = !prev;
      const now = Date.now();
      const rev = (prev?.spotify.rev || 0) + 1;
      const order = sp.tracks.map((t) => t.sid);
      const available = new Map([...found].map(([sid, item]) => [sid, item.spotifyId ? item : playlistTrack(item)]));
      const tracks = prev
        ? layoutUpdate(prev.tracks, order, available)
        : order.filter((sid) => available.has(sid)).map((sid) => ({ ...available.get(sid), spotifyId: sid }));
      const known = new Map((prev?.spotify.tracks || []).map((t) => [t.sid, t]));
      const placedBefore = new Set((prev?.tracks || []).map((t) => t.spotifyId).filter(Boolean));
      const meta = sp.tracks.map((t) => ({
        sid: t.sid,
        title: t.title,
        artists: t.artists,
        durationMs: t.durationMs,
        status: found.has(t.sid) ? "ok" : requested ? "pending" : music.enabled ? "failed" : "missing",
        rev: found.has(t.sid) ? (placedBefore.has(t.sid) ? known.get(t.sid)?.rev ?? rev : rev) : undefined,
        source: found.has(t.sid) ? known.get(t.sid)?.source : undefined, // « FLAC · Soulseek » s'il a été téléchargé
      }));
      return {
        ...(prev || {
          id: `pl_${now}_${Math.random().toString(36).slice(2, 8)}`,
          title: sp.name,
          description: `Importée de Spotify${sp.owner ? ` · ${sp.owner}` : ""}`,
          createdAt: now,
        }),
        updatedAt: now,
        coverArt: spotifyCoverPath(sp.cover) ?? prev?.coverArt,
        tracks,
        spotify: { id: sp.id, name: sp.name, owner: sp.owner, cover: sp.cover, total: sp.total, truncated: sp.truncated, syncedAt: now, rev, tracks: meta },
      };
    });
    lastDone.delete(lotId(sp.id));
    console.log(
      `🎧 Playlist Spotify ${sp.id} ${created ? "importée" : "mise à jour"} (profil ${pid}) : ${found.size}/${sp.tracks.length} dans la bibliothèque, ${requested ? missing.length : 0} demandé(s)`,
    );
    return { playlist, created, progress: spotifyProgress(playlist.spotify), error: lotError };
  }

  // Avancement d'une playlist importée : états du lot, titres arrivés dans la bibliothèque
  async function refresh(pid, plid) {
    const doc = await userData.getData(pid);
    const pl = doc.playlists.find((p) => p.id === plid);
    if (!pl?.spotify) throw new SpotifyError("Cette playlist ne vient pas de Spotify", 404);
    const pending = pl.spotify.tracks.filter((t) => t.status === "pending");
    if (!pending.length) return { playlist: pl, progress: spotifyProgress(pl.spotify), job: null };

    const lot = lotId(pl.spotify.id);
    // undefined : service injoignable (rien à conclure) ; null : lot inconnu du service
    const job = music.enabled ? await music.job("tracks", lot).catch(() => undefined) : undefined;
    const items = new Map((job?.items || []).map((i) => [i.ref, i]));
    const done = (job?.items || []).filter((i) => i.status === "done" || i.status === "present").length;
    let index = await librarySearch.ready(3000).catch(() => null);
    // Titres arrivés depuis le dernier passage, ou index trop vieux pour les voir : reconstruit
    // (en arrière-plan ; le passage suivant en profite)
    const grew = done > (lastDone.get(lot) ?? 0);
    lastDone.set(lot, done);
    if (done && index && (grew || Date.now() - index.builtAt > STALE_INDEX_MS) && Date.now() - lastRebuild > REBUILD_EVERY_MS) {
      lastRebuild = Date.now();
      librarySearch.rebuild().catch((e) => console.error("Index de recherche :", e.message));
    }

    const status = new Map();
    const arrived = new Map();
    const source = new Map(); // source et qualité des titres téléchargés (« FLAC · Soulseek »)
    for (const t of pending) {
      const item = items.get(t.sid);
      // Titre tel que téléchargé (YouTube Music) : sa durée peut différer de celle de Spotify
      const got = item?.got ? { title: item.got.title, artists: [item.got.artist] } : null;
      const match = index && (matchLibraryTrack(index, t) || (got && matchLibraryTrack(index, got)));
      if (match) {
        arrived.set(t.sid, playlistTrack(match));
        status.set(t.sid, "ok");
        if (item?.source) source.set(t.sid, String(item.source).slice(0, 40));
      } else if (item?.status === "notfound") status.set(t.sid, "notfound");
      else if (item?.status === "failed") status.set(t.sid, "failed");
      // Lot arrêté (YouTube bloque) ou oublié par le service : à refaire par une mise à jour
      else if (job === null || (job?.status === "failed" && (!item || item.status === "queued"))) status.set(t.sid, "failed");
    }
    if (!status.size) return { playlist: pl, progress: spotifyProgress(pl.spotify), job: job ? { status: job.status, error: job.error } : null };

    const playlist = await userData.changePlaylist(pid, (playlists) => {
      const cur = playlists.find((p) => p.id === plid);
      if (!cur?.spotify || cur.spotify.id !== pl.spotify.id) return null;
      const rev = cur.spotify.rev + 1;
      const tracks = cur.spotify.tracks.map((t) =>
        t.status === "pending" && status.has(t.sid)
          ? { ...t, status: status.get(t.sid), rev: status.get(t.sid) === "ok" ? rev : undefined, source: source.get(t.sid) }
          : t,
      );
      const placed = new Map([...arrived].filter(([sid]) => tracks.find((t) => t.sid === sid)?.rev === rev));
      return {
        ...cur,
        tracks: insertArrived(cur.tracks, tracks.map((t) => t.sid), placed),
        spotify: { ...cur.spotify, rev, tracks },
      };
    });
    if (arrived.size) console.log(`🎧 Playlist ${plid} (profil ${pid}) : ${arrived.size} titre(s) arrivé(s) dans la bibliothèque`);
    const current = playlist || pl;
    return { playlist: current, progress: spotifyProgress(current.spotify), job: job ? { status: job.status, error: job.error } : null };
  }

  // Toutes les playlists importées qui attendent des titres (appelé toutes les 5 minutes)
  async function sweep() {
    for (const profile of await userData.listProfiles()) {
      const doc = await userData.getData(profile.id).catch(() => null);
      for (const pl of doc?.playlists || []) {
        if (!pl.spotify?.tracks.some((t) => t.status === "pending")) continue;
        await refresh(profile.id, pl.id).catch((e) => console.warn(`Import Spotify (${pl.id}) :`, e.message));
      }
    }
  }

  return { preview, importPlaylist, refresh, sweep };
}
