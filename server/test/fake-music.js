// Faux service de demandes de musique (services/music-request, LXC 103) pour les tests :
// recherche, demandes et jeton exigé, comme le vrai.
import http from "node:http";

export const MUSIC_TOKEN = "jeton-musique-de-test-0123456789";
const cover = (n) => `https://lh3.googleusercontent.com/cover${n}=w544-h544-l90-rj`;

export const DAFT_ID = "UCdaftpunk0000000000000a";
export const JUSTICE_ID = "UCjustice00000000000000a";
const RESULTS = [
  // Artiste déjà dans le faux Plex (100) ; ses titres manquants se demandent quand même
  { kind: "artist", id: DAFT_ID, title: "Daft Punk", artist: "Daft Punk", year: null, album: null, cover: cover(9) },
  // Demande terminée en partie (17 / 20)
  { kind: "artist", id: JUSTICE_ID, title: "Justice", artist: "Justice", year: null, album: null, cover: cover(8) },
  // Déjà dans le faux Plex (album 110 de Daft Punk) : disponible
  { kind: "album", id: "MPREb_RAM0000000001", title: "Random Access Memories", artist: "Daft Punk", year: 2013, album: null, cover: cover(1) },
  { kind: "album", id: "MPREb_HOMEWORK00001", title: "Homework", artist: "Daft Punk", year: 1997, album: null, cover: cover(2) },
  { kind: "single", id: "MPREb_ONEMORETIME01", title: "One More Time", artist: "Daft Punk", year: 2000, album: null, cover: "http://evil.example/x.jpg" },
  // Titre présent dans l'album 110 du faux Plex
  { kind: "song", id: "instantcrus", title: "Instant Crush (feat. Julian Casablancas)", artist: "Daft Punk & Julian Casablancas", year: null, album: "Random Access Memories", cover: cover(3) },
  { kind: "song", id: "aroundworld", title: "Around the World", artist: "Daft Punk", year: null, album: "Homework", cover: cover(4) },
];

export async function startFakeMusic() {
  const posted = [];
  const jobs = new Map([
    ["artist:UCjustice00000000000000a", { kind: "artist", id: "UCjustice00000000000000a", title: "Justice", artist: "Justice", status: "done", tracksDone: 17, tracksTotal: 20, error: "3 titre(s) introuvable(s) pour l'instant, réessayez plus tard", note: null }],
    ["album:MPREb_HOMEWORK00001", { kind: "album", id: "MPREb_HOMEWORK00001", title: "Homework", artist: "Daft Punk", status: "downloading", tracksDone: 3, tracksTotal: 16, error: null }],
    ["album:MPREb_ONEMORETIME01", { kind: "single", id: "MPREb_ONEMORETIME01", title: "One More Time", artist: "Daft Punk", status: "failed", tracksDone: 0, tracksTotal: 1, error: "YouTube refuse les téléchargements pour l'instant, réessayez plus tard" }],
  ]);
  const keyOf = (kind, id) => `${kind === "song" || kind === "artist" ? kind : "album"}:${id}`;
  const server = http.createServer(async (req, res) => {
    const send = (status, data) => {
      res.writeHead(status, { "Content-Type": "application/json" });
      res.end(JSON.stringify(data));
    };
    if (req.headers["x-nomad-token"] !== MUSIC_TOKEN) return send(401, { error: "Jeton invalide" });
    const url = new URL(req.url, "http://music");
    if (url.pathname === "/search") {
      const q = (url.searchParams.get("q") || "").toLowerCase();
      const results = q.includes("daft") ? RESULTS : [];
      return send(200, { results: results.map((r) => ({ ...r, request: jobs.get(keyOf(r.kind, r.id)) || null })) });
    }
    const one = /^\/requests\/([a-z]+)\/([A-Za-z0-9_-]+)$/.exec(url.pathname);
    if (one) {
      const job = jobs.get(`${one[1]}:${one[2]}`);
      return job ? send(200, job) : send(404, { error: "Demande inconnue" });
    }
    if (url.pathname === "/requests" && req.method === "POST") {
      let raw = "";
      for await (const chunk of req) raw += chunk;
      const body = JSON.parse(raw);
      posted.push(body);
      // Lot de titres (import d'une playlist) : chaque titre attend, les tests changent son état
      if (body.kind === "tracks") {
        const job = {
          kind: "tracks", id: body.id, title: body.title, artist: null, status: "queued", tracksDone: 0,
          tracksTotal: body.tracks.length, error: null, items: body.tracks.map((t) => ({ ref: t.ref, status: "queued" })),
        };
        jobs.set(`tracks:${body.id}`, job);
        return send(201, job);
      }
      const key = keyOf(body.kind, body.id);
      const existing = jobs.get(key);
      const partial = existing?.status === "done" && existing.tracksDone < existing.tracksTotal;
      if (existing && existing.status !== "failed" && !partial) return send(200, existing);
      const job = { kind: body.kind, id: body.id, title: null, artist: null, status: "queued", tracksDone: 0, tracksTotal: null, error: null };
      jobs.set(key, job);
      return send(201, job);
    }
    send(404, { error: "Introuvable" });
  });
  await new Promise((r) => server.listen(0, "127.0.0.1", r));
  return {
    url: `http://127.0.0.1:${server.address().port}`,
    posted,
    // État d'un titre d'un lot : { status: "done", got: { title, artist, album } }, « notfound »…
    setItem: (lot, ref, fields) => {
      const job = jobs.get(`tracks:${lot}`);
      Object.assign(job.items.find((i) => i.ref === ref), fields);
      job.tracksDone = job.items.filter((i) => i.status === "done" || i.status === "present").length;
    },
    lot: (id) => jobs.get(`tracks:${id}`),
    forget: (key) => jobs.delete(key),
    close: () => {
      server.closeAllConnections();
      server.close();
    },
  };
}
