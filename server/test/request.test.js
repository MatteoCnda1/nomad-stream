// Page « Demander » : recherche par Seerr, état de chaque titre, demandes et affiches relayées
import { describe, test, before, after } from "node:test";
import assert from "node:assert/strict";
import { formatResult, formatShow, mediaStatus } from "../seerr.js";
import { launch } from "./helpers.js";
import { startFakeSeerr, API_KEY, POSTER } from "./fake-seerr.js";
import { startFakeMusic, MUSIC_TOKEN, DAFT_ID, JUSTICE_ID } from "./fake-music.js";
import { startFakePlex } from "./fake-plex.js";
import { formatMusicResult, isCoverUrl } from "../music-requests.js";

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
    assert.deepEqual((await get("/api/request/status")).body, { enabled: true, music: false });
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
    assert.deepEqual(await (await fetch(`${gw.base}/api/request/status`)).json(), { enabled: false, music: false });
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

describe("musique : albums, singles et titres", () => {
  let plex;
  let music;
  let gw;
  before(async () => {
    plex = await startFakePlex();
    music = await startFakeMusic();
    gw = await launch({ PLEX_URL: plex.url, MUSIC_REQUEST_URL: music.url, MUSIC_REQUEST_TOKEN: MUSIC_TOKEN });
  });
  after(() => {
    gw?.stop();
    music?.close();
    plex?.close();
  });
  const get = async (p) => {
    const res = await fetch(`${gw.base}${p}`);
    return { status: res.status, body: await res.json() };
  };
  const post = async (body) => {
    const res = await fetch(`${gw.base}/api/request/music`, { method: "POST", headers: { "Content-Type": "application/json" }, body: JSON.stringify(body) });
    return { status: res.status, body: await res.json() };
  };

  test("état : musique active, films et séries non (Seerr absent)", async () => {
    assert.deepEqual((await get("/api/request/status")).body, { enabled: false, music: true });
  });

  test("recherche : ce que Plex a déjà est disponible, le reste avec l'état de sa demande", async () => {
    const { status, body } = await get("/api/request/music/search?q=daft%20punk");
    assert.equal(status, 200);
    assert.deepEqual(
      body.results.map((r) => [r.kind, r.title, r.status, r.plexAlbumId]),
      [
        ["artist", "Daft Punk", "none", null],
        ["artist", "Justice", "partial", null],
        ["album", "Random Access Memories", "available", "110"],
        ["album", "Homework", "processing", null],
        ["single", "One More Time", "failed", null],
        ["song", "Instant Crush (feat. Julian Casablancas)", "available", "110"],
        ["song", "Around the World", "none", null],
      ],
    );
    const r = Object.fromEntries(body.results.map((x) => [x.title, x]));
    assert.equal(r["Daft Punk"].plexArtistId, "100", "artiste déjà dans Nomad : à ouvrir");
    assert.deepEqual(r.Justice.progress, { done: 17, total: 20 }, "terminée en partie : 17 / 20");
    assert.match(r.Justice.error, /3 titre/);
    assert.deepEqual(r.Homework.progress, { done: 3, total: 16 });
    assert.match(r["One More Time"].error, /YouTube refuse/);
    assert.equal(r["Random Access Memories"].cover, `/api/request/cover?u=${encodeURIComponent("https://lh3.googleusercontent.com/cover1=w544-h544-l90-rj")}`);
    assert.equal(r["One More Time"].cover, null, "pochette hors YouTube écartée");
    assert.ok(!JSON.stringify(body).includes(MUSIC_TOKEN));
  });

  test("demander : transmis au service, demande en échec refaite, doublon sans nouvelle demande", async () => {
    const song = await post({ kind: "song", id: "aroundworld" });
    assert.equal(song.status, 201);
    assert.equal(song.body.status, "pending");
    assert.deepEqual(music.posted.at(-1), { kind: "song", id: "aroundworld" });
    const after = await get("/api/request/music/search?q=daft%20punk");
    assert.equal(after.body.results.find((r) => r.id === "aroundworld").status, "pending", "cache vidé après la demande");
    assert.equal((await post({ kind: "single", id: "MPREb_ONEMORETIME01" })).body.status, "pending");
    assert.equal((await post({ kind: "album", id: "MPREb_HOMEWORK00001" })).body.status, "processing");
    const artist = await post({ kind: "artist", id: DAFT_ID });
    assert.equal(artist.status, 201);
    assert.equal(artist.body.status, "pending");
    assert.deepEqual(music.posted.at(-1), { kind: "artist", id: DAFT_ID });
    assert.equal((await post({ kind: "artist", id: JUSTICE_ID })).body.status, "pending", "terminée en partie : refaite");
  });

  test("demandes invalides refusées avant le service", async () => {
    const count = music.posted.length;
    for (const body of [{}, { kind: "video", id: "aroundworld" }, { kind: "song", id: "MPREb_HOMEWORK00001" }, { kind: "album", id: "../../etc" }, { kind: "album", id: 5 },
      { kind: "artist", id: "MPREb_HOMEWORK00001" }, { kind: "artist", id: "UC../../../../etc/passwd00" }, { kind: "album", id: DAFT_ID }]) {
      assert.equal((await post(body)).status, 400, JSON.stringify(body));
    }
    assert.equal(music.posted.length, count);
  });

  test("pochettes : seulement celles de YouTube Music", async () => {
    for (const u of ["http://lh3.googleusercontent.com/x", "https://evil.example/x.jpg", "https://lh3.googleusercontent.com.evil.example/x", "file:///etc/passwd", ""]) {
      assert.equal((await fetch(`${gw.base}/api/request/cover?u=${encodeURIComponent(u)}`)).status, 400, u);
    }
    assert.equal(isCoverUrl("https://yt3.googleusercontent.com/abc=w544-h544"), true);
    assert.equal(isCoverUrl("https://user:pass@lh3.googleusercontent.com/abc"), false);
  });

  test("films et séries désactivés : 503, la musique marche", async () => {
    assert.equal((await fetch(`${gw.base}/api/request/search?q=dune`)).status, 503);
  });
});

describe("musique : mauvais jeton", () => {
  let music;
  let gw;
  before(async () => {
    music = await startFakeMusic();
    gw = await launch({ MUSIC_REQUEST_URL: music.url, MUSIC_REQUEST_TOKEN: "mauvais-jeton" });
  });
  after(() => {
    gw?.stop();
    music?.close();
  });

  test("refus du service renvoyé tel quel", async () => {
    assert.equal((await fetch(`${gw.base}/api/request/music/search?q=daft`)).status, 401);
  });
});

test("musique : correspondance avec la bibliothèque (featuring et radio edit oui, remix et live non)", () => {
  const index = {
    builtAt: 1,
    entries: [
      { type: "album", item: { id: "110", title: "Random Access Memories", parentTitle: "Daft Punk" } },
      { type: "track", albumKey: "110", item: { title: "Get Lucky (feat. Pharrell Williams)", grandparentTitle: "Daft Punk" } },
      { type: "track", albumKey: "112", item: { title: "One More Time", grandparentTitle: "Daft Punk" } },
    ],
  };
  const status = (kind, title, artist = "Daft Punk") => formatMusicResult({ kind, id: "x", title, artist }, index).plexAlbumId;
  assert.equal(status("album", "Random Access Memories (10th Anniversary Edition)"), "110");
  assert.equal(status("song", "Get Lucky (Radio Edit - feat. Pharrell Williams and Nile Rodgers)", "Daft Punk & Pharrell Williams"), "110");
  assert.equal(status("single", "One More Time"), "112", "single présent comme titre");
  assert.equal(status("song", "One More Time (Live)"), null);
  assert.equal(status("song", "Get Lucky (Remix)"), null);
  assert.equal(status("song", "One More Time (feat. Clive)"), "112");
  assert.equal(status("album", "Random Access Memories", "Rockabye Baby!"), null, "autre artiste");
  assert.equal(formatMusicResult({ kind: "album", id: "x", title: "Homework", artist: "Daft Punk" }, null).status, "none", "sans index");
  const withArtist = { builtAt: 2, entries: [...index.entries, { type: "artist", item: { id: "77", title: "Maitre Gims" } }] };
  assert.equal(formatMusicResult({ kind: "artist", id: "x", title: "GIMS", artist: "GIMS" }, withArtist).plexArtistId, "77", "alias GIMS → Maitre Gims");
  assert.equal(formatMusicResult({ kind: "artist", id: "x", title: "GIMS", artist: "GIMS" }, withArtist).status, "none", "artiste présent : toujours demandable");
});

test("demande de musique : album confié à Lidarr en cours, sources des titres faits", () => {
  const waiting = formatMusicResult({
    kind: "album", id: "x", title: "Homework", artist: "Daft Punk",
    request: { status: "waiting", tracksDone: 2, tracksTotal: 16, note: "Torrent demandé, en attente de Lidarr", sources: { "FLAC · Soulseek": 2 } },
  }, null);
  assert.equal(waiting.status, "processing");
  assert.deepEqual(waiting.progress, { done: 2, total: 16 });
  assert.deepEqual(waiting.sources, { "FLAC · Soulseek": 2 });
  const bad = formatMusicResult({
    kind: "album", id: "x", title: "Homework", artist: "Daft Punk",
    request: { status: "done", tracksDone: 1, tracksTotal: 1, sources: { ["x".repeat(60)]: 1, "MP3 · YouTube": "2", "FLAC · Torrent": 1 } },
  }, null);
  assert.deepEqual(bad.sources, { "FLAC · Torrent": 1 }, "étiquettes trop longues et nombres invalides écartés");
  assert.equal(formatMusicResult({ kind: "album", id: "x", title: "Homework", artist: "Daft Punk" }, null).sources, null);
});
