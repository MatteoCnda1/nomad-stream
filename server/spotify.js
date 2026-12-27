// Lecture d'une playlist Spotify publique, sans compte ni API : l'API de Spotify répond 403
// (« Active premium subscription required ») depuis décembre 2026. La page d'intégration
// publique (open.spotify.com/embed/playlist/<id>) porte la playlist dans son
// <script id="__NEXT_DATA__"> : props.pageProps.state.data.entity (nom, sous-titre, pochette et
// trackList : uri, title, subtitle = artistes séparés par des virgules, duration en ms).
//
// Limite : la page d'intégration ne donne que les 100 premiers titres (vérifié le 27/12/2026 :
// « All Out 2010s », 150 titres, en donne 100). Le jeton anonyme qu'elle contient ne sert pas
// à paginer (l'API répond 429 QUOTA_EXCEEDED). Le nombre réel de titres est lu dans la page
// publique de la playlist (<meta name="music:song_count">), pour l'annoncer clairement.
// Une playlist privée (ou un lien faux) : la page d'intégration répond « Page not found ».

export const MAX_READABLE = 100;
const ID = /^[A-Za-z0-9]{22}$/;
const BROWSER_UA = "Mozilla/5.0 (X11; Linux x86_64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0 Safari/537.36";
const BOT_UA = "Mozilla/5.0 (compatible; Nomad/1.0)";

export class SpotifyError extends Error {
  constructor(message, status) {
    super(message);
    this.status = status;
  }
}

export const isSpotifyPlaylistId = (v) => typeof v === "string" && ID.test(v);
export const isSpotifyTrackId = isSpotifyPlaylistId;

// Lien collé par l'utilisateur → identifiant de la playlist, ou null.
// open.spotify.com/playlist/<id> (avec ou sans ?si=…, /intl-fr/, /embed/), spotify:playlist:<id>
export function parsePlaylistId(input) {
  const s = String(input ?? "").trim();
  if (!s || s.length > 500) return null;
  if (ID.test(s)) return s;
  const uri = /^spotify:(?:user:[^:]+:)?playlist:([A-Za-z0-9]{22})$/.exec(s);
  if (uri) return uri[1];
  let url;
  try {
    url = new URL(/^[a-z]+:\/\//i.test(s) ? s : `https://${s}`);
  } catch {
    return null;
  }
  if (!/^(open|play)\.spotify\.com$/.test(url.hostname)) return null;
  const m = /^(?:\/intl-[a-z-]+)?(?:\/embed)?(?:\/user\/[^/]+)?\/playlist\/([A-Za-z0-9]{22})\/?$/.exec(url.pathname);
  return m ? m[1] : null;
}

// Pochettes relayées par la passerelle : seulement les images de Spotify, en HTTPS
const COVER_HOSTS = /^(?:[a-z0-9-]+\.)?(?:scdn\.co|spotifycdn\.com)$/;
export function isSpotifyCoverUrl(value) {
  try {
    const u = new URL(value);
    return u.protocol === "https:" && COVER_HOSTS.test(u.hostname) && !u.username && !u.password && value.length < 600;
  } catch {
    return false;
  }
}
export const spotifyCoverPath = (url) => (url && isSpotifyCoverUrl(url) ? `/api/spotify/cover?u=${encodeURIComponent(url)}` : null);

// Entité de la page d'intégration → playlist de Nomad
export function parseEmbed(html) {
  const m = /<script id="__NEXT_DATA__" type="application\/json">([\s\S]*?)<\/script>/.exec(html);
  if (!m) throw new SpotifyError("Page de Spotify illisible (format inattendu)", 502);
  let data;
  try {
    data = JSON.parse(m[1]);
  } catch {
    throw new SpotifyError("Page de Spotify illisible (format inattendu)", 502);
  }
  const props = data?.props?.pageProps;
  const entity = props?.state?.data?.entity;
  if (!entity || props?.status === 404) return null;
  if (entity.type && entity.type !== "playlist") return null;
  const sources = entity.coverArt?.sources || entity.images || [];
  const biggest = [...sources].sort((a, b) => (b.width || 0) - (a.width || 0))[0];
  const seen = new Set();
  const tracks = [];
  for (const t of Array.isArray(entity.trackList) ? entity.trackList : []) {
    // Fichiers locaux, épisodes de podcast : pas de titre Spotify à rapprocher
    const sid = /^spotify:track:([A-Za-z0-9]{22})$/.exec(t?.uri || "")?.[1];
    if (!sid || seen.has(sid) || typeof t.title !== "string" || !t.title.trim()) continue;
    seen.add(sid); // un titre présent deux fois n'est gardé qu'une fois
    tracks.push({
      sid,
      title: t.title.trim().slice(0, 200),
      artists: String(t.subtitle || "")
        .split(",")
        .map((a) => a.replace(/ /g, " ").trim())
        .filter(Boolean)
        .slice(0, 5),
      durationMs: Number.isFinite(t.duration) && t.duration > 0 ? Math.round(t.duration) : null,
    });
  }
  return {
    name: String(entity.name || entity.title || "Playlist Spotify").slice(0, 120),
    owner: String(entity.subtitle || "").replace(/ /g, " ").slice(0, 120),
    cover: biggest?.url || null,
    tracks,
    listed: Array.isArray(entity.trackList) ? entity.trackList.length : 0,
  };
}

export const parseSongCount = (html) => {
  const m = /<meta[^>]+name="music:song_count"[^>]+content="(\d+)"/.exec(html) || /content="(\d+)"[^>]+name="music:song_count"/.exec(html);
  return m ? Number(m[1]) : null;
};

export function createSpotify({ baseUrl = "https://open.spotify.com", timeoutMs = 15000, ttlMs = 2 * 60 * 1000 } = {}) {
  const base = String(baseUrl).replace(/\/+$/, "");
  const cache = new Map(); // id -> { at, playlist }

  async function get(path, ua) {
    let res;
    try {
      res = await fetch(`${base}${path}`, {
        headers: { "User-Agent": ua, "Accept-Language": "fr-FR,fr;q=0.9" },
        signal: AbortSignal.timeout(timeoutMs),
        redirect: "follow",
      });
    } catch (e) {
      throw new SpotifyError(`Spotify injoignable (${e.name === "TimeoutError" ? "délai dépassé" : e.message})`, 502);
    }
    return { status: res.status, html: await res.text() };
  }

  // Playlist publique : { id, name, owner, cover, tracks, total, truncated }. total : nombre de
  // titres annoncé par Spotify (null s'il n'a pas pu être lu) ; truncated : seuls les 100
  // premiers ont pu être lus
  async function getPlaylist(id) {
    if (!isSpotifyPlaylistId(id)) throw new SpotifyError("Lien de playlist Spotify invalide", 400);
    const hit = cache.get(id);
    if (hit && Date.now() - hit.at < ttlMs) return hit.playlist;
    const { status, html } = await get(`/embed/playlist/${id}`, BROWSER_UA);
    if (status === 429 || status >= 500) throw new SpotifyError(`Spotify a répondu ${status}, réessayez dans un moment`, 502);
    const parsed = status === 404 ? null : parseEmbed(html);
    if (!parsed) {
      throw new SpotifyError(
        "Playlist introuvable : le lien est faux, ou la playlist est privée. Rendez-la publique dans Spotify (Partager > Rendre publique), puis réessayez.",
        404,
      );
    }
    let total = parsed.listed;
    // Liste pleine : la playlist en a peut-être davantage (nombre lu dans sa page publique)
    if (parsed.listed >= MAX_READABLE) {
      const page = await get(`/playlist/${id}`, BOT_UA).catch(() => null);
      total = (page?.status === 200 && parseSongCount(page.html)) || null;
    }
    const playlist = {
      id,
      url: `https://open.spotify.com/playlist/${id}`,
      name: parsed.name,
      owner: parsed.owner,
      cover: parsed.cover,
      tracks: parsed.tracks,
      total,
      truncated: total === null ? parsed.listed >= MAX_READABLE : total > parsed.listed,
    };
    cache.set(id, { at: Date.now(), playlist });
    if (cache.size > 50) cache.delete(cache.keys().next().value);
    return playlist;
  }

  return { getPlaylist };
}
