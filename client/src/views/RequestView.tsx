// Page « Demander » : chercher un film ou une série absent de la bibliothèque et le demander.
// La demande part chez Seerr (côté serveur), qui la transmet à Radarr ou Sonarr : le
// téléchargement du titre demandé commence aussitôt, et il apparaît dans Nomad une fois arrivé.
import React, { useEffect, useRef, useState } from "react";
import { Check, ChevronLeft, Clock, Film, Loader2, Plus, Search, Tv, X } from "lucide-react";
import { RequestResult, RequestSeason, RequestShow, RequestStatus } from "../types";
import { clearApiCache, fetchRequestFeatures, fetchRequestShow, searchRequests, sendRequest } from "../api";
import { usePlaylist } from "../context/PlaylistContext";
import { useHistoryOverlay } from "../router";
import { Pills, PlayGlyph, Sk } from "../components/ui";
import { MusicRequests } from "./MusicRequests";
import { POSTER_GRID } from "../components/LibraryHeader";

type RequestKind = "video" | "music";

interface RequestViewProps {
  query: string;
  setQuery: (q: string) => void;
  kind: RequestKind; // films et séries, ou musique
  setKind: (kind: RequestKind) => void;
  onClose: () => void;
  onOpenMovie: (plexId: string) => void;
  onOpenShow: (plexId: string) => void;
  onOpenAlbum: (plexId: string) => void;
  onOpenArtist: (plexId: string) => void;
}

const STATUS: Record<RequestStatus, { label: string; className: string }> = {
  none: { label: "À demander", className: "bg-white/90 text-black" },
  pending: { label: "En attente", className: "bg-amber-400 text-black" },
  processing: { label: "En cours", className: "bg-sky-500 text-white" },
  partial: { label: "En partie", className: "bg-ok/90 text-white" },
  available: { label: "Disponible", className: "bg-ok text-white" },
  blocked: { label: "Bloqué", className: "bg-surface3 text-muted" },
  failed: { label: "Échec", className: "bg-accent text-white" },
};

export const StatusBadge: React.FC<{ status: RequestStatus; className?: string }> = ({ status, className = "" }) => (
  <span className={`inline-flex items-center gap-1 h-6 px-2.5 rounded-full text-[12px] font-semibold whitespace-nowrap ${STATUS[status].className} ${className}`}>
    {status === "available" && <Check className="w-3 h-3" strokeWidth={3} />}
    {(status === "processing" || status === "pending") && <Clock className="w-3 h-3" strokeWidth={2.6} />}
    {STATUS[status].label}
  </span>
);

const typeLabel = (r: RequestResult) => (r.type === "movie" ? "Film" : "Série");
const meta = (r: RequestResult) => [typeLabel(r), r.year].filter(Boolean).join(" · ");

const ResultCard: React.FC<{ result: RequestResult; onOpen: () => void }> = ({ result, onOpen }) => (
  <button type="button" onClick={onOpen} className="lift block w-full text-left" aria-label={`${result.title}, ${meta(result)}, ${STATUS[result.status].label}`}>
    <div className="zoom relative aspect-[2/3] rounded-[18px] bg-card overflow-hidden">
      {result.poster ? (
        <img src={result.poster} alt="" loading="lazy" decoding="async" className="z w-full h-full object-cover" />
      ) : (
        <div className="w-full h-full grid place-items-center text-faint">
          {result.type === "movie" ? <Film className="w-10 h-10" strokeWidth={1.4} /> : <Tv className="w-10 h-10" strokeWidth={1.4} />}
        </div>
      )}
      <div className="absolute inset-0 bg-gradient-to-b from-transparent from-55% to-black/85" />
      <StatusBadge status={result.status} className="absolute top-3 left-3" />
      <div className="absolute left-3.5 right-3.5 bottom-3.5 text-white">
        <div className="text-[15px] lg:text-base font-bold leading-tight line-clamp-2">{result.title}</div>
        <div className="mt-1 text-xs text-white/75 truncate">{meta(result)}</div>
      </div>
    </div>
  </button>
);

const SeasonRow: React.FC<{ season: RequestSeason; checked: boolean; onToggle: () => void }> = ({ season, checked, onToggle }) => {
  const open = season.status === "none";
  return (
    <label className={`flex items-center gap-3 px-3 py-2.5 rounded-xl ${open ? "cursor-pointer hover:bg-surface2" : "opacity-80"}`}>
      <input
        type="checkbox"
        checked={open ? checked : season.status === "available" || season.status === "partial" || season.status === "processing" || season.status === "pending"}
        disabled={!open}
        onChange={onToggle}
        className="w-5 h-5 accent-[rgb(var(--accent))] flex-shrink-0"
      />
      <span className="flex-1 min-w-0">
        <span className="block text-[15px] font-medium truncate">{season.name}</span>
        <span className="block text-[13px] text-muted">
          {season.episodes} épisode{season.episodes > 1 ? "s" : ""}
          {season.year ? ` · ${season.year}` : ""}
        </span>
      </span>
      {!open && <StatusBadge status={season.status} />}
    </label>
  );
};

// Fiche d'un résultat : résumé, et bouton « Demander » (film) ou choix des saisons (série)
const RequestSheet: React.FC<{
  result: RequestResult;
  onClose: () => void;
  onRequested: (status: RequestStatus) => void;
  onOpenInNomad: () => void;
}> = ({ result, onClose, onRequested, onOpenInNomad }) => {
  const { showToast } = usePlaylist();
  const [show, setShow] = useState<RequestShow | null>(null);
  const [loadError, setLoadError] = useState<string | null>(null);
  const [selected, setSelected] = useState<Set<number>>(new Set());
  const [sending, setSending] = useState(false);
  const [error, setError] = useState<string | null>(null);
  const isShow = result.type === "show";

  useEffect(() => {
    if (!isShow) return;
    let cancelled = false;
    fetchRequestShow(result.tmdbId)
      .then((s) => {
        if (cancelled) return;
        setShow(s);
        // Rien de coché d'office : les téléchargements se choisissent à la main (une série
        // comme One Piece compte plus de 20 saisons), sauf une série à une seule saison
        const open = s.seasons.filter((x) => x.status === "none");
        setSelected(new Set(open.length === 1 ? [open[0].number] : []));
      })
      .catch((e) => !cancelled && setLoadError(e.message));
    return () => {
      cancelled = true;
    };
  }, [isShow, result.tmdbId]);

  useEffect(() => {
    const onKey = (e: KeyboardEvent) => e.key === "Escape" && onClose();
    window.addEventListener("keydown", onKey);
    return () => window.removeEventListener("keydown", onKey);
  }, [onClose]);

  const openSeasons = show?.seasons.filter((s) => s.status === "none") ?? [];
  const status = show?.status ?? result.status;
  const plexId = show?.plexId ?? result.plexId;
  const canRequest = isShow ? openSeasons.length > 0 : status === "none";

  const toggle = (n: number) =>
    setSelected((prev) => {
      const next = new Set(prev);
      if (next.has(n)) next.delete(n);
      else next.add(n);
      return next;
    });

  const submit = async () => {
    setSending(true);
    setError(null);
    try {
      const seasons = isShow ? [...selected].sort((a, b) => a - b) : undefined;
      const res = await sendRequest({ type: result.type, tmdbId: result.tmdbId, seasons });
      clearApiCache("/api/request");
      showToast(res.status === "pending" ? `Demande envoyée : ${result.title}` : `Téléchargement lancé : ${result.title}`);
      if (show && res.seasons) {
        const done = new Set(res.seasons);
        setShow({ ...show, seasons: show.seasons.map((s) => (done.has(s.number) ? { ...s, status: res.status } : s)) });
        setSelected(new Set());
        // La série reste « en partie disponible » si elle l'était déjà
        onRequested(status === "partial" || status === "available" ? status : res.status);
      } else {
        onRequested(res.status);
      }
    } catch (e) {
      setError(e instanceof Error ? e.message : "La demande a échoué");
    } finally {
      setSending(false);
    }
  };

  const count = selected.size;
  return (
    <div className="fixed inset-0 z-[60] bg-black/60 flex items-end sm:items-center justify-center sm:p-6 anim-in" onClick={onClose}>
      <div
        role="dialog"
        aria-modal="true"
        aria-labelledby="request-title"
        onClick={(e) => e.stopPropagation()}
        className="w-full sm:max-w-[560px] max-h-[88vh] flex flex-col bg-surface rounded-t-[26px] sm:rounded-[26px] shadow-[0_30px_60px_-20px_rgba(0,0,0,.6)]"
      >
        <div className="flex gap-4 p-5 pb-4">
          <div className="w-[92px] flex-shrink-0 aspect-[2/3] rounded-xl bg-card overflow-hidden">
            {result.poster && <img src={result.poster} alt="" className="w-full h-full object-cover" />}
          </div>
          <div className="flex-1 min-w-0">
            <h2 id="request-title" className="text-xl font-bold tracking-[-0.02em] leading-tight">{result.title}</h2>
            <div className="mt-1 text-sm text-muted">
              {meta(result)}
              {result.originalTitle && result.originalTitle !== result.title ? ` · ${result.originalTitle}` : ""}
            </div>
            <StatusBadge status={status} className="mt-2.5" />
          </div>
          <button type="button" onClick={onClose} aria-label="Fermer" className="press self-start w-9 h-9 rounded-full bg-surface2 grid place-items-center flex-shrink-0">
            <X className="w-4 h-4" />
          </button>
        </div>

        <div className="flex-1 min-h-0 overflow-y-auto px-5">
          {result.overview && <p className="text-[14px] leading-relaxed text-muted line-clamp-4">{result.overview}</p>}

          {isShow && (
            <section aria-labelledby="request-seasons" className="mt-4 mb-2">
              <div className="flex items-baseline justify-between mb-1">
                <h3 id="request-seasons" className="text-base font-semibold">Saisons</h3>
                {openSeasons.length > 1 && (
                  <button
                    type="button"
                    className="text-sm font-medium text-muted hover:text-fg"
                    onClick={() => setSelected(count === openSeasons.length ? new Set() : new Set(openSeasons.map((s) => s.number)))}
                  >
                    {count === openSeasons.length ? "Tout désélectionner" : "Tout sélectionner"}
                  </button>
                )}
              </div>
              {!show && !loadError && (
                <div className="space-y-2 py-1" aria-busy="true">
                  {[0, 1, 2].map((i) => <Sk key={i} className="h-12 rounded-xl" />)}
                </div>
              )}
              {loadError && <p role="alert" className="py-3 text-sm text-accent-text">{loadError}</p>}
              {show && show.seasons.length === 0 && <p className="py-3 text-sm text-muted">Aucune saison annoncée pour l'instant.</p>}
              <div className="-mx-3">
                {show?.seasons.map((s) => (
                  <SeasonRow key={s.number} season={s} checked={selected.has(s.number)} onToggle={() => toggle(s.number)} />
                ))}
              </div>
            </section>
          )}
        </div>

        <div className="p-5 pt-4 flex flex-col gap-2.5 pb-[max(20px,env(safe-area-inset-bottom))]">
          {error && <p role="alert" className="text-sm text-accent-text">{error}</p>}
          {plexId && (status === "available" || status === "partial") && (
            <button type="button" onClick={onOpenInNomad} className="press h-12 rounded-full bg-card font-semibold inline-flex items-center justify-center gap-2">
              <PlayGlyph className="w-3.5 h-3.5" /> Ouvrir dans Nomad
            </button>
          )}
          {canRequest ? (
            <button
              type="button"
              onClick={submit}
              disabled={sending || (isShow && count === 0)}
              className="press h-12 rounded-full bg-accent hover:bg-accent-hover text-white font-semibold inline-flex items-center justify-center gap-2 disabled:opacity-50"
            >
              {sending ? <Loader2 className="w-4 h-4 animate-spin" /> : <Plus className="w-4 h-4" strokeWidth={2.4} />}
              {isShow ? (count > 0 ? `Demander ${count} saison${count > 1 ? "s" : ""}` : "Choisissez des saisons") : "Demander ce film"}
            </button>
          ) : (
            (!isShow || show) && (
              <p className="text-center text-sm text-muted py-2">
                {status === "available" ? "Déjà dans la bibliothèque." :
                  status === "blocked" ? "Ce titre ne peut pas être demandé." :
                  isShow ? "Toutes les saisons sont déjà disponibles ou demandées." :
                  "Déjà demandé : il arrivera dans Nomad une fois téléchargé."}
              </p>
            )
          )}
        </div>
      </div>
    </div>
  );
};

export const RequestView: React.FC<RequestViewProps> = ({ query, setQuery, kind: wantedKind, setKind, onClose, onOpenMovie, onOpenShow, onOpenAlbum, onOpenArtist }) => {
  // Sortes de demandes que ce serveur accepte : un seul onglet s'il n'y en a qu'une
  const [features, setFeatures] = useState<{ enabled: boolean; music: boolean } | null>(null);
  useEffect(() => {
    fetchRequestFeatures().then(setFeatures);
  }, []);
  const kind: RequestKind = features && !features.enabled && features.music ? "music" : features && !features.music ? "video" : wantedKind;
  const isMusic = kind === "music";
  const [results, setResults] = useState<RequestResult[] | null>(null);
  const [loading, setLoading] = useState(false);
  const [error, setError] = useState<string | null>(null);
  const [selected, setSelected] = useState<RequestResult | null>(null);
  const latest = useRef(0);
  const q = query.trim();

  useHistoryOverlay("request-sheet", !!selected, () => setSelected(null));

  useEffect(() => {
    if (!q || isMusic) {
      setResults(null);
      setError(null);
      return;
    }
    const id = ++latest.current;
    const timer = setTimeout(async () => {
      setLoading(true);
      try {
        const res = await searchRequests(q);
        if (id !== latest.current) return;
        setResults(res.results);
        setError(null);
      } catch (e) {
        if (id === latest.current) setError(e instanceof Error ? e.message : "Recherche indisponible");
      } finally {
        if (id === latest.current) setLoading(false);
      }
    }, 350);
    return () => clearTimeout(timer);
  }, [q, isMusic]);

  const updateStatus = (r: RequestResult, status: RequestStatus) => {
    const same = (x: RequestResult) => x.type === r.type && x.tmdbId === r.tmdbId;
    setResults((list) => list?.map((x) => (same(x) ? { ...x, status } : x)) ?? list);
    setSelected((cur) => (cur && same(cur) ? { ...cur, status } : cur));
  };

  const openInNomad = (r: RequestResult) => {
    const plexId = r.plexId;
    if (!plexId) return;
    // La fiche s'ouvre une fois la couche refermée : fermer la couche retire son entrée de
    // l'historique (retour asynchrone), une nouvelle adresse empilée avant serait retirée avec
    let done = false;
    const go = () => {
      if (done) return;
      done = true;
      window.removeEventListener("popstate", go);
      if (r.type === "movie") onOpenMovie(plexId);
      else onOpenShow(plexId);
    };
    window.addEventListener("popstate", go);
    setTimeout(go, 400);
    setSelected(null);
  };

  return (
    <div className="pt-[max(18px,env(safe-area-inset-top))] lg:pt-1">
      <div className="flex items-center gap-2 mb-5">
        <button
          type="button"
          onClick={onClose}
          aria-label="Retour"
          className="lg:hidden press w-11 h-11 rounded-full bg-surface grid place-items-center flex-shrink-0"
        >
          <ChevronLeft className="w-[22px] h-[22px]" strokeWidth={2} />
        </button>
        <h1 className="lg:hidden text-2xl font-bold tracking-[-0.02em]">Demander</h1>
      </div>
      <div className="hidden lg:block mb-6">
        <h1 className="text-[34px] lg:text-[40px] font-bold tracking-[-0.035em] leading-none">Demander</h1>
        <p className="mt-2 text-[15px] text-muted">
          {isMusic ? "Un album ou un titre qui manque ? Demandez-le" : "Un film ou une série qui manque ? Demandez-le"} : il se télécharge et arrive dans Nomad.
        </p>
      </div>

      {features?.enabled && features.music && (
        <Pills
          label="Sorte de demande"
          size="sm"
          className="mb-4"
          value={kind}
          onChange={setKind}
          options={[
            { id: "video" as RequestKind, label: "Films et séries" },
            { id: "music" as RequestKind, label: "Musique" },
          ]}
        />
      )}

      <div className="relative max-w-[560px] mb-7">
        <label className="sr-only" htmlFor="request-search">{isMusic ? "Chercher un artiste, un album ou un titre" : "Chercher un film ou une série"}</label>
        <Search className="absolute left-4 top-1/2 -translate-y-1/2 w-[18px] h-[18px] text-muted pointer-events-none" strokeWidth={2} />
        <input
          id="request-search"
          type="search"
          autoFocus={!q}
          value={query}
          onChange={(e) => setQuery(e.target.value)}
          placeholder={isMusic ? "Artiste, album ou titre…" : "Titre d'un film ou d'une série…"}
          className="w-full h-12 pl-11 pr-11 rounded-full border border-line bg-surface text-[15px] placeholder:text-faint outline-none focus:border-line2"
        />
        {query && (
          <button
            type="button"
            onClick={() => setQuery("")}
            aria-label="Effacer"
            className="absolute right-2 top-1/2 -translate-y-1/2 w-8 h-8 grid place-items-center text-muted hover:text-fg"
          >
            <X className="w-4 h-4" />
          </button>
        )}
      </div>

      {isMusic && <MusicRequests query={query} onOpenAlbum={onOpenAlbum} onOpenArtist={onOpenArtist} />}

      {!isMusic && !q && (
        <div className="py-12 lg:py-20 text-center flex flex-col items-center">
          <div className="w-[88px] h-[88px] rounded-[28px] bg-card grid place-items-center">
            <Plus className="w-[38px] h-[38px] text-muted" strokeWidth={1.6} />
          </div>
          <h2 className="mt-[22px] text-2xl font-bold tracking-[-0.02em]">Que voulez-vous ajouter ?</h2>
          <p className="mt-2 max-w-[400px] text-[15px] leading-relaxed text-muted">
            Cherchez parmi tous les films et séries. Ceux déjà dans la bibliothèque sont marqués « Disponible ».
          </p>
        </div>
      )}

      {!isMusic && q && error && (
        <div role="alert" className="text-center py-16 text-muted">{error}</div>
      )}

      {!isMusic && q && loading && !results && (
        <div className={POSTER_GRID} aria-busy="true" aria-label="Recherche en cours">
          {Array.from({ length: 6 }, (_, i) => <Sk key={i} className="aspect-[2/3] rounded-[18px]" />)}
        </div>
      )}

      {!isMusic && q && !error && results && results.length === 0 && !loading && (
        <div role="status" className="text-center py-16 text-muted">Aucun film ni série pour « {q} »</div>
      )}

      {!isMusic && q && !error && results && results.length > 0 && (
        <div className={`${POSTER_GRID} transition-opacity ${loading ? "opacity-60" : ""}`} aria-busy={loading}>
          {results.map((r) => (
            <ResultCard key={`${r.type}-${r.tmdbId}`} result={r} onOpen={() => setSelected(r)} />
          ))}
        </div>
      )}

      {selected && (
        <RequestSheet
          key={`${selected.type}-${selected.tmdbId}`}
          result={selected}
          onClose={() => setSelected(null)}
          onRequested={(status) => updateStatus(selected, status)}
          onOpenInNomad={() => openInNomad(selected)}
        />
      )}
    </div>
  );
};
