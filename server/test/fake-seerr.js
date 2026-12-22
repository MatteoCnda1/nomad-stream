// Faux Seerr pour les tests (sur le modèle de fake-plex.js) : recherche, fiches de séries et
// demandes, avec la clé d'API exigée, plus de fausses affiches TMDB (/t/p/<taille>/<fichier>).
// Les demandes reçues sont gardées (`requests`) et changent l'état des titres, comme chez Seerr.
import http from "node:http";

export const API_KEY = "cle-seerr-de-test";
export const POSTER = Buffer.from("FAUSSE-AFFICHE");

const movie = (id, title, date, poster, mediaInfo) => ({
  id,
  mediaType: "movie",
  title,
  originalTitle: title,
  releaseDate: date,
  overview: `Résumé de ${title}.`,
  posterPath: poster,
  ...(mediaInfo && { mediaInfo }),
});
const tv = (id, name, date, poster, mediaInfo) => ({
  id,
  mediaType: "tv",
  name,
  originalName: name,
  firstAirDate: date,
  overview: `Résumé de ${name}.`,
  posterPath: poster,
  ...(mediaInfo && { mediaInfo }),
});

// Séries : saisons TMDB (0 = épisodes spéciaux) et état connu de Seerr
const SHOWS = {
  // Absente de Plex et jamais demandée
  90228: { name: "Dune : Prophecy", date: "2024-11-17", poster: "/prophecy.jpg", seasons: [0, 1, 2], mediaInfo: null },
  // Saison 1 disponible, saison 2 demandée (en attente d'approbation), saison 3 à demander
  37854: {
    name: "One Piece",
    date: "1999-10-20",
    poster: "/onepiece.jpg",
    seasons: [0, 1, 2, 3],
    mediaInfo: {
      status: 4,
      ratingKey: "500",
      seasons: [{ seasonNumber: 1, status: 5 }, { seasonNumber: 2, status: 1 }, { seasonNumber: 3, status: 1 }],
      requests: [{ id: 9, status: 1, seasons: [{ seasonNumber: 2, status: 1 }] }],
    },
  },
};

function initialMovies() {
  return {
    438631: movie(438631, "Dune", "2021-09-15", "/dune2021.jpg", { status: 5, ratingKey: "916" }),
    1170608: movie(1170608, "Dune : Troisième partie", "2026-12-15", "/dune3.jpg", { status: 3, ratingKey: null }),
    841: movie(841, "Dune", "1984-12-14", null, null),
  };
}

export async function startFakeSeerr() {
  const requests = []; // corps des demandes reçues
  const queries = []; // chaînes de requête brutes de /search
  let movies = initialMovies();
  const shows = structuredClone(SHOWS);
  let down = false;

  const showResult = (id) => {
    const s = shows[id];
    return tv(Number(id), s.name, s.date, s.poster, s.mediaInfo);
  };

  const server = http.createServer(async (req, res) => {
    if (down) return req.socket.destroy();
    const url = new URL(req.url, "http://seerr");
    const send = (status, data) => {
      res.writeHead(status, { "Content-Type": "application/json" });
      res.end(JSON.stringify(data));
    };
    if (url.pathname.startsWith("/t/p/")) {
      if (!/^\/t\/p\/w\d+\/\w+\.jpg$/.test(url.pathname)) return send(404, {});
      res.writeHead(200, { "Content-Type": "image/jpeg" });
      return res.end(POSTER);
    }
    if (req.headers["x-api-key"] !== API_KEY) return send(403, { message: "You do not have permission to access this endpoint" });

    if (url.pathname === "/api/v1/search") {
      queries.push(req.url.split("?")[1]);
      const q = (url.searchParams.get("query") || "").toLowerCase();
      if (q.includes("dune")) {
        return send(200, {
          page: 1,
          totalPages: 1,
          totalResults: 6,
          results: [
            movies[1170608],
            movies[438631],
            showResult(90228),
            { id: 1, mediaType: "person", name: "Denis Villeneuve" },
            movies[841],
          ],
        });
      }
      if (q.includes("one piece")) return send(200, { page: 1, totalPages: 1, totalResults: 1, results: [showResult(37854)] });
      return send(200, { page: 1, totalPages: 0, totalResults: 0, results: [] });
    }

    const tvMatch = url.pathname.match(/^\/api\/v1\/tv\/(\d+)$/);
    if (tvMatch) {
      const s = shows[tvMatch[1]];
      if (!s) return send(404, { message: "Unable to retrieve series." });
      return send(200, {
        ...showResult(tvMatch[1]),
        seasons: s.seasons.map((n) => ({ seasonNumber: n, name: n ? `Saison ${n}` : "Épisodes spéciaux", episodeCount: 10 + n, airDate: `${2000 + n}-01-01` })),
      });
    }

    if (url.pathname === "/api/v1/request" && req.method === "POST") {
      let raw = "";
      for await (const chunk of req) raw += chunk;
      const body = JSON.parse(raw);
      requests.push(body);
      if (body.mediaType === "movie") {
        const m = movies[body.mediaId];
        if (m?.mediaInfo && m.mediaInfo.status >= 2) return send(409, { message: "Request for this media already exists." });
        if (m) m.mediaInfo = { status: 3, ratingKey: null };
        return send(201, { id: 100 + requests.length, status: 2 });
      }
      const s = shows[body.mediaId];
      if (!s) return send(404, { message: "Unable to retrieve series." });
      s.mediaInfo ??= { status: 3, seasons: [], requests: [] };
      s.mediaInfo.requests.push({ id: 100 + requests.length, status: 2, seasons: body.seasons.map((n) => ({ seasonNumber: n, status: 2 })) });
      return send(201, { id: 100 + requests.length, status: 2 });
    }
    send(404, { message: "Not found" });
  });
  await new Promise((r) => server.listen(0, "127.0.0.1", r));
  return {
    url: `http://127.0.0.1:${server.address().port}`,
    requests,
    queries,
    // Seerr arrêté : connexions coupées
    setDown: (value) => (down = value),
    reset: () => {
      requests.length = 0;
      movies = initialMovies();
    },
    close: () => {
      server.closeAllConnections();
      server.close();
    },
  };
}
