import { HubData, MediaItem, MediaDetail, ShowDetail, ArtistDetail, AlbumDetail, SearchResults, MusicGenre, GenreMix, RequestResult, RequestShow, RequestStatus, MusicKind, MusicRequestResult, Playlist, SpotifyPreview, SpotifyProgress } from "./types";

const BASE_URL = "";

// Cache mémoire client ultra-rapide (SWR / 0ms sur navigation d'onglets)
interface CacheEntry<T> {
  data: T;
  timestamp: number;
}
const apiCache = new Map<string, CacheEntry<any>>();
// Requêtes en cours : un préchargement et un clic simultanés ne déclenchent qu'un seul appel
const inFlight = new Map<string, Promise<any>>();

async function cachedFetch<T>(url: string, ttlMs = 30000): Promise<T> {
  const cached = apiCache.get(url);
  if (cached && Date.now() - cached.timestamp < ttlMs) {
    return cached.data;
  }
  const pending = inFlight.get(url);
  if (pending) return pending;

  const request = (async () => {
    try {
      const res = await fetch(url);
      if (res.status === 401) {
        // Cookie d'accès absent ou expiré : réveiller la porte d'entrée
        window.dispatchEvent(new CustomEvent("nomad-auth-required"));
        throw new Error("Authentification requise");
      }
      if (!res.ok) throw new Error(`HTTP Error [${res.status}]`);
      const data = await res.json();
      apiCache.set(url, { data, timestamp: Date.now() });
      return data as T;
    } finally {
      inFlight.delete(url);
    }
  })();
  inFlight.set(url, request);
  return request;
}

// Identifiant de cet appareil auprès de Plex (une session de transcodage par appareil).
// crypto.randomUUID n'existe qu'en contexte sécurisé (HTTPS) : on passe par getRandomValues.
export function getDeviceId(): string {
  const KEY = "nomad-device-id";
  try {
    const existing = localStorage.getItem(KEY);
    if (existing && /^[A-Za-z0-9-]{8,64}$/.test(existing)) return existing;
  } catch {
    // Stockage indisponible
  }
  const bytes = crypto.getRandomValues(new Uint8Array(12));
  const id = Array.from(bytes, (b) => b.toString(16).padStart(2, "0")).join("");
  try {
    localStorage.setItem(KEY, id);
  } catch {
    // Ignore
  }
  return id;
}

export function clearApiCache(endpointPrefix?: string) {
  if (!endpointPrefix) {
    apiCache.clear();
    return;
  }
  for (const key of apiCache.keys()) {
    if (key.includes(endpointPrefix)) {
      apiCache.delete(key);
    }
  }
}

export async function fetchServerStatus(): Promise<{ status: string; serverName: string; plexUrl: string; version?: string }> {
  return cachedFetch(`${BASE_URL}/api/status`, 15000);
}

export async function fetchHubs(): Promise<HubData> {
  return cachedFetch(`${BASE_URL}/api/hubs`, 30000);
}

export async function fetchMovies(offset = 0, limit = 40, sort = "titleSort:asc"): Promise<{ items: MediaItem[]; totalSize: number }> {
  return cachedFetch(`${BASE_URL}/api/movies?offset=${offset}&limit=${limit}&sort=${encodeURIComponent(sort)}`, 60000);
}

// Séries (`series`) ou animés (`anime`) : une seule bibliothèque Plex, séparée par le serveur
export type ShowKind = "series" | "anime";

export async function fetchShows(offset = 0, limit = 40, sort = "titleSort:asc", kind?: ShowKind): Promise<{ items: MediaItem[]; totalSize: number }> {
  const filter = kind ? `&kind=${kind}` : "";
  return cachedFetch(`${BASE_URL}/api/shows?offset=${offset}&limit=${limit}&sort=${encodeURIComponent(sort)}${filter}`, 60000);
}

export async function fetchShowDetail(id: string): Promise<ShowDetail> {
  return cachedFetch(`${BASE_URL}/api/shows/${id}`, 120000);
}

export async function fetchMusicArtists(offset = 0, limit = 50, sort = "titleSort:asc"): Promise<{ items: MediaItem[]; totalSize: number }> {
  return cachedFetch(`${BASE_URL}/api/music/artists?offset=${offset}&limit=${limit}&sort=${encodeURIComponent(sort)}`, 120000);
}

export async function fetchArtistDetail(id: string): Promise<ArtistDetail> {
  return cachedFetch(`${BASE_URL}/api/music/artists/${id}`, 120000);
}

export async function fetchAlbumDetail(id: string): Promise<AlbumDetail> {
  return cachedFetch(`${BASE_URL}/api/music/albums/${id}`, 120000);
}

export async function fetchMetadata(id: string): Promise<MediaDetail> {
  return cachedFetch(`${BASE_URL}/api/metadata/${id}`, 300000);
}

// Épisode suivant d'un épisode, proposé à la fin de la lecture (null : dernier de la série)
export async function fetchNextEpisode(id: string): Promise<MediaItem | null> {
  const res = await fetch(`${BASE_URL}/api/metadata/${id}/next`);
  if (!res.ok) throw new Error(`HTTP ${res.status}`);
  return (await res.json()).next ?? null;
}

// Préchargement (au toucher d'une vignette, à l'ouverture d'une fiche) : le lancement devient instantané
export function prefetchMetadata(id: string) {
  fetchMetadata(id).catch(() => {});
}

export async function searchPlex(query: string): Promise<SearchResults> {
  if (!query || query.trim().length === 0) {
    return { top: null, movies: [], shows: [], artists: [], albums: [], tracks: [] };
  }
  // Cache court de 15s pour les requêtes de recherche
  return cachedFetch(`${BASE_URL}/api/search?q=${encodeURIComponent(query)}`, 15000);
}

// Lecture continue : titres proches de `seedId`, hors titres déjà dans la file
export async function fetchRadio(seedId: string, excludeIds: string[], limit = 20): Promise<MediaItem[]> {
  const params = new URLSearchParams({ seed: seedId, exclude: excludeIds.join(","), limit: String(limit) });
  const res = await fetch(`${BASE_URL}/api/music/radio?${params}`);
  if (!res.ok) throw new Error(`HTTP Error [${res.status}]`);
  return (await res.json()).items;
}

// Genres de la musique (#50) : les dossiers de genre de la bibliothèque, avec leur mosaïque
export async function fetchMusicGenres(): Promise<MusicGenre[]> {
  return (await cachedFetch<{ items: MusicGenre[] }>(`${BASE_URL}/api/music/genres`, 300000)).items;
}

// Mix tout fait d'un genre : un nouveau tirage à chaque appel
export async function fetchGenreMix(genreId: string, limit = 100): Promise<GenreMix> {
  const res = await fetch(`${BASE_URL}/api/music/genres/${encodeURIComponent(genreId)}/mix?limit=${limit}`);
  if (!res.ok) throw new Error(res.status === 503 ? "Bibliothèque en cours d'indexation" : `HTTP Error [${res.status}]`);
  return res.json();
}

// Barre de recherche de l'onglet Musique : artistes seulement (recherche approximative)
export async function searchArtists(query: string): Promise<MediaItem[]> {
  const res = await cachedFetch<SearchResults>(`${BASE_URL}/api/search?q=${encodeURIComponent(query)}&types=artist`, 15000);
  return res.artists;
}

// --- Demandes de films et séries absents de Plex (Seerr, côté serveur) ---

// Demandes possibles sur ce serveur : films et séries (Seerr), musique (service du LXC 103).
// Rien hors connexion.
export async function fetchRequestFeatures(): Promise<{ enabled: boolean; music: boolean }> {
  return cachedFetch<{ enabled: boolean; music?: boolean }>(`${BASE_URL}/api/request/status`, 300000)
    .then((r) => ({ enabled: !!r.enabled, music: !!r.music }))
    .catch(() => ({ enabled: false, music: false }));
}

// Page « Demander » présente ? (l'une ou l'autre des deux sortes de demandes)
export async function fetchRequestsEnabled(): Promise<boolean> {
  return fetchRequestFeatures().then((f) => f.enabled || f.music);
}

async function requestJson<T>(url: string, init?: RequestInit): Promise<T> {
  const res = await fetch(url, init);
  const data = await res.json().catch(() => null);
  if (!res.ok) throw new Error(data?.error || `Erreur ${res.status}`);
  return data as T;
}

export async function searchRequests(query: string, page = 1): Promise<{ page: number; totalPages: number; results: RequestResult[] }> {
  return requestJson(`${BASE_URL}/api/request/search?q=${encodeURIComponent(query)}&page=${page}`);
}

export async function fetchRequestShow(tmdbId: number): Promise<RequestShow> {
  return requestJson(`${BASE_URL}/api/request/show/${tmdbId}`);
}

// Demande transmise à Radarr ou Sonarr par Seerr : le téléchargement part aussitôt
export async function sendRequest(body: { type: "movie" | "show"; tmdbId: number; seasons?: number[] }): Promise<{ status: RequestStatus; seasons?: number[] }> {
  return requestJson(`${BASE_URL}/api/request`, {
    method: "POST",
    headers: { "Content-Type": "application/json" },
    body: JSON.stringify(body),
  });
}

export async function searchMusicRequests(query: string): Promise<{ results: MusicRequestResult[] }> {
  return requestJson(`${BASE_URL}/api/request/music/search?q=${encodeURIComponent(query)}`);
}

// Album, single, EP ou titre : téléchargé dans l'ordre d'arrivée, puis ajouté à la musique de Nomad
export async function sendMusicRequest(kind: MusicKind, id: string): Promise<MusicRequestResult> {
  return requestJson(`${BASE_URL}/api/request/music`, {
    method: "POST",
    headers: { "Content-Type": "application/json" },
    body: JSON.stringify({ kind, id }),
  });
}

// --- Import de playlists Spotify (server/spotify-import.js) ---

export async function previewSpotifyPlaylist(profileId: string, url: string): Promise<SpotifyPreview> {
  return requestJson(`${BASE_URL}/api/profiles/${profileId}/spotify/preview?url=${encodeURIComponent(url)}`);
}

// Import, ou mise à jour de la playlist déjà importée depuis ce lien
export async function importSpotifyPlaylist(
  profileId: string,
  url: string,
): Promise<{ playlist: Playlist; created: boolean; progress: SpotifyProgress; error: string | null }> {
  return requestJson(`${BASE_URL}/api/profiles/${profileId}/spotify/import`, {
    method: "POST",
    headers: { "Content-Type": "application/json" },
    body: JSON.stringify({ url }),
  });
}

// Avancement (les titres arrivés sont rangés au passage par la passerelle)
export async function fetchSpotifyProgress(
  profileId: string,
  playlistId: string,
): Promise<{ playlist: Playlist; progress: SpotifyProgress; job: { status: string; error: string | null } | null }> {
  return requestJson(`${BASE_URL}/api/profiles/${profileId}/playlists/${playlistId}/spotify`, { cache: "no-store" });
}

type TimelineParams = {
  ratingKey: string;
  key?: string;
  state: "playing" | "paused" | "stopped";
  time: number;
  duration: number;
  type?: "track"; // musique : pas de position de reprise propre à un profil
};

export const PROGRESS_SAVED = "nomad-progress-saved";

// Les réponses mises en cache contiennent la position de reprise : on les oublie après chaque rapport
function forgetProgress(ratingKey: string) {
  apiCache.delete(`${BASE_URL}/api/hubs`);
  apiCache.delete(`${BASE_URL}/api/metadata/${ratingKey}`);
  clearApiCache("/api/shows/");
}

export async function reportTimeline(params: TimelineParams): Promise<void> {
  try {
    await fetch(`${BASE_URL}/api/timeline`, {
      method: "POST",
      headers: { "Content-Type": "application/json" },
      body: JSON.stringify({ ...params, client: getDeviceId() }),
    });
    forgetProgress(params.ratingKey);
    // Fin de lecture d'une vidéo enregistrée : la fiche d'une série restée ouverte sous le lecteur
    // se met à jour (épisode à proposer, épisodes vus)
    if (params.state === "stopped" && params.type !== "track") {
      window.dispatchEvent(new CustomEvent(PROGRESS_SAVED, { detail: params.ratingKey }));
    }
  } catch (err) {
    console.warn("Timeline reporting failed:", err);
  }
}

// Variante pour la fermeture de page : navigator.sendBeacon survit à la destruction de l'onglet
export function beaconTimeline(params: TimelineParams) {
  const body = new Blob([JSON.stringify({ ...params, client: getDeviceId() })], { type: "application/json" });
  navigator.sendBeacon?.(`${BASE_URL}/api/timeline`, body);
  forgetProgress(params.ratingKey);
}

// Bilan d'une lecture pour le journal du serveur (envoyé à la fermeture du lecteur)
export type PlaybackSummary = {
  id: string;
  title: string;
  mode: "direct" | "hls" | "abr" | "local" | null;
  quality: string | null;
  ttffMs: number | null;
  watchedS: number;
  stalls: number;
  stallMs: number;
  qualitySwitches: number;
  restarts: number;
  cause: "network" | "transcoder" | null;
  bandwidthKbps: number | null;
  droppedFrames: number;
  totalFrames: number;
  error: string | null;
  recoveries: number; // lectures figées rattrapées par le lecteur
  endReason: "closed" | "pagehide" | "error";
  events: string[]; // derniers événements du lecteur (attente, erreur, relance, AirPlay…)
};

export function beaconPlaybackLog(summary: PlaybackSummary) {
  const body = new Blob([JSON.stringify({ ...summary, client: getDeviceId() })], { type: "application/json" });
  navigator.sendBeacon?.(`${BASE_URL}/api/playback/log`, body);
}

// --- Authentification (code d'accès partagé) ---

export async function checkAuth(): Promise<{ enabled: boolean; authed: boolean }> {
  try {
    const res = await fetch(`${BASE_URL}/api/auth/check`);
    if (!res.ok) return { enabled: true, authed: false };
    return await res.json();
  } catch {
    // Hors connexion : ne pas bloquer l'accès aux téléchargements
    return { enabled: false, authed: true };
  }
}

export async function login(code: string): Promise<boolean> {
  try {
    const res = await fetch(`${BASE_URL}/api/auth`, {
      method: "POST",
      headers: { "Content-Type": "application/json" },
      body: JSON.stringify({ code }),
    });
    return res.ok;
  } catch {
    return false;
  }
}
