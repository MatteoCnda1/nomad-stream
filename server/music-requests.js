// Demandes de musique (page « Demander », onglet Musique) : artistes (leurs 20 titres les plus
// écoutés qui manquent), albums, singles, EP et titres, par le
// service de demandes du LXC 103 (services/music-request, YouTube Music + yt-dlp, MP3 320k rangés
// dans /nas2/Music). Le jeton (MUSIC_REQUEST_TOKEN) reste sur la passerelle.
// Ce que la bibliothèque Plex a déjà est marqué « disponible », avec de quoi l'ouvrir dans Nomad.
import { normalize } from "./search.js";

// État d'une demande du service → état affiché par Nomad (mêmes mots que les films et séries) ;
// terminée avec des titres manquants (« 17 / 20 ») : en partie
// waiting : album confié à Lidarr (torrent), en attente de son import
const REQUEST_STATUS = { queued: "pending", downloading: "processing", waiting: "processing", done: "available", failed: "failed" };
const incomplete = (req) => req?.status === "done" && (req.tracksDone || 0) < (req.tracksTotal || 0);
const requestStatus = (req) => (incomplete(req) ? "partial" : REQUEST_STATUS[req?.status] || "none");

// Noms YouTube Music → noms Plex que la comparaison simple ne trouve pas (comme le service)
const ARTIST_ALIASES = { gims: "Maitre Gims" };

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
const aliased = (s) => ARTIST_ALIASES[comparable(s)] || s;
const splitArtists = (s) => String(s || "").split(/\s*(?:&|,| feat\.? | ft\.? | x )\s*/i).filter(Boolean);
const mainArtist = (s) => comparable(aliased(String(s || "").split(/\s*(?:&|,| feat\.? | ft\.? | x )\s*/i)[0]));

// « Titre - Radio Edit », « Titre - Live at X », « Titre - 2011 Remaster » (façon Spotify) :
// le complément passe entre parenthèses, puis compte ou non comme une version (comparable)
const dashed = (s) => String(s || "").replace(/\s+-\s+([^-]+)$/, " ($1)");

// Albums et titres de la bibliothèque, par artiste et titre (refait quand l'index change)
let matcher = { builtAt: -1 };
function libraryMatcher(index) {
  if (!index) return null;
  if (matcher.builtAt === index.builtAt) return matcher;
  const albums = new Map();
  const tracks = new Map();
  const artists = new Map();
  // Titres eux-mêmes (import de playlists) : par artiste (de l'album ou du titre) et titre, et par titre seul
  const trackItems = new Map();
  const byTitle = new Map();
  const push = (map, key, item) => {
    const list = map.get(key);
    if (!list) map.set(key, [item]);
    else if (!list.includes(item)) list.push(item);
  };
  for (const e of index.entries) {
    if (e.type === "artist") artists.set(mainArtist(e.item.title), e.item.id);
    if (e.type === "album") albums.set(`${mainArtist(e.item.parentTitle)}|${comparable(e.item.title)}`, e.item.id);
    if (e.type === "track" && e.albumKey) tracks.set(`${mainArtist(e.item.grandparentTitle)}|${comparable(e.item.title)}`, e.albumKey);
    if (e.type === "track") {
      const title = comparable(dashed(e.item.title));
      if (!title) continue;
      // Chaque artiste de l'album et du titre (« Angèle & Roméo Elvis »)
      for (const a of [e.item.grandparentTitle, e.item.originalTitle]) {
        for (const part of splitArtists(a)) push(trackItems, `${mainArtist(part)}|${title}`, e.item);
      }
      push(byTitle, title, e.item);
    }
  }
  matcher = { builtAt: index.builtAt, albums, tracks, artists, trackItems, byTitle };
  return matcher;
}

// Source et qualité des titres faits, telles que le service les donne (« FLAC · Soulseek »)
export function cleanSources(sources) {
  if (!sources || typeof sources !== "object") return null;
  const out = {};
  for (const [label, n] of Object.entries(sources).slice(0, 10)) {
    if (typeof label === "string" && label.length <= 40 && Number.isInteger(n) && n > 0) out[label] = n;
  }
  return Object.keys(out).length ? out : null;
}

// Résultat du service → format de Nomad
export function formatMusicResult(r, index) {
  const m = libraryMatcher(index);
  const key = `${mainArtist(r.artist)}|${comparable(r.title)}`;
  const isArtist = r.kind === "artist";
  // Album ou single déjà là ; un titre seul : l'album qui le contient. Un artiste déjà dans la
  // bibliothèque s'ouvre dans Nomad, mais ses titres manquants se demandent toujours
  const plexAlbum =
    m && !isArtist ? (r.kind === "song" ? m.tracks.get(key) : m.albums.get(key) || (r.kind === "single" ? m.tracks.get(key) : null)) : null;
  const plexArtist = m && isArtist ? m.artists.get(mainArtist(r.title)) : null;
  const req = r.request;
  const status = plexAlbum ? "available" : requestStatus(req);
  return {
    type: "music",
    kind: r.kind, // artist | album | single | ep | song
    id: r.id,
    title: r.title,
    artist: r.artist,
    year: r.year ?? null,
    album: r.album ?? null,
    cover: coverPath(r.cover),
    status,
    plexAlbumId: plexAlbum ? String(plexAlbum) : null,
    plexArtistId: plexArtist ? String(plexArtist) : null,
    // En cours ou terminée en partie : titres faits sur le total ; en échec : la raison
    progress: req && (req.status === "downloading" || req.status === "waiting" || incomplete(req)) ? { done: req.tracksDone || 0, total: req.tracksTotal || 0 } : null,
    error: req?.status === "failed" || (req?.status === "done" && req.error) ? req.error : null,
    note: req?.note || null, // « déjà tous dans la bibliothèque »
    sources: cleanSources(req?.sources), // { "FLAC · Soulseek": 8, "MP3 · YouTube": 2 }
  };
}

// Titre de la bibliothèque qui correspond à un titre venu d'ailleurs (playlist Spotify) :
// { title, artists: [...], durationMs }. Même titre comparable (sans « feat. », « radio edit »
// ni « remastered » ; un remix ou un live reste distinct) et l'un des artistes, la durée la plus
// proche départageant plusieurs versions ; écart de plus de 90 s : pas le même enregistrement.
// Sans artiste commun (nom écrit autrement dans Plex), un titre unique de même durée (±3 s).
// Renvoie l'élément de la bibliothèque (format de Nomad) ou null.
export function matchLibraryTrack(index, { title, artists = [], durationMs = null }) {
  const m = libraryMatcher(index);
  const t = comparable(dashed(title));
  if (!m || !t) return null;
  const delta = (item) => (durationMs && item.duration ? Math.abs(item.duration - durationMs) : 0);
  const candidates = [];
  for (const a of artists.slice(0, 5)) {
    for (const item of m.trackItems.get(`${mainArtist(a)}|${t}`) || []) if (!candidates.includes(item)) candidates.push(item);
  }
  const close = candidates.filter((c) => delta(c) <= 90_000).sort((a, b) => delta(a) - delta(b));
  if (close.length) return close[0];
  if (!durationMs) return null;
  const same = (m.byTitle.get(t) || []).filter((c) => c.duration && delta(c) <= 3000);
  return same.length === 1 ? same[0] : null;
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
    // Lot de titres (import d'une playlist) : [{ ref, title, artists, durationMs }]
    requestTracks: async (id, title, tracks) => call("/requests", { method: "POST", body: { kind: "tracks", id, title, tracks } }),
    // Une demande et, pour un lot, l'état de chaque titre (null si le service ne la connaît pas)
    job: async (kind, id) => {
      try {
        return await call(`/requests/${encodeURIComponent(kind)}/${encodeURIComponent(id)}`);
      } catch (e) {
        if (e.status === 404) return null;
        throw e;
      }
    },
    list: async () => (await call("/requests"))?.requests || [],
  };
}
