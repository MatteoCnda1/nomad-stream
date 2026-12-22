// Demandes de musique (page « Demander », onglet Musique) : albums, singles, EP et titres, par le
// service de demandes du LXC 103 (services/music-request, YouTube Music + yt-dlp, MP3 320k rangés
// dans /nas2/Music). Le jeton (MUSIC_REQUEST_TOKEN) reste sur la passerelle.
// Ce que la bibliothèque Plex a déjà est marqué « disponible », avec de quoi l'ouvrir dans Nomad.
import { normalize } from "./search.js";

// État d'une demande du service → état affiché par Nomad (mêmes mots que les films et séries)
const REQUEST_STATUS = { queued: "pending", downloading: "processing", done: "available", failed: "failed" };

// Pochettes relayées : seulement les images de YouTube Music, en HTTPS
const COVER_HOSTS = new Set(["lh3.googleusercontent.com", "yt3.googleusercontent.com", "yt3.ggpht.com", "i.ytimg.com"]);
export function isCoverUrl(value) {
  try {
    const u = new URL(value);
    return u.protocol === "https:" && COVER_HOSTS.has(u.hostname) && !u.username && !u.password && value.length < 600;
  } catch {
    return false;
  }
}
const coverPath = (url) => (url && isCoverUrl(url) ? `/api/request/cover?u=${encodeURIComponent(url)}` : null);

// Titre comparable : sans « (feat. …) », « [Deluxe] », casse ni accents ; un remix, un live ou
// une autre version reste distinct de l'original
const VERSION = /\b(?:re)?mix\b|\blive\b|\bversion\b|\bacousti|\binstrumental\b|(?<!radio )\bedit\b|\brework\b|\bcover\b/i;
const comparable = (s) =>
  normalize(String(s || "").replace(/\s*[([]([^)\]]*)[)\]]/g, (m, inner) => (VERSION.test(inner) ? ` ${inner}` : ""))).replace(/[^a-z0-9]/g, "");
const mainArtist = (s) => comparable(String(s || "").split(/\s*(?:&|,| feat\.? | ft\.? | x )\s*/i)[0]);

// Albums et titres de la bibliothèque, par artiste et titre (refait quand l'index change)
let matcher = { builtAt: -1 };
function libraryMatcher(index) {
  if (!index) return null;
  if (matcher.builtAt === index.builtAt) return matcher;
  const albums = new Map();
  const tracks = new Map();
  for (const e of index.entries) {
    if (e.type === "album") albums.set(`${mainArtist(e.item.parentTitle)}|${comparable(e.item.title)}`, e.item.id);
    if (e.type === "track" && e.albumKey) tracks.set(`${mainArtist(e.item.grandparentTitle)}|${comparable(e.item.title)}`, e.albumKey);
  }
  matcher = { builtAt: index.builtAt, albums, tracks };
  return matcher;
}

// Résultat du service → format de Nomad
export function formatMusicResult(r, index) {
  const m = libraryMatcher(index);
  const key = `${mainArtist(r.artist)}|${comparable(r.title)}`;
  // Album ou single déjà là ; un titre seul : l'album qui le contient
  const plexAlbum = m ? (r.kind === "song" ? m.tracks.get(key) : m.albums.get(key) || (r.kind === "single" ? m.tracks.get(key) : null)) : null;
  const req = r.request;
  const status = plexAlbum ? "available" : REQUEST_STATUS[req?.status] || "none";
  return {
    type: "music",
    kind: r.kind, // album | single | ep | song
    id: r.id,
    title: r.title,
    artist: r.artist,
    year: r.year ?? null,
    album: r.album ?? null,
    cover: coverPath(r.cover),
    status,
    plexAlbumId: plexAlbum ? String(plexAlbum) : null,
    // Demande en cours : avancement ; en échec : la raison
    progress: req && req.status === "downloading" ? { done: req.tracksDone || 0, total: req.tracksTotal || 0 } : null,
    error: req?.status === "failed" || (req?.status === "done" && req.error) ? req.error : null,
  };
}

export class MusicRequestError extends Error {
  constructor(message, status) {
    super(message);
    this.status = status;
  }
}

export function createMusicRequests({ url, token, timeoutMs = 20000 }) {
  const base = String(url || "").replace(/\/+$/, "");
  const enabled = !!(base && token);

  async function call(path, { method = "GET", body } = {}) {
    let res;
    try {
      res = await fetch(`${base}${path}`, {
        method,
        headers: { "X-Nomad-Token": token, ...(body && { "Content-Type": "application/json" }) },
        body: body && JSON.stringify(body),
        signal: AbortSignal.timeout(timeoutMs),
      });
    } catch (e) {
      throw new MusicRequestError(`Service de musique injoignable (${e.name === "TimeoutError" ? "délai dépassé" : e.message})`, 502);
    }
    const data = await res.json().catch(() => null);
    if (!res.ok) throw new MusicRequestError(data?.error || `Le service de musique a répondu ${res.status}`, res.status);
    return data;
  }

  return {
    enabled,
    search: async (q) => (await call(`/search?q=${encodeURIComponent(q)}`))?.results || [],
    request: async (kind, id) => call("/requests", { method: "POST", body: { kind, id } }),
    list: async () => (await call("/requests"))?.requests || [],
  };
}
