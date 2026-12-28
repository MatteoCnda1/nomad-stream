// Import de playlists Spotify dans un profil (voir spotify-import.js).
import express from "express";
import { isPlaylistId, isProfileId } from "../userdata.js";
import { isSpotifyCoverUrl, SpotifyError } from "../spotify.js";

export function spotifyRoutes({ userData, imports }) {
  const router = express.Router();

  // Profil existant, sinon 404 ; erreurs annoncées (4xx, 502, 503) renvoyées telles quelles
  const profile = (fn) => async (req, res) => {
    try {
      const { pid } = req.params;
      if (!isProfileId(pid) || !(await userData.exists(pid))) return res.status(404).json({ error: "Profil introuvable" });
      await fn(req, res, pid);
    } catch (error) {
      if (error instanceof SpotifyError || error.status) return res.status(error.status || 502).json({ error: error.message });
      console.error("Import Spotify :", error.message);
      res.status(500).json({ error: "Import impossible pour l'instant" });
    }
  };
  const link = (v) => (typeof v === "string" ? v.slice(0, 500) : "");

  // Aperçu : { id, name, owner, cover, readable, total, truncated, inLibrary, missing, canDownload, existing }
  router.get("/api/profiles/:pid/spotify/preview", profile(async (req, res, pid) => {
    res.json(await imports.preview(pid, link(req.query.url)));
  }));

  // Import ou mise à jour : { playlist, created, progress, error }
  router.post("/api/profiles/:pid/spotify/import", profile(async (req, res, pid) => {
    const result = await imports.importPlaylist(pid, link(req.body?.url));
    res.status(result.created ? 201 : 200).json(result);
  }));

  // Avancement d'une playlist importée (titres arrivés rangés au passage) : { playlist, progress, job }
  router.get("/api/profiles/:pid/playlists/:plid/spotify", profile(async (req, res, pid) => {
    if (!isPlaylistId(req.params.plid)) return res.status(400).json({ error: "Playlist invalide" });
    res.json(await imports.refresh(pid, req.params.plid));
  }));

  // Pochettes de Spotify relayées (hôtes contrôlés)
  router.get("/api/spotify/cover", async (req, res) => {
    const u = typeof req.query.u === "string" ? req.query.u : "";
    if (!isSpotifyCoverUrl(u)) return res.status(400).end();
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

  return router;
}
