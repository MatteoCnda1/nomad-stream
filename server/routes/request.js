// Demander un film ou une série absent de Plex (page « Demander ») : recherche TMDB, état de
// chaque titre (disponible, en cours, à demander) et demande, par Seerr (voir seerr.js).
// Sans SEERR_URL ni SEERR_API_KEY, la fonction est absente : { enabled: false } et 503.
// Musique (albums, singles, titres) : service du LXC 103 (music-requests.js), absent sans
// MUSIC_REQUEST_URL ni MUSIC_REQUEST_TOKEN ({ music: false }).
import express from "express";
import { POSTER_SIZES, SeerrError, isPosterFile } from "../seerr.js";
import { MusicRequestError, formatMusicResult, isCoverUrl } from "../music-requests.js";

const MAX_QUERY = 100;
const MAX_PAGE = 20;
const isTmdbId = (v) => /^\d{1,9}$/.test(String(v)) && Number(v) > 0;
const MUSIC_KINDS = new Set(["artist", "album", "single", "ep", "song"]);
const MUSIC_ID = { song: /^[A-Za-z0-9_-]{11}$/, artist: /^UC[A-Za-z0-9_-]{22}$/ };
const isMusicId = (kind, id) => typeof id === "string" && (MUSIC_ID[kind] || /^MPREb_[A-Za-z0-9_-]{5,40}$/).test(id);
const DISABLED = { enabled: false, search: async () => [] };

export function requestRoutes({ seerr, music = DISABLED, librarySearch = null, cache, imageBase = "https://image.tmdb.org" }) {
  const router = express.Router();

  // `service` : seerr (films, séries) ou music ; erreurs 4xx du service renvoyées telles quelles
  const handle = (fn, service = seerr, label = "Seerr") => async (req, res) => {
    if (!service.enabled) return res.status(503).json({ error: "Demandes non configurées sur ce serveur", enabled: false });
    try {
      await fn(req, res);
    } catch (error) {
      const known = error instanceof SeerrError || error instanceof MusicRequestError;
      const status = known && error.status >= 400 && error.status < 500 ? error.status : 502;
      if (status === 502) console.warn(`${label} :`, error.message);
      res.status(status).json({ error: error.message });
    }
  };
  const musicHandle = (fn) => handle(fn, music, "Musique");

  // Fiche d'une série (saisons et état de chacune), gardée 30 s
  const showDetail = async (tmdbId) => {
    const key = `show_${tmdbId}`;
    const cached = cache.get(key);
    if (cached) return cached;
    const show = await seerr.show(tmdbId);
    cache.set(key, show, 30);
    return show;
  };

  router.get("/api/request/status", (req, res) => res.json({ enabled: seerr.enabled, music: music.enabled }));

  router.get("/api/request/search", handle(async (req, res) => {
    const q = typeof req.query.q === "string" ? req.query.q.trim().slice(0, MAX_QUERY) : "";
    const page = Math.min(MAX_PAGE, Math.max(1, parseInt(req.query.page, 10) || 1));
    if (!q) return res.json({ page: 1, totalPages: 0, results: [] });
    const key = `search_${page}_${q.toLowerCase()}`;
    const cached = cache.get(key);
    if (cached) return res.json(cached);
    const result = await seerr.search(q, page);
    cache.set(key, result, 30);
    res.json(result);
  }));

  router.get("/api/request/show/:tmdbId", handle(async (req, res) => {
    if (!isTmdbId(req.params.tmdbId)) return res.status(400).json({ error: "tmdbId invalide" });
    res.json(await showDetail(Number(req.params.tmdbId)));
  }));

  // { type: "movie" | "show", tmdbId, seasons?: number[] } : seules les saisons encore à demander
  // partent (Seerr refuserait la demande entière pour une saison déjà là ou déjà demandée)
  router.post("/api/request", handle(async (req, res) => {
    const { type, tmdbId, seasons } = req.body || {};
    if (type !== "movie" && type !== "show") return res.status(400).json({ error: "type invalide (movie ou show)" });
    if (!isTmdbId(tmdbId)) return res.status(400).json({ error: "tmdbId invalide" });
    const id = Number(tmdbId);
    let wanted;
    if (type === "show") {
      if (!Array.isArray(seasons) || seasons.length === 0 || seasons.length > 200 || !seasons.every((n) => Number.isInteger(n) && n > 0)) {
        return res.status(400).json({ error: "Choisissez au moins une saison" });
      }
      const show = await showDetail(id);
      const open = new Set(show.seasons.filter((s) => s.status === "none").map((s) => s.number));
      wanted = [...new Set(seasons)].filter((n) => open.has(n)).sort((a, b) => a - b);
      if (wanted.length === 0) return res.status(409).json({ error: "Ces saisons sont déjà disponibles ou demandées" });
    }
    const result = await seerr.request({ type, tmdbId: id, seasons: wanted });
    // États changés : recherches et fiche relues chez Seerr
    cache.deletePrefix("search_");
    cache.delete(`show_${id}`);
    console.log(`Demande ${type === "movie" ? "film" : "série"} TMDB ${id}${wanted ? ` (saisons ${wanted.join(", ")})` : ""}, profil ${req.nomadProfile?.id || "aucun"} : ${result.status}`);
    res.status(201).json({ ...result, ...(wanted && { seasons: wanted }) });
  }));

  // --- Musique ---

  // Albums, singles, EP et titres ; ce que Plex a déjà est « disponible » (index de recherche,
  // attendu 3 s au plus : sans lui, seul l'état des demandes est connu). Gardé 10 s : l'état
  // d'un téléchargement change vite.
  router.get("/api/request/music/search", musicHandle(async (req, res) => {
    const q = typeof req.query.q === "string" ? req.query.q.trim().slice(0, MAX_QUERY) : "";
    if (!q) return res.json({ results: [] });
    const key = `music_${q.toLowerCase()}`;
    const cached = cache.get(key);
    if (cached) return res.json(cached);
    const [raw, index] = await Promise.all([music.search(q), librarySearch?.ready(3000).catch(() => null) ?? null]);
    const result = { results: raw.map((r) => formatMusicResult(r, index)) };
    cache.set(key, result, 10);
    res.json(result);
  }));

  // { kind: "artist" | "album" | "single" | "ep" | "song", id } : téléchargé dans l'ordre d'arrivée,
  // sans validation (tout profil peut demander)
  router.post("/api/request/music", musicHandle(async (req, res) => {
    const { kind, id } = req.body || {};
    if (!MUSIC_KINDS.has(kind)) return res.status(400).json({ error: "kind invalide (artist, album, single, ep ou song)" });
    if (!isMusicId(kind, id)) return res.status(400).json({ error: "id invalide" });
    const job = await music.request(kind, id);
    cache.deletePrefix("music_");
    console.log(`Demande musique ${kind} ${id}, profil ${req.nomadProfile?.id || "aucun"} : ${job?.status}`);
    res.status(201).json(formatMusicResult({ kind, id, title: job?.title, artist: job?.artist, request: job }, null));
  }));

  // Pochettes de YouTube Music relayées (hôtes contrôlés)
  router.get("/api/request/cover", async (req, res) => {
    const u = typeof req.query.u === "string" ? req.query.u : "";
    if (!isCoverUrl(u)) return res.status(400).end();
    try {
      const upstream = await fetch(u, { signal: AbortSignal.timeout(10000), redirect: "error" });
      const contentType = upstream.headers.get("content-type") || "";
      if (!upstream.ok || !contentType.startsWith("image/")) return res.status(502).end();
      res.set({ "Content-Type": contentType, "Cache-Control": "public, max-age=604800, immutable" });
      res.end(Buffer.from(await upstream.arrayBuffer()));
    } catch {
      res.status(502).end();
    }
  });

  // Affiches TMDB relayées (taille et nom de fichier contrôlés : pas d'autre page de TMDB)
  router.get("/api/request/poster/:size/:file", async (req, res) => {
    const { size, file } = req.params;
    if (!POSTER_SIZES.has(size) || !isPosterFile(file)) return res.status(400).end();
    try {
      const upstream = await fetch(`${imageBase.replace(/\/+$/, "")}/t/p/${size}/${file}`, { signal: AbortSignal.timeout(10000) });
      const contentType = upstream.headers.get("content-type") || "";
      if (!upstream.ok || !contentType.startsWith("image/")) return res.status(upstream.ok ? 502 : upstream.status).end();
      res.set({ "Content-Type": contentType, "Cache-Control": "public, max-age=604800, immutable" });
      res.end(Buffer.from(await upstream.arrayBuffer()));
    } catch {
      res.status(502).end();
    }
  });

  return router;
}
