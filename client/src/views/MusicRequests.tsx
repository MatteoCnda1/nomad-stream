// Page « Demander », onglet Musique : artistes (leurs 20 titres les plus écoutés qui manquent),
// albums, singles, EP et titres absents de la bibliothèque. Tout profil peut demander, sans validation.
// La demande part au service du LXC 103 (YouTube Music, MP3 320k), qui télécharge une demande à
// la fois puis fait analyser le dossier par Plex : le titre arrive dans la musique de Nomad.
import React, { useEffect, useRef, useState } from "react";
import { Disc3, Loader2, Mic2, Music2, Plus, RotateCw, X } from "lucide-react";
import { MusicKind, MusicRequestResult, RequestStatus } from "../types";
import { clearApiCache, searchMusicRequests, sendMusicRequest } from "../api";
import { usePlaylist } from "../context/PlaylistContext";
import { useHistoryOverlay } from "../router";
import { PlayGlyph, Sk } from "../components/ui";
import { TILE_GRID } from "../components/LibraryHeader";
import { StatusBadge } from "./RequestView";
import { sourcesLabel } from "../utils/format";

const KIND_LABEL: Record<MusicKind, string> = { artist: "Artiste", album: "Album", single: "Single", ep: "EP", song: "Titre" };
const ARTIST_TOP = 20;
const REQUEST_LABEL: Record<MusicKind, string> = {
  artist: `Demander ses ${ARTIST_TOP} titres`,
  album: "Demander l'album",
  single: "Demander le single",
  ep: "Demander l'EP",
  song: "Demander ce titre",
};
const ACTIVE: RequestStatus[] = ["pending", "processing"];
const REFRESH_MS = 15000; // état des téléchargements en cours relu

const details = (r: MusicRequestResult) =>
  r.kind === "artist"
    ? [KIND_LABEL.artist, r.plexArtistId && "dans la bibliothèque"].filter(Boolean).join(" · ")
    : [KIND_LABEL[r.kind], r.kind === "song" ? r.album : r.year].filter(Boolean).join(" · ");
const sub = (r: MusicRequestResult) => (r.kind === "artist" ? details(r) : [KIND_LABEL[r.kind], r.artist, r.kind === "song" ? r.album : r.year].filter(Boolean).join(" · "));

// En cours, ou terminée en partie : « 17 / 20 titres »
const progressText = (r: MusicRequestResult) =>
  (r.status === "processing" || r.status === "partial") && r.progress?.total ? `${r.progress.done} / ${r.progress.total} titres` : null;

const Placeholder: React.FC<{ kind: MusicKind }> = ({ kind }) => {
  const Icon = kind === "artist" ? Mic2 : kind === "song" ? Music2 : Disc3;
  return (
    <div className="w-full h-full grid place-items-center text-faint">
      <Icon className="w-10 h-10" strokeWidth={1.4} />
    </div>
  );
};

const MusicCard: React.FC<{ result: MusicRequestResult; onOpen: () => void }> = ({ result, onOpen }) => (
  <button type="button" onClick={onOpen} className="tile block w-full text-left p-2.5 rounded-2xl">
    <div className="relative aspect-square">
      <div className={`w-full h-full bg-card overflow-hidden shadow-[0_10px_24px_-12px_rgba(0,0,0,.5)] ${result.kind === "artist" ? "rounded-full" : "rounded-xl"}`}>
        {result.cover ? (
          <img src={result.cover} alt="" loading="lazy" decoding="async" className="w-full h-full object-cover" />
        ) : (
          <Placeholder kind={result.kind} />
        )}
      </div>
      <StatusBadge status={result.status} className="absolute top-2 left-2" />
    </div>
    <div className="mt-3 text-[15px] font-semibold truncate">{result.title || "Sans titre"}</div>
    <div className="mt-0.5 text-[13px] leading-snug text-muted line-clamp-2">{progressText(result) ?? sub(result)}</div>
  </button>
);

const MusicSheet: React.FC<{
  result: MusicRequestResult;
  onClose: () => void;
  onRequested: (r: MusicRequestResult) => void;
  onOpenInNomad: () => void;
}> = ({ result, onClose, onRequested, onOpenInNomad }) => {
  const { showToast } = usePlaylist();
  const [sending, setSending] = useState(false);
  const [error, setError] = useState<string | null>(null);
  // À demander, en échec, ou terminée en partie (seuls les titres manquants repartent)
  const canRequest = result.status === "none" || result.status === "failed" || result.status === "partial";
  const inNomad = result.plexAlbumId || result.plexArtistId;

  useEffect(() => {
    const onKey = (e: KeyboardEvent) => e.key === "Escape" && onClose();
    window.addEventListener("keydown", onKey);
    return () => window.removeEventListener("keydown", onKey);
  }, [onClose]);

  const submit = async () => {
    setSending(true);
    setError(null);
    try {
      const res = await sendMusicRequest(result.kind, result.id);
      clearApiCache("/api/request");
      showToast(`Demande envoyée : ${result.title}`);
      onRequested({ ...result, status: res.status, progress: res.progress, error: null, note: null });
    } catch (e) {
      setError(e instanceof Error ? e.message : "La demande a échoué");
    } finally {
      setSending(false);
    }
  };

  return (
    <div className="fixed inset-0 z-[60] bg-black/60 flex items-end sm:items-center justify-center sm:p-6 anim-in" onClick={onClose}>
      <div
        role="dialog"
        aria-modal="true"
        aria-labelledby="music-request-title"
        onClick={(e) => e.stopPropagation()}
        className="w-full sm:max-w-[460px] bg-surface rounded-t-[26px] sm:rounded-[26px] p-5 pb-[max(20px,env(safe-area-inset-bottom))] shadow-[0_30px_60px_-20px_rgba(0,0,0,.6)]"
      >
        <div className="flex gap-4">
          <div className={`w-[112px] h-[112px] flex-shrink-0 bg-card overflow-hidden ${result.kind === "artist" ? "rounded-full" : "rounded-xl"}`}>
            {result.cover ? <img src={result.cover} alt="" className="w-full h-full object-cover" /> : <Placeholder kind={result.kind} />}
          </div>
          <div className="flex-1 min-w-0">
            <h2 id="music-request-title" className="text-xl font-bold tracking-[-0.02em] leading-tight line-clamp-2">{result.title}</h2>
            {result.kind !== "artist" && <div className="mt-1 text-sm text-muted">{result.artist}</div>}
            <div className="mt-0.5 text-[13px] text-faint">{details(result)}</div>
            <StatusBadge status={result.status} className="mt-2.5" />
          </div>
          <button type="button" onClick={onClose} aria-label="Fermer" className="press self-start w-9 h-9 rounded-full bg-surface2 grid place-items-center flex-shrink-0">
            <X className="w-4 h-4" />
          </button>
        </div>

        <div className="mt-5 flex flex-col gap-2.5">
          {progressText(result) && (
            <p className="text-center text-sm text-muted">
              {result.status === "partial" ? `Téléchargés : ${progressText(result)}` : `Téléchargement : ${progressText(result)}`}
            </p>
          )}
          {result.note && <p className="text-center text-sm text-muted">{result.note}</p>}
          {sourcesLabel(result.sources) && <p className="text-center text-[13px] text-faint">Source : {sourcesLabel(result.sources)}</p>}
          {result.status === "pending" && <p className="text-center text-sm text-muted">En file d'attente : les demandes partent une par une.</p>}
          {result.error && <p role="alert" className="text-sm text-accent-text">{result.error}</p>}
          {error && <p role="alert" className="text-sm text-accent-text">{error}</p>}
          {inNomad && (
            <button type="button" onClick={onOpenInNomad} className="press h-12 rounded-full bg-card font-semibold inline-flex items-center justify-center gap-2">
              <PlayGlyph className="w-3.5 h-3.5" /> Ouvrir dans Nomad
            </button>
          )}
          {canRequest && (
            <>
              <button
                type="button"
                onClick={submit}
                disabled={sending}
                className="press h-12 rounded-full bg-accent hover:bg-accent-hover text-white font-semibold inline-flex items-center justify-center gap-2 disabled:opacity-50"
              >
                {sending ? (
                  <Loader2 className="w-4 h-4 animate-spin" />
                ) : result.status === "failed" ? (
                  <RotateCw className="w-4 h-4" strokeWidth={2.4} />
                ) : (
                  <Plus className="w-4 h-4" strokeWidth={2.4} />
                )}
                {result.status === "partial" ? "Reprendre les titres manquants" : result.status === "failed" ? "Réessayer" : REQUEST_LABEL[result.kind]}
              </button>
              <p className="text-center text-[13px] text-faint">
                {result.kind === "artist"
                  ? `Ses ${ARTIST_TOP} titres les plus écoutés qui manquent à la bibliothèque, en MP3 320 kb/s depuis YouTube Music.`
                  : "MP3 320 kb/s depuis YouTube Music. Arrive dans la Musique de Nomad une fois téléchargé."}
              </p>
            </>
          )}
          {result.status === "available" && !inNomad && !result.note && (
            <p className="text-center text-sm text-muted py-2">Téléchargé : il apparaît dans la Musique de Nomad d'ici quelques minutes.</p>
          )}
        </div>
      </div>
    </div>
  );
};

export const MusicRequests: React.FC<{
  query: string;
  onOpenAlbum: (albumId: string) => void;
  onOpenArtist: (artistId: string) => void;
}> = ({ query, onOpenAlbum, onOpenArtist }) => {
  const [results, setResults] = useState<MusicRequestResult[] | null>(null);
  const [loading, setLoading] = useState(false);
  const [error, setError] = useState<string | null>(null);
  const [selected, setSelected] = useState<MusicRequestResult | null>(null);
  const latest = useRef(0);
  const q = query.trim();

  useHistoryOverlay("music-request-sheet", !!selected, () => setSelected(null));

  const load = async (id: number, quiet = false) => {
    if (!quiet) setLoading(true);
    try {
      const res = await searchMusicRequests(q);
      if (id !== latest.current) return;
      setResults(res.results);
      setError(null);
      // Fiche ouverte : son état suit la liste
      setSelected((cur) => (cur ? res.results.find((r) => r.kind === cur.kind && r.id === cur.id) ?? cur : cur));
    } catch (e) {
      if (id === latest.current && !quiet) setError(e instanceof Error ? e.message : "Recherche indisponible");
    } finally {
      if (id === latest.current && !quiet) setLoading(false);
    }
  };

  useEffect(() => {
    if (!q) {
      setResults(null);
      setError(null);
      return;
    }
    const id = ++latest.current;
    const timer = setTimeout(() => void load(id), 350);
    return () => clearTimeout(timer);
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [q]);

  // Téléchargements en cours dans la liste : leur état est relu régulièrement
  const active = !!results?.some((r) => ACTIVE.includes(r.status));
  useEffect(() => {
    if (!active || !q) return;
    const timer = setInterval(() => {
      clearApiCache("/api/request/music");
      void load(latest.current, true);
    }, REFRESH_MS);
    return () => clearInterval(timer);
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [active, q]);

  const update = (r: MusicRequestResult) => {
    const same = (x: MusicRequestResult) => x.kind === r.kind && x.id === r.id;
    setResults((list) => list?.map((x) => (same(x) ? r : x)) ?? list);
    setSelected((cur) => (cur && same(cur) ? r : cur));
  };

  const openInNomad = (r: MusicRequestResult) => {
    // La fiche s'ouvre une fois la couche refermée (voir RequestView)
    let done = false;
    const go = () => {
      if (done) return;
      done = true;
      window.removeEventListener("popstate", go);
      if (r.plexArtistId) onOpenArtist(r.plexArtistId);
      else if (r.plexAlbumId) onOpenAlbum(r.plexAlbumId);
    };
    window.addEventListener("popstate", go);
    setTimeout(go, 400);
    setSelected(null);
  };

  if (!q) {
    return (
      <div className="py-12 lg:py-20 text-center flex flex-col items-center">
        <div className="w-[88px] h-[88px] rounded-[28px] bg-card grid place-items-center">
          <Disc3 className="w-[38px] h-[38px] text-muted" strokeWidth={1.6} />
        </div>
        <h2 className="mt-[22px] text-2xl font-bold tracking-[-0.02em]">Quelle musique ajouter ?</h2>
        <p className="mt-2 max-w-[420px] text-[15px] leading-relaxed text-muted">
          Cherchez un artiste, un album ou un titre. Pour un artiste, ses {ARTIST_TOP} titres les plus écoutés qui manquent arrivent d'un coup. Ce qui est déjà dans la bibliothèque est marqué « Disponible ».
        </p>
      </div>
    );
  }

  return (
    <>
      {error && <div role="alert" className="text-center py-16 text-muted">{error}</div>}
      {loading && !results && (
        <div className={TILE_GRID} aria-busy="true" aria-label="Recherche en cours">
          {Array.from({ length: 6 }, (_, i) => (
            <div key={i} className="p-2.5">
              <Sk className="aspect-square rounded-xl" />
            </div>
          ))}
        </div>
      )}
      {!error && results && results.length === 0 && !loading && (
        <div role="status" className="text-center py-16 text-muted">Aucun album ni titre pour « {q} »</div>
      )}
      {!error && results && results.length > 0 && (
        <div className={`${TILE_GRID} transition-opacity ${loading ? "opacity-60" : ""}`} aria-busy={loading}>
          {results.map((r) => (
            <MusicCard key={`${r.kind}-${r.id}`} result={r} onOpen={() => setSelected(r)} />
          ))}
        </div>
      )}
      {selected && (
        <MusicSheet
          key={`${selected.kind}-${selected.id}`}
          result={selected}
          onClose={() => setSelected(null)}
          onRequested={update}
          onOpenInNomad={() => openInNomad(selected)}
        />
      )}
    </>
  );
};
