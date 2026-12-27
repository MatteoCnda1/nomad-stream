// Faux open.spotify.com pour les tests : page d'intégration d'une playlist (__NEXT_DATA__, comme
// la vraie le 27/12/2026, limitée à 100 titres) et page publique (nombre de titres).
import http from "node:http";

// Identifiant Spotify de 22 caractères tiré d'un nom court
export const sid = (name) => (name.replace(/[^A-Za-z0-9]/g, "") + "0".repeat(22)).slice(0, 22);
export const PLAYLIST_ID = sid("soiree");
export const BIG_ID = sid("grosse");

export const track = (name, title, artists, duration = 240_000) => ({
  uri: `spotify:track:${sid(name)}`,
  uid: name,
  title,
  subtitle: artists.join(", "),
  duration,
  isPlayable: true,
  entityType: "track",
});

function page(entity) {
  const data = entity
    ? { props: { pageProps: { state: { data: { entity }, settings: { session: { accessToken: "jeton-anonyme" } } } } }, page: "/playlist/[id]" }
    : { props: { pageProps: { status: 404, title: "Page not found" } }, page: "/playlist/[id]" };
  return `<!DOCTYPE html><html><head><title>Spotify</title></head><body><script id="__NEXT_DATA__" type="application/json">${JSON.stringify(data)}</script></body></html>`;
}

export async function startFakeSpotify() {
  const requests = [];
  // id -> { name, subtitle, tracks: [...] } ; modifiable par les tests
  const playlists = new Map();
  const server = http.createServer((req, res) => {
    const url = new URL(req.url, "http://spotify");
    requests.push({ path: url.pathname, ua: req.headers["user-agent"] });
    const embed = /^\/embed\/playlist\/([A-Za-z0-9]{22})$/.exec(url.pathname);
    const pub = /^\/playlist\/([A-Za-z0-9]{22})$/.exec(url.pathname);
    const pl = playlists.get((embed || pub)?.[1]);
    res.writeHead(pl ? 200 : 404, { "Content-Type": "text/html" });
    if (embed) {
      return res.end(page(pl && {
        type: "playlist",
        name: pl.name,
        uri: `spotify:playlist:${embed[1]}`,
        id: embed[1],
        title: pl.name,
        subtitle: pl.subtitle,
        coverArt: { sources: [{ url: "https://image-cdn-ak.spotifycdn.com/image/cover", width: 640, height: 640 }, { url: "https://i.scdn.co/image/petite", width: 60 }] },
        trackList: pl.tracks.slice(0, 100),
      }));
    }
    if (pub && pl) return res.end(`<html><head><meta name="music:song_count" content="${pl.tracks.length}"/></head></html>`);
    res.end(page(null));
  });
  await new Promise((r) => server.listen(0, "127.0.0.1", r));
  return {
    url: `http://127.0.0.1:${server.address().port}`,
    playlists,
    requests,
    close: () => {
      server.closeAllConnections();
      server.close();
    },
  };
}
