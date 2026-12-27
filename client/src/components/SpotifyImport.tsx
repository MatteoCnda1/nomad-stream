// Import d'une playlist Spotify (server/spotify-import.js) : fenêtre d'import (lien, aperçu,
// import) et avancement d'une playlist importée (titres dans Nomad, en téléchargement,
// introuvables, « Mettre à jour depuis Spotify »).
import React, { useEffect, useMemo, useRef, useState } from "react";
import { AlertTriangle, ChevronDown, ChevronUp, Loader2, RefreshCw, X } from "lucide-react";
import { fetchSpotifyProgress, importSpotifyPlaylist, previewSpotifyPlaylist } from "../api";
import { useProfiles } from "../context/ProfileContext";
import { usePlaylist } from "../context/PlaylistContext";
import { useOnline } from "../hooks/useOnline";
import { Playlist, SpotifyPreview } from "../types";
import { sourcesLabel } from "../utils/format";

// Lien qui ressemble à une playlist Spotify (la passerelle vérifie pour de bon)
const looksLikePlaylist = (s: string) => /playlist[/:][A-Za-z0-9]{22}/.test(s) || /^\s*[A-Za-z0-9]{22}\s*$/.test(s);

export const SpotifyGlyph: React.FC<{ className?: string }> = ({ className = "w-4 h-4" }) => (
  <svg viewBox="0 0 24 24" className={className} aria-hidden="true" fill="currentColor">
    <path d="M12 2a10 10 0 1 0 0 20 10 10 0 0 0 0-20Zm4.6 14.4a.62.62 0 0 1-.86.2c-2.35-1.43-5.3-1.76-8.79-.96a.62.62 0 1 1-.28-1.21c3.81-.87 7.08-.5 9.72 1.11.3.18.39.56.21.86Zm1.22-2.72a.78.78 0 0 1-1.07.26c-2.69-1.65-6.8-2.13-9.98-1.17a.78.78 0 1 1-.45-1.49c3.64-1.1 8.16-.57 11.25 1.33.37.22.48.7.25 1.07Zm.1-2.83C14.7 8.94 9.38 8.76 6.3 9.7a.94.94 0 1 1-.54-1.8c3.53-1.07 9.4-.86 13.1 1.33a.94.94 0 0 1-.96 1.62Z" />
  </svg>
);

const plural = (n: number, one: string, many: string) => `${n} ${n > 1 ? many : one}`;

// --- Fenêtre d'import ---

export const SpotifyImportModal: React.FC<{ onClose: () => void; onImported: (playlistId: string) => void }> = ({ onClose, onImported }) => {
  const { profileId, refresh } = useProfiles();
  const { showToast } = usePlaylist();
  const [link, setLink] = useState("");
  const [preview, setPreview] = useState<SpotifyPreview | null>(null);
  const [loading, setLoading] = useState(false);
  const [importing, setImporting] = useState(false);
  const [error, setError] = useState<string | null>(null);

  // Aperçu dès qu'un lien de playlist est collé
  useEffect(() => {
    setPreview(null);
    setError(null);
    if (!profileId || !looksLikePlaylist(link)) return;
    let active = true;
    const timer = window.setTimeout(() => {
      setLoading(true);
      previewSpotifyPlaylist(profileId, link.trim())
        .then((p) => active && setPreview(p))
        .catch((e) => active && setError((e as Error).message))
        .finally(() => active && setLoading(false));
    }, 350);
    return () => {
      active = false;
      window.clearTimeout(timer);
    };
  }, [link, profileId]);

  const handleImport = async (e: React.FormEvent) => {
    e.preventDefault();
    if (!profileId || !preview || importing) return;
    setImporting(true);
    setError(null);
    try {
      const res = await importSpotifyPlaylist(profileId, preview.url);
      await refresh();
      const { inLibrary, total, pending } = res.progress;
      showToast(
        `${res.created ? "Playlist importée" : "Playlist mise à jour"} : ${inLibrary} / ${total} titres${pending ? `, ${pending} en téléchargement` : ""}`,
      );
      onImported(res.playlist.id);
    } catch (err) {
      setError((err as Error).message);
      setImporting(false);
    }
  };

  return (
    <div
      role="dialog"
      aria-modal="true"
      aria-labelledby="spotify-import-title"
      className="fixed inset-0 z-50 bg-black/60 backdrop-blur-sm flex items-center justify-center p-4 anim-in"
      onClick={onClose}
    >
      <div className="w-full max-w-md rounded-3xl bg-surface p-6 border border-line shadow-2xl" onClick={(e) => e.stopPropagation()}>
        <div className="flex items-center justify-between pb-3 border-b border-line">
          <h2 id="spotify-import-title" className="text-lg font-bold inline-flex items-center gap-2">
            <SpotifyGlyph className="w-5 h-5 text-[#1db954]" />
            Importer depuis Spotify
          </h2>
          <button type="button" onClick={onClose} aria-label="Fermer" className="press w-8 h-8 rounded-full grid place-items-center text-muted hover:text-fg">
            <X className="w-5 h-5" />
          </button>
        </div>
        <form onSubmit={handleImport} className="mt-4 flex flex-col gap-4">
          <div>
            <label htmlFor="spotify-link" className="block text-xs font-semibold text-muted uppercase tracking-wider mb-1.5">
              Lien de la playlist
            </label>
            <input
              id="spotify-link"
              type="url"
              inputMode="url"
              autoFocus
              autoComplete="off"
              value={link}
              onChange={(e) => setLink(e.target.value)}
              placeholder="https://open.spotify.com/playlist/…"
              className="w-full h-11 px-4 rounded-xl border border-line bg-card text-[15px] outline-none focus:border-accent"
            />
            <p className="mt-1.5 text-[12px] text-muted">Dans Spotify : Partager › Copier le lien de la playlist. Elle doit être publique.</p>
          </div>

          {loading && (
            <p role="status" className="flex items-center gap-2 text-sm text-muted">
              <Loader2 className="w-4 h-4 animate-spin" /> Lecture de la playlist…
            </p>
          )}
          {error && (
            <p role="alert" className="text-sm text-accent-text">
              {error}
            </p>
          )}

          {preview && (
            <div className="rounded-2xl border border-line bg-card p-3 flex gap-3">
              {preview.cover ? (
                <img src={preview.cover} alt="" className="w-20 h-20 rounded-xl object-cover flex-shrink-0 bg-surface2" />
              ) : (
                <div className="w-20 h-20 rounded-xl bg-surface2 grid place-items-center flex-shrink-0">
                  <SpotifyGlyph className="w-8 h-8 text-muted" />
                </div>
              )}
              <div className="min-w-0 text-sm">
                <div className="font-semibold text-[15px] truncate">{preview.name}</div>
                {preview.owner && <div className="text-muted truncate">{preview.owner}</div>}
                <div className="mt-1">
                  {plural(preview.readable, "titre", "titres")} · <span className="text-fg font-medium">{preview.inLibrary} déjà dans Nomad</span>
                </div>
                {preview.missing > 0 && (
                  <div className="text-muted">
                    {preview.canDownload
                      ? `${plural(preview.missing, "sera téléchargé", "seront téléchargés")}, puis ajouté${preview.missing > 1 ? "s" : ""} à leur place`
                      : `${plural(preview.missing, "absent", "absents")} de la bibliothèque (téléchargement non configuré)`}
                  </div>
                )}
              </div>
            </div>
          )}
          {preview?.truncated && (
            <p className="flex gap-2 text-[13px] text-muted">
              <AlertTriangle className="w-4 h-4 flex-shrink-0 mt-0.5 text-amber-500" />
              <span>
                Spotify ne laisse lire que les 100 premiers titres sans compte
                {preview.total ? ` (la playlist en compte ${preview.total})` : ""} : les suivants ne seront pas importés.
              </span>
            </p>
          )}
          {preview?.existing && (
            <p className="text-[13px] text-muted">
              Déjà importée : « {preview.existing.title} » sera mise à jour (titres ajoutés, retirés, ordre). Vos ajouts faits dans Nomad sont gardés.
            </p>
          )}

          <div className="flex justify-end gap-2.5 pt-1">
            <button type="button" onClick={onClose} className="press px-4 h-10 rounded-full text-sm font-semibold text-muted hover:text-fg hover:bg-surface2">
              Annuler
            </button>
            <button
              type="submit"
              disabled={!preview || importing}
              className="press px-5 h-10 rounded-full bg-accent hover:bg-accent-hover text-white text-sm font-semibold disabled:opacity-40 inline-flex items-center gap-2"
            >
              {importing && <Loader2 className="w-4 h-4 animate-spin" />}
              {preview?.existing ? "Mettre à jour" : "Importer"}
            </button>
          </div>
        </form>
      </div>
    </div>
  );
};

// --- Avancement d'une playlist importée ---

const POLL_MS = 15000;

export const SpotifySyncPanel: React.FC<{ playlist: Playlist }> = ({ playlist }) => {
  const { profileId, refresh } = useProfiles();
  const { showToast } = usePlaylist();
  const online = useOnline();
  const [updating, setUpdating] = useState(false);
  const [showMissing, setShowMissing] = useState(false);
  const [showSources, setShowSources] = useState(false);
  const [jobError, setJobError] = useState<string | null>(null);
  const spotify = playlist.spotify!;
  const rev = useRef(spotify.rev);
  rev.current = spotify.rev;

  const counts = useMemo(() => {
    const by = (s: string) => spotify.tracks.filter((t) => t.status === s);
    const fetched = by("ok").filter((t) => t.source);
    const sources: Record<string, number> = {};
    for (const t of fetched) sources[t.source!] = (sources[t.source!] || 0) + 1;
    return {
      ok: by("ok").length,
      pending: by("pending").length,
      lost: [...by("notfound"), ...by("failed")],
      missing: by("missing").length,
      fetched,
      sources: sourcesLabel(sources),
    };
  }, [spotify]);

  // Titres en téléchargement : la passerelle range ceux arrivés ; on relit le profil quand elle a changé la playlist
  useEffect(() => {
    if (!profileId || !counts.pending || !online) return;
    let active = true;
    const poll = async () => {
      try {
        const res = await fetchSpotifyProgress(profileId, playlist.id);
        if (!active) return;
        setJobError(res.job?.status === "failed" ? res.job.error : null);
        if (res.playlist.spotify && res.playlist.spotify.rev !== rev.current) await refresh();
      } catch (e) {
        console.warn("Avancement de l'import :", (e as Error).message);
      }
    };
    void poll();
    const timer = window.setInterval(poll, POLL_MS);
    return () => {
      active = false;
      window.clearInterval(timer);
    };
  }, [profileId, playlist.id, counts.pending, online, refresh]);

  const handleUpdate = async () => {
    if (!profileId || updating) return;
    setUpdating(true);
    try {
      const res = await importSpotifyPlaylist(profileId, `spotify:playlist:${spotify.id}`);
      await refresh();
      showToast(`Mise à jour : ${res.progress.inLibrary} / ${res.progress.total} titres${res.progress.pending ? `, ${res.progress.pending} en téléchargement` : ""}`);
    } catch (e) {
      showToast((e as Error).message);
    } finally {
      setUpdating(false);
    }
  };

  const synced = new Date(spotify.syncedAt);
  return (
    <div className="mt-4 rounded-2xl border border-line bg-card px-4 py-3 text-[13px]">
      <div className="flex flex-wrap items-center gap-x-3 gap-y-2">
        <SpotifyGlyph className="w-4 h-4 text-[#1db954]" />
        <span role="status" className="font-medium text-fg">
          {counts.ok} / {plural(spotify.tracks.length, "titre", "titres")}
          {counts.pending > 0 && `, ${counts.pending} en téléchargement`}
        </span>
        {counts.pending > 0 && <Loader2 className="w-3.5 h-3.5 animate-spin text-muted" aria-hidden="true" />}
        <span className="text-muted">
          Mise à jour le {synced.toLocaleDateString("fr-FR")} à {synced.toLocaleTimeString("fr-FR", { hour: "2-digit", minute: "2-digit" })}
        </span>
        <button
          type="button"
          onClick={handleUpdate}
          disabled={updating || !online}
          className="press ml-auto inline-flex items-center gap-1.5 h-8 px-3 rounded-full border border-line2 hover:bg-surface2 font-semibold disabled:opacity-50"
        >
          <RefreshCw className={`w-3.5 h-3.5 ${updating ? "animate-spin" : ""}`} strokeWidth={2} />
          Mettre à jour depuis Spotify
        </button>
      </div>
      {jobError && <p className="mt-2 text-accent-text">{jobError}</p>}
      {counts.missing > 0 && (
        <p className="mt-2 text-muted">{plural(counts.missing, "titre absent", "titres absents")} de la bibliothèque : le téléchargement n'est pas configuré sur ce serveur.</p>
      )}
      {spotify.truncated && (
        <p className="mt-2 text-muted">
          Seuls les 100 premiers titres sont lus sans compte Spotify{spotify.total ? ` (la playlist en compte ${spotify.total})` : ""}.
        </p>
      )}
      {counts.sources && (
        <div className="mt-2">
          <button
            type="button"
            onClick={() => setShowSources((v) => !v)}
            aria-expanded={showSources}
            className="press inline-flex items-center gap-1 text-muted hover:text-fg font-medium text-left"
          >
            Téléchargés : {counts.sources}
            {showSources ? <ChevronUp className="w-3.5 h-3.5 flex-shrink-0" /> : <ChevronDown className="w-3.5 h-3.5 flex-shrink-0" />}
          </button>
          {showSources && (
            <ul className="mt-1.5 space-y-0.5 text-muted">
              {counts.fetched.map((t) => (
                <li key={t.sid} className="flex gap-2">
                  <span className="truncate">{t.title} — {t.artists.join(", ")}</span>
                  <span className="ml-auto flex-shrink-0 text-faint">{t.source}</span>
                </li>
              ))}
            </ul>
          )}
        </div>
      )}
      {counts.lost.length > 0 && (
        <div className="mt-2">
          <button
            type="button"
            onClick={() => setShowMissing((v) => !v)}
            aria-expanded={showMissing}
            className="press inline-flex items-center gap-1 text-muted hover:text-fg font-medium"
          >
            {plural(counts.lost.length, "titre introuvable", "titres introuvables")}
            {showMissing ? <ChevronUp className="w-3.5 h-3.5" /> : <ChevronDown className="w-3.5 h-3.5" />}
          </button>
          {showMissing && (
            <ul className="mt-1.5 space-y-0.5 text-muted">
              {counts.lost.map((t) => (
                <li key={t.sid} className="truncate">
                  {t.title} — {t.artists.join(", ")}
                  {t.status === "failed" && " (téléchargement raté : réessayé à la prochaine mise à jour)"}
                </li>
              ))}
            </ul>
          )}
        </div>
      )}
    </div>
  );
};
