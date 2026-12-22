// Page « Demander » : recherche par Seerr, état de chaque titre, demandes et affiches relayées
import { describe, test, before, after } from "node:test";
import assert from "node:assert/strict";
import { formatResult, formatShow, mediaStatus } from "../seerr.js";
import { launch } from "./helpers.js";
import { startFakeSeerr, API_KEY, POSTER } from "./fake-seerr.js";

describe("états de Seerr (unitaire)", () => {
  test("statuts de média", () => {
    assert.deepEqual([1, 2, 3, 4, 5, 6, 7, undefined].map(mediaStatus), [
      "none", "pending", "processing", "partial", "available", "blocked", "none", "none",
    ]);
  });

  test("résultat : film ou série, personnes écartées, affiche relayée", () => {
    assert.equal(formatResult({ mediaType: "person", id: 1, name: "X" }), null);
    const m = formatResult({ mediaType: "movie", id: 5, title: "Film", releaseDate: "2021-09-15", posterPath: "/abcd.jpg", mediaInfo: { status: 5, ratingKey: "916" } });
    assert.deepEqual(
      { type: m.type, year: m.year, poster: m.poster, status: m.status, plexId: m.plexId },
      { type: "movie", year: 2021, poster: "/api/request/poster/w342/abcd.jpg", status: "available", plexId: "916" },
    );
    const s = formatResult({ mediaType: "tv", id: 6, name: "Série", firstAirDate: "", posterPath: "/../etc.jpg", mediaInfo: { status: 3, ratingKey: "7" } });
    assert.deepEqual({ type: s.type, title: s.title, year: s.year, poster: s.poster, plexId: s.plexId }, { type: "show", title: "Série", year: null, poster: null, plexId: null });
  });

  test("saisons : état de Seerr et demandes en cours, refusées oubliées, spéciaux écartés", () => {
    const show = formatShow({
      id: 1,
      name: "Série",
      seasons: [0, 1, 2, 3, 4].map((n) => ({ seasonNumber: n, episodeCount: 8 })),
      mediaInfo: {
        status: 4,
        seasons: [{ seasonNumber: 1, status: 5 }, { seasonNumber: 2, status: 1 }],
        requests: [
          { status: 2, seasons: [{ seasonNumber: 2 }] },
          { status: 1, seasons: [{ seasonNumber: 3 }] },
          { status: 3, seasons: [{ seasonNumber: 4 }] }, // refusée
          { status: 2, seasons: [{ seasonNumber: 1 }] }, // déjà disponible : le reste
        ],
      },
    });
    assert.deepEqual(show.seasons.map((s) => [s.number, s.status]), [[1, "available"], [2, "processing"], [3, "pending"], [4, "none"]]);
  });
});

describe("routes /api/request", () => {
  let seerr;
  let gw;
  before(async () => {
    seerr = await startFakeSeerr();
    gw = await launch({ SEERR_URL: `${seerr.url}/`, SEERR_API_KEY: API_KEY, TMDB_IMAGE_URL: seerr.url });
  });
  after(() => {
    gw?.stop();
    seerr?.close();
  });
  const get = async (p) => {
    const res = await fetch(`${gw.base}${p}`);
    return { status: res.status, body: await res.json() };
  };
  const post = async (body) => {
    const res = await fetch(`${gw.base}/api/request`, { method: "POST", headers: { "Content-Type": "application/json" }, body: JSON.stringify(body) });
    return { status: res.status, body: await res.json() };
  };

  test("activé, et la clé ne part jamais vers le navigateur", async () => {
    assert.deepEqual((await get("/api/request/status")).body, { enabled: true });
    const res = await fetch(`${gw.base}/api/request/search?q=dune`);
    const text = await res.text();
    assert.ok(!text.includes(API_KEY));
    assert.ok(![...res.headers.values()].some((v) => v.includes(API_KEY)));
  });

  test("recherche : films et séries avec leur état, fiche Plex quand le titre est là", async () => {
    const { status, body } = await get("/api/request/search?q=dune");
    assert.equal(status, 200);
    assert.deepEqual(
      body.results.map((r) => [r.type, r.title, r.year, r.status, r.plexId]),
      [
        ["movie", "Dune : Troisième partie", 2026, "processing", null],
        ["movie", "Dune", 2021, "available", "916"],
        ["show", "Dune : Prophecy", 2024, "none", null],
        ["movie", "Dune", 1984, "none", null],
      ],
    );
    assert.equal(body.results[1].poster, "/api/request/poster/w342/dune2021.jpg");
    assert.equal(body.results[3].poster, null);
  });

  test("recherche vide : rien demandé à Seerr ; caractères réservés encodés", async () => {
    const before = seerr.queries.length;
    assert.deepEqual((await get("/api/request/search?q=%20%20")).body.results, []);
    assert.equal(seerr.queries.length, before);
    await get(`/api/request/search?q=${encodeURIComponent("l'ami (1999)!")}`);
    assert.match(seerr.queries.at(-1), /^query=l%27ami%20%281999%29%21&page=1&language=fr$/);
  });

  test("fiche d'une série : saisons et état de chacune", async () => {
    const { body } = await get("/api/request/show/37854");
    assert.equal(body.title, "One Piece");
    assert.equal(body.status, "partial");
    assert.equal(body.plexId, "500");
    assert.deepEqual(body.seasons.map((s) => [s.number, s.name, s.episodes, s.status]), [
      [1, "Saison 1", 11, "available"],
      [2, "Saison 2", 12, "pending"],
      [3, "Saison 3", 13, "none"],
    ]);
    assert.equal((await get("/api/request/show/abc")).status, 400);
    assert.equal((await get("/api/request/show/424242")).status, 404);
  });

  test("demander un film : transmis à Seerr, état mis à jour dans la recherche suivante", async () => {
    const { status, body } = await post({ type: "movie", tmdbId: 841 });
    assert.equal(status, 201);
    assert.equal(body.status, "processing");
    assert.deepEqual(seerr.requests.at(-1), { mediaType: "movie", mediaId: 841 });
    const after = await get("/api/request/search?q=dune");
    assert.equal(after.body.results.find((r) => r.tmdbId === 841).status, "processing", "cache vidé après la demande");
  });

  test("film déjà demandé : 409 de Seerr renvoyé", async () => {
    const { status, body } = await post({ type: "movie", tmdbId: 1170608 });
    assert.equal(status, 409);
    assert.match(body.error, /already exists/);
  });

  test("demander une série : seules les saisons encore à demander partent", async () => {
    const { status, body } = await post({ type: "show", tmdbId: 37854, seasons: [1, 2, 3, 3, 99] });
    assert.equal(status, 201);
    assert.deepEqual(body.seasons, [3]);
    assert.deepEqual(seerr.requests.at(-1), { mediaType: "tv", mediaId: 37854, seasons: [3] });
    const show = await get("/api/request/show/37854");
    assert.equal(show.body.seasons.find((s) => s.number === 3).status, "processing", "fiche relue après la demande");
    const again = await post({ type: "show", tmdbId: 37854, seasons: [1, 2] });
    assert.equal(again.status, 409, "rien à demander : Seerr n'est pas appelé");
    assert.equal(seerr.requests.length, 3);
  });

  test("demandes invalides refusées avant Seerr", async () => {
    const count = seerr.requests.length;
    for (const body of [
      {},
      { type: "music", tmdbId: 1 },
      { type: "movie", tmdbId: "1; DROP" },
      { type: "movie", tmdbId: -4 },
      { type: "show", tmdbId: 90228 },
      { type: "show", tmdbId: 90228, seasons: [] },
      { type: "show", tmdbId: 90228, seasons: [0] },
      { type: "show", tmdbId: 90228, seasons: ["1"] },
    ]) {
      assert.equal((await post(body)).status, 400, JSON.stringify(body));
    }
    assert.equal(seerr.requests.length, count);
  });

  test("affiches relayées, et seulement des affiches", async () => {
    const res = await fetch(`${gw.base}/api/request/poster/w342/dune2021.jpg`);
    assert.equal(res.status, 200);
    assert.equal(res.headers.get("content-type"), "image/jpeg");
    assert.match(res.headers.get("cache-control"), /max-age=604800/);
    assert.deepEqual(Buffer.from(await res.arrayBuffer()), POSTER);
    for (const p of ["w9999/dune2021.jpg", "w342/..%2Fapi.jpg", "w342/dune2021.html", "original/dune2021.jpg"]) {
      assert.equal((await fetch(`${gw.base}/api/request/poster/${p}`)).status, 400, p);
    }
  });

  test("Seerr injoignable : 502 avec un message", async () => {
    seerr.setDown(true);
    try {
      const { status, body } = await get("/api/request/search?q=matrix");
      assert.equal(status, 502);
      assert.match(body.error, /Seerr injoignable/);
    } finally {
      seerr.setDown(false);
    }
  });
});

describe("sans Seerr configuré", () => {
  let gw;
  before(async () => {
    gw = await launch();
  });
  after(() => gw?.stop());

  test("désactivé : page masquée, routes en 503", async () => {
    assert.deepEqual(await (await fetch(`${gw.base}/api/request/status`)).json(), { enabled: false });
    const res = await fetch(`${gw.base}/api/request/search?q=dune`);
    assert.equal(res.status, 503);
    assert.equal((await res.json()).enabled, false);
  });
});

describe("mauvaise clé d'API", () => {
  let seerr;
  let gw;
  before(async () => {
    seerr = await startFakeSeerr();
    gw = await launch({ SEERR_URL: seerr.url, SEERR_API_KEY: "mauvaise" });
  });
  after(() => {
    gw?.stop();
    seerr?.close();
  });

  test("refus de Seerr renvoyé tel quel", async () => {
    const res = await fetch(`${gw.base}/api/request/search?q=dune`);
    assert.equal(res.status, 403);
  });
});
