// Demandes de films et de séries absents de Plex, par l'API de Seerr (LXC 103, port 5055).
//
// Pourquoi Seerr plutôt que Sonarr et Radarr directement : Seerr fait déjà la recherche TMDB en
// français, sait ce que Plex possède (synchronisation de la bibliothèque) et ce qui est déjà
// demandé, et transmet la demande au bon service avec les bons réglages (dossiers /nas2, profil
// HD-1080p, type « anime » et dossier des animés repérés par le mot-clé TMDB). Radarr et Sonarr
// ajoutent alors le titre avec la recherche de ce seul titre (preventSearch désactivé dans Seerr),
// jamais une recherche globale.
//
// La clé d'API de Seerr reste sur la passerelle (SEERR_API_KEY) : le navigateur ne parle qu'à
// /api/request/*. Une demande faite avec cette clé est faite au nom de l'administrateur de Seerr,
// donc approuvée d'office : le téléchargement part tout de suite.
//
// États de Seerr (MediaStatus) : 1 inconnu, 2 en attente d'approbation, 3 en cours, 4 en partie
// disponible, 5 disponible, 6 sur liste noire, 7 supprimé.

const MEDIA_STATUS = { 2: "pending", 3: "processing", 4: "partial", 5: "available", 6: "blocked" };
export const mediaStatus = (code) => MEDIA_STATUS[code] || "none";

// Demande (MediaRequest.status) : 1 en attente d'approbation, 2 approuvée, 3 refusée, 4 en échec,
// 5 terminée. Une demande refusée ou en échec peut être refaite.
const REQUEST_STATUS = { 1: "pending", 2: "processing", 5: "processing" };

// Ordre de priorité quand plusieurs sources renseignent une saison
const RANK = { none: 0, blocked: 1, pending: 2, processing: 3, partial: 4, available: 5 };
const strongest = (a, b) => (RANK[b] > RANK[a] ? b : a);

// Affiches TMDB servies par la passerelle (le navigateur ne contacte pas TMDB, et le service
// worker ne garde pas ces images sans fin dans son cache)
export const POSTER_SIZES = new Set(["w185", "w342", "w500"]);
export const isPosterFile = (v) => typeof v === "string" && /^[A-Za-z0-9_-]{4,64}\.(?:jpg|png)$/.test(v);
const posterUrl = (path, size = "w342") => {
  const file = typeof path === "string" ? path.replace(/^\//, "") : "";
  return isPosterFile(file) ? `/api/request/poster/${size}/${file}` : null;
};

const yearOf = (date) => (typeof date === "string" && /^\d{4}/.test(date) ? Number(date.slice(0, 4)) : null);

// Résultat de recherche Seerr (film ou série) → format de Nomad
export function formatResult(r) {
  if (r?.mediaType !== "movie" && r?.mediaType !== "tv") return null;
  const status = mediaStatus(r.mediaInfo?.status);
  return {
    type: r.mediaType === "movie" ? "movie" : "show",
    tmdbId: r.id,
    title: r.title || r.name || "",
    originalTitle: r.originalTitle || r.originalName || null,
    year: yearOf(r.releaseDate || r.firstAirDate),
    overview: r.overview || "",
    poster: posterUrl(r.posterPath),
    status,
    // Fiche Plex correspondante, pour l'ouvrir dans Nomad quand le titre est là
    plexId: status === "available" || status === "partial" ? r.mediaInfo?.ratingKey || null : null,
  };
}

// Saisons d'une série (fiche Seerr /tv/:id) avec l'état de chacune. Les épisodes spéciaux
// (saison 0) ne sont pas proposés : Seerr ne les demande pas (réglage enableSpecialEpisodes).
export function formatShow(t) {
  const known = new Map((t.mediaInfo?.seasons || []).map((s) => [s.seasonNumber, mediaStatus(s.status)]));
  for (const req of t.mediaInfo?.requests || []) {
    const st = REQUEST_STATUS[req.status];
    if (!st) continue;
    for (const s of req.seasons || []) known.set(s.seasonNumber, strongest(known.get(s.seasonNumber) || "none", st));
  }
  const seasons = (t.seasons || [])
    .filter((s) => s.seasonNumber > 0)
    .map((s) => ({
      number: s.seasonNumber,
      name: s.name || `Saison ${s.seasonNumber}`,
      episodes: s.episodeCount || 0,
      year: yearOf(s.airDate),
      status: known.get(s.seasonNumber) || "none",
    }));
  return {
    ...formatResult({ ...t, mediaType: "tv" }),
    seasons,
  };
}

// Le validateur d'API de Seerr refuse les caractères réservés non encodés (« l'ami », « (500) »)
const encodeQuery = (q) =>
  encodeURIComponent(q).replace(/[!'()*]/g, (c) => `%${c.charCodeAt(0).toString(16).toUpperCase()}`);

export class SeerrError extends Error {
  constructor(message, status) {
    super(message);
    this.status = status;
  }
}

export function createSeerr({ url, apiKey, timeoutMs = 10000 }) {
  const base = String(url || "").replace(/\/+$/, "");
  const enabled = !!(base && apiKey);

  async function call(path, { method = "GET", body } = {}) {
    let res;
    try {
      res = await fetch(`${base}/api/v1${path}`, {
        method,
        headers: { "X-Api-Key": apiKey, Accept: "application/json", ...(body && { "Content-Type": "application/json" }) },
        body: body && JSON.stringify(body),
        signal: AbortSignal.timeout(timeoutMs),
      });
    } catch (e) {
      throw new SeerrError(`Seerr injoignable (${e.name === "TimeoutError" ? "délai dépassé" : e.message})`, 502);
    }
    const data = await res.json().catch(() => null);
    if (!res.ok) throw new SeerrError(data?.message || `Seerr a répondu ${res.status}`, res.status);
    return data;
  }

  return {
    enabled,
    async search(q, page = 1) {
      const data = await call(`/search?query=${encodeQuery(q)}&page=${page}&language=fr`);
      return {
        page: data?.page || page,
        totalPages: data?.totalPages || 0,
        results: (data?.results || []).map(formatResult).filter(Boolean),
      };
    },
    async show(tmdbId) {
      return formatShow(await call(`/tv/${tmdbId}?language=fr`));
    },
    // Demande approuvée d'office (clé de l'administrateur) : Radarr ou Sonarr ajoute le titre et
    // lance sa recherche. Renvoie l'état de la demande (pending si Seerr attend une approbation).
    async request({ type, tmdbId, seasons }) {
      const data = await call("/request", {
        method: "POST",
        body: type === "movie" ? { mediaType: "movie", mediaId: tmdbId } : { mediaType: "tv", mediaId: tmdbId, seasons },
      });
      return { id: data?.id ?? null, status: REQUEST_STATUS[data?.status] || "pending" };
    },
  };
}
