// Import de playlists Spotify : lecture de la page d'intégration, rapprochement avec la
// bibliothèque, ordre des titres, téléchargement des manquants et mises à jour
import { describe, test, before, after } from "node:test";
import assert from "node:assert/strict";
import { isSpotifyCoverUrl, parseEmbed, parsePlaylistId, parseSongCount } from "../spotify.js";
import { insertArrived, layoutUpdate, mergeIncoming } from "../spotify-playlist.js";
import { matchLibraryTrack } from "../music-requests.js";
import { buildIndex } from "../search.js";
import { cleanPlaylist } from "../userdata.js";
import { launch } from "./helpers.js";
import { startFakePlex } from "./fake-plex.js";
import { startFakeMusic, MUSIC_TOKEN } from "./fake-music.js";
import { startFakeSpotify, sid, track, PLAYLIST_ID, BIG_ID } from "./fake-spotify.js";

const ID = "37i9dQZF1DX1X23oiQRTsA";

describe("lien de playlist (unitaire)", () => {
  test("formes acceptées", () => {
    for (const s of [
      `https://open.spotify.com/playlist/${ID}`,
      `https://open.spotify.com/playlist/${ID}?si=abc123def&pt=x`,
      `open.spotify.com/intl-fr/playlist/${ID}`,
      `https://open.spotify.com/embed/playlist/${ID}`,
      `  spotify:playlist:${ID} `,
      `spotify:user:quelquun:playlist:${ID}`,
      ID,
    ]) assert.equal(parsePlaylistId(s), ID, s);
  });

  test("formes refusées", () => {
    for (const s of [
      "",
      `https://open.spotify.com/album/${ID}`,
      `https://evil.example/playlist/${ID}`,
      `https://open.spotify.com.evil.example/playlist/${ID}`,
      `spotify:track:${ID}`,
      "https://open.spotify.com/playlist/trop-court",
      `https://open.spotify.com/playlist/${ID}/../x`,
    ]) assert.equal(parsePlaylistId(s), null, s);
  });

  test("pochettes relayées : Spotify en HTTPS seulement", () => {
    assert.ok(isSpotifyCoverUrl("https://i.scdn.co/image/ab67706f00000002"));
    assert.ok(isSpotifyCoverUrl("https://image-cdn-ak.spotifycdn.com/image/x"));
    assert.ok(!isSpotifyCoverUrl("http://i.scdn.co/image/x"));
    assert.ok(!isSpotifyCoverUrl("https://i.scdn.co.evil.example/x"));
    assert.ok(!isSpotifyCoverUrl("https://user:pw@i.scdn.co/x"));
  });
});

describe("page d'intégration (unitaire)", () => {
  const html = (entity) =>
    `<script id="__NEXT_DATA__" type="application/json">${JSON.stringify({ props: { pageProps: { state: { data: { entity } } } } })}</script>`;

  test("nom, pochette la plus grande, titres et artistes ; fichiers locaux et doublons écartés", () => {
    const p = parseEmbed(html({
      type: "playlist",
      name: "Top",
      subtitle: "Spotify",
      coverArt: { sources: [{ url: "https://i.scdn.co/image/small", width: 60 }, { url: "https://i.scdn.co/image/big", width: 640 }] },
      trackList: [
        track("a", "Titre A", ["X", "Y"], 1000),
        { uri: "spotify:local:Artiste:Album:Titre:200", title: "Local" },
        track("a", "Titre A bis", ["X"]),
        track("b", "Titre B", ["Z"]),
      ],
    }));
    assert.equal(p.name, "Top");
    assert.equal(p.cover, "https://i.scdn.co/image/big");
    assert.equal(p.listed, 4);
    assert.deepEqual(p.tracks, [
      { sid: sid("a"), title: "Titre A", artists: ["X", "Y"], durationMs: 1000 },
      { sid: sid("b"), title: "Titre B", artists: ["Z"], durationMs: 240000 },
    ]);
  });

  test("page « introuvable » (playlist privée) et page illisible", () => {
    const missing = `<script id="__NEXT_DATA__" type="application/json">${JSON.stringify({ props: { pageProps: { status: 404 } } })}</script>`;
    assert.equal(parseEmbed(missing), null);
    assert.throws(() => parseEmbed("<html></html>"), /illisible/);
  });

  test("nombre de titres de la page publique", () => {
    assert.equal(parseSongCount('<meta name="music:song_count" content="150"/>'), 150);
    assert.equal(parseSongCount("<html></html>"), null);
  });
});

// Petite bibliothèque Plex mise en index
const plexTrack = (id, title, artist, { duration = 240_000, original, album = "Album" } = {}) => ({
  ratingKey: String(id),
  type: "track",
  title,
  grandparentTitle: artist,
  originalTitle: original,
  parentTitle: album,
  parentRatingKey: "9",
  duration,
  Media: [{ Part: [{ id: 5000 + id, key: `/library/parts/${5000 + id}/f.mp3` }] }],
});
const index = buildIndex([
  plexTrack(1, "Get Lucky (feat. Pharrell Williams)", "Daft Punk", { duration: 369_000 }),
  plexTrack(2, "Get Lucky (Radio Edit)", "Daft Punk", { duration: 248_000 }),
  plexTrack(3, "Bella", "Maitre Gims"),
  plexTrack(4, "Sapés comme jamais (Remix)", "Maitre Gims"),
  plexTrack(5, "Djadja", "Aya Nakamura", { duration: 170_000 }),
  plexTrack(6, "Tout oublier", "Angèle", { original: "Angèle & Roméo Elvis" }),
  plexTrack(7, "Bella", "Autre artiste", { duration: 241_000 }),
]);

describe("rapprochement avec la bibliothèque (unitaire)", () => {
  const m = (title, artists, durationMs = null) => matchLibraryTrack(index, { title, artists, durationMs })?.id ?? null;

  test("sans « feat. » ni « radio edit », la durée départage deux versions", () => {
    assert.equal(m("Get Lucky - Radio Edit", ["Daft Punk", "Pharrell Williams"], 248_500), "2");
    assert.equal(m("Get Lucky (feat. Pharrell Williams & Nile Rodgers)", ["Daft Punk"], 369_000), "1");
    assert.equal(m("Get Lucky - Remastered 2023", ["Daft Punk"], 368_000), "1");
  });

  test("nom d'artiste de Plex (alias), artiste invité, remix distinct", () => {
    assert.equal(m("Bella", ["GIMS"], 240_000), "3");
    assert.equal(m("Sapés comme jamais", ["GIMS"]), null, "le remix ne remplace pas l'original");
    assert.equal(m("Sapés comme jamais - Remix", ["GIMS"]), "4");
    assert.equal(m("Tout oublier", ["Roméo Elvis"]), "6", "artiste du titre (pas seulement de l'album)");
  });

  test("artiste écrit autrement : titre unique de même durée seulement", () => {
    assert.equal(m("Djadja", ["Aya"], 171_000), "5");
    assert.equal(m("Djadja", ["Aya"], 200_000), null);
    assert.equal(m("Bella", ["Inconnu"], 240_000), null, "deux « Bella » : pas de devinette");
    assert.equal(m("Get Lucky", ["Daft Punk"], 700_000), null, "écart de plus de 90 s : autre enregistrement");
  });
});

describe("ordre des titres (unitaire)", () => {
  const t = (id, spotifyId) => ({ id, ...(spotifyId && { spotifyId }) });
  const ids = (tracks) => tracks.map((x) => x.id);

  test("arrivée : à sa place Spotify, sans déplacer l'ordre choisi à la main", () => {
    // Ordre Spotify a b c d ; dans Nomad : c, m (manuel), a ; b et d arrivent
    const out = insertArrived([t("C", "c"), t("M"), t("A", "a")], ["a", "b", "c", "d"], new Map([["b", t("B")], ["d", t("D")]]));
    // b suit a, d suit c (le titre Spotify qui le précède)
    assert.deepEqual(ids(out), ["C", "D", "M", "A", "B"]);
    assert.equal(out[4].spotifyId, "b");
    assert.deepEqual(ids(insertArrived([t("C", "c")], ["a", "c"], new Map([["a", t("A")]]))), ["A", "C"], "avant le suivant");
    assert.deepEqual(ids(insertArrived([t("M")], ["a"], new Map([["a", t("A")]]))), ["M", "A"], "sinon à la fin");
  });

  test("mise à jour : ordre Spotify, titres retirés de Spotify enlevés, ajouts manuels gardés à leur place", () => {
    const tracks = [t("M0"), t("A", "a"), t("M1"), t("B", "b"), t("M2"), t("M3"), t("C", "c"), t("B2", "b")];
    // Spotify : b retiré, ordre c a, d nouveau (dans la bibliothèque), e absent de la bibliothèque
    const out = layoutUpdate(tracks, ["c", "a", "d", "e"], new Map([["d", t("D")]]));
    // M0 en tête ; M1 derrière A ; M2 M3 (derrière B, retiré) passent derrière A ; doublon de b retiré
    assert.deepEqual(ids(out), ["M0", "C", "A", "M1", "M2", "M3", "D"]);
    assert.equal(out.find((x) => x.id === "D").spotifyId, "d");
  });

  test("mise à jour : un titre Spotify retiré à la main revient", () => {
    assert.deepEqual(ids(layoutUpdate([t("M")], ["a"], new Map([["a", t("A")]]))), ["M", "A"]);
  });

  const stored = {
    id: "pl_x",
    tracks: [t("A", "a"), t("M"), t("B", "b"), t("C", "c")],
    spotify: { id: ID, rev: 3, tracks: [{ sid: "a", status: "ok", rev: 1 }, { sid: "b", status: "ok", rev: 1 }, { sid: "c", status: "ok", rev: 3 }] },
  };

  test("appareil ancien : origine des titres retrouvée, lien Spotify gardé", () => {
    const out = mergeIncoming(stored, { id: "pl_x", title: "Renommée", tracks: [t("B"), t("A"), t("M"), t("C")] });
    assert.deepEqual(out.tracks.map((x) => x.spotifyId ?? null), ["b", "a", null, "c"]);
    assert.equal(out.spotify, stored.spotify);
    assert.equal(out.title, "Renommée");
  });

  test("copie en retard : les titres arrivés depuis sont remis, ceux retirés exprès restent retirés", () => {
    // L'appareil connaissait la révision 2 (avant l'arrivée de c) et a retiré b : c revient
    // derrière a (b, qui le précède dans Spotify, n'est plus là)
    const out = mergeIncoming(stored, { id: "pl_x", tracks: [t("A", "a"), t("M")], spotify: { id: ID, rev: 2 } });
    assert.deepEqual(ids(out.tracks), ["A", "C", "M"]);
    const upToDate = mergeIncoming(stored, { id: "pl_x", tracks: [t("A", "a"), t("M")], spotify: { id: ID, rev: 3 } });
    assert.deepEqual(ids(upToDate.tracks), ["A", "M"], "c retiré après l'avoir vu");
  });

  test("ce qui est gardé d'une playlist : lien et origine des titres, bornés", () => {
    const pl = cleanPlaylist({
      id: "pl_1",
      tracks: [{ id: "5", type: "track", title: "T", spotifyId: sid("a") }, { id: "6", type: "track", title: "U", spotifyId: "../x" }],
      spotify: { id: ID, rev: 2, tracks: [{ sid: sid("a"), title: "T", status: "pending" }, { sid: sid("a"), status: "ok" }, { sid: "x", status: "ok" }, { sid: sid("b"), status: "bizarre" }] },
    });
    assert.equal(pl.tracks[0].spotifyId, sid("a"));
    assert.equal(pl.tracks[1].spotifyId, undefined);
    assert.deepEqual(pl.spotify.tracks.map((x) => [x.sid, x.status]), [[sid("a"), "pending"], [sid("b"), "missing"]]);
    assert.equal(cleanPlaylist({ id: "pl_2", spotify: { id: "court" } }).spotify, undefined);
  });
});

// --- Passerelle entière, avec de faux Spotify, Plex et service de musique ---

const SOIREE = [
  track("getlucky", "Get Lucky - Radio Edit", ["Daft Punk", "Pharrell Williams", "Nile Rodgers"], 248_000),
  track("nightcall", "Nightcall", ["Kavinsky"], 258_000),
  track("onemoretime", "One More Time", ["Daft Punk"], 320_000),
  track("crazy", "Crazy In Love (feat. Jay-Z)", ["Beyoncé", "JAY-Z"]),
  track("aroundworld", "Around the World", ["Daft Punk"], 429_000),
  track("danceremix", "D.A.N.C.E. - Remix", ["Justice"]),
];

describe("import d'une playlist Spotify", () => {
  let plex;
  let music;
  let spotify;
  let gw;
  let pid;
  before(async () => {
    plex = await startFakePlex();
    music = await startFakeMusic();
    spotify = await startFakeSpotify();
    spotify.playlists.set(PLAYLIST_ID, { name: "Soirée", subtitle: "Mattéo", tracks: SOIREE });
    spotify.playlists.set(BIG_ID, {
      name: "Grosse",
      subtitle: "Spotify",
      tracks: Array.from({ length: 150 }, (_, i) => track(`n${i}x`, `Titre ${i}`, ["Personne"])),
    });
    gw = await launch({
      PLEX_URL: plex.url,
      MUSIC_REQUEST_URL: music.url,
      MUSIC_REQUEST_TOKEN: MUSIC_TOKEN,
      SPOTIFY_URL: spotify.url,
      SPOTIFY_CACHE_S: "0",
    });
    pid = (await call("POST", "/api/profiles", { name: "Test" })).body.id;
  });
  after(() => {
    gw?.stop();
    plex?.close();
    music?.close();
    spotify?.close();
  });
  async function call(method, path, body) {
    const res = await fetch(`${gw.base}${path}`, {
      method,
      headers: body ? { "Content-Type": "application/json" } : undefined,
      body: body && JSON.stringify(body),
    });
    return { status: res.status, body: res.status === 204 ? null : await res.json() };
  }
  const link = `https://open.spotify.com/playlist/${PLAYLIST_ID}?si=0123abcd`;
  const playlist = async (id) => (await call("GET", `/api/profiles/${pid}/data`)).body.playlists.find((p) => p.id === id);
  const titles = (pl) => pl.tracks.map((t) => t.title);
  let plid;

  test("aperçu : nom, pochette relayée, titres déjà dans Nomad", async () => {
    const { status, body } = await call("GET", `/api/profiles/${pid}/spotify/preview?url=${encodeURIComponent(link)}`);
    assert.equal(status, 200);
    assert.equal(body.name, "Soirée");
    assert.equal(body.owner, "Mattéo");
    assert.equal(body.cover, `/api/spotify/cover?u=${encodeURIComponent("https://image-cdn-ak.spotifycdn.com/image/cover")}`);
    assert.deepEqual([body.readable, body.total, body.truncated, body.inLibrary, body.missing], [6, 6, false, 3, 3]);
    assert.equal(body.canDownload, true);
    assert.equal(body.existing, null);
    assert.ok(spotify.requests.every((r) => r.path.startsWith("/embed/")), "page publique lue seulement pour une liste pleine");
  });

  test("lien invalide, playlist privée", async () => {
    const bad = await call("GET", `/api/profiles/${pid}/spotify/preview?url=${encodeURIComponent("https://example.com")}`);
    assert.equal(bad.status, 400);
    const priv = await call("GET", `/api/profiles/${pid}/spotify/preview?url=${encodeURIComponent(`spotify:playlist:${sid("privee")}`)}`);
    assert.equal(priv.status, 404);
    assert.match(priv.body.error, /privée/);
  });

  test("plus de 100 titres : limite annoncée", async () => {
    const { body } = await call("GET", `/api/profiles/${pid}/spotify/preview?url=${BIG_ID}`);
    assert.deepEqual([body.readable, body.total, body.truncated], [100, 150, true]);
  });

  test("import : titres présents dans l'ordre Spotify, manquants demandés en un lot", async () => {
    const { status, body } = await call("POST", `/api/profiles/${pid}/spotify/import`, { url: link });
    assert.equal(status, 201);
    assert.equal(body.created, true);
    plid = body.playlist.id;
    const pl = await playlist(plid);
    assert.equal(pl.title, "Soirée");
    assert.match(pl.coverArt, /^\/api\/spotify\/cover\?u=/);
    assert.deepEqual(titles(pl).slice(1), ["Nightcall", "Crazy In Love (feat. JAY-Z)"]);
    assert.match(titles(pl)[0], /^Get Lucky/);
    assert.ok(pl.tracks.every((t) => t.spotifyId && t.partId));
    assert.deepEqual(body.progress, { total: 6, inLibrary: 3, pending: 3, notFound: 0, missing: 0, sources: null });
    const lot = music.posted.at(-1);
    assert.equal(lot.kind, "tracks");
    assert.equal(lot.id, `sp_${PLAYLIST_ID}`);
    assert.deepEqual(lot.tracks.map((t) => t.title), ["One More Time", "Around the World", "D.A.N.C.E. - Remix"]);
    assert.deepEqual(lot.tracks[1], { ref: sid("aroundworld"), title: "Around the World", artists: ["Daft Punk"], durationMs: 429_000 });
  });

  test("ajout manuel, puis un titre téléchargé arrive à sa place ; un introuvable est signalé", async () => {
    // Highway to Hell ajouté à la main entre Nightcall et Crazy In Love
    const pl = await playlist(plid);
    const manual = { id: "122", key: "/library/metadata/122", type: "track", title: "Highway to Hell", grandparentTitle: "AC/DC", duration: 240000 };
    const put = await call("PUT", `/api/profiles/${pid}/playlists/${plid}`, { ...pl, tracks: [pl.tracks[0], pl.tracks[1], manual, pl.tracks[2]] });
    assert.equal(put.status, 200);

    music.setItem(`sp_${PLAYLIST_ID}`, sid("onemoretime"), { status: "notfound" });
    music.setItem(`sp_${PLAYLIST_ID}`, sid("aroundworld"), {
      status: "done",
      source: "FLAC · Soulseek",
      got: { title: "Around the World", artist: "Daft Punk", album: "Homework" },
    });
    plex.addTrack(130, "Around the World", "Daft Punk", "Homework");
    // L'index est reconstruit en arrière-plan au premier passage : le suivant voit le titre
    let status;
    for (let i = 0; i < 50; i++) {
      status = (await call("GET", `/api/profiles/${pid}/playlists/${plid}/spotify`)).body;
      if (status.progress.inLibrary === 4) break;
      await new Promise((r) => setTimeout(r, 100));
    }
    assert.deepEqual(status.progress, { total: 6, inLibrary: 4, pending: 1, notFound: 1, missing: 0, sources: { "FLAC · Soulseek": 1 } });
    const after = await playlist(plid);
    assert.deepEqual(titles(after).slice(1), ["Nightcall", "Highway to Hell", "Crazy In Love (feat. JAY-Z)", "Around the World"]);
    assert.equal(after.tracks[2].spotifyId, undefined, "l'ajout manuel n'a pas d'origine Spotify");
    assert.equal(after.spotify.tracks.find((t) => t.sid === sid("onemoretime")).status, "notfound");
  });

  test("copie en retard d'un appareil : le titre arrivé n'est pas effacé", async () => {
    const pl = await playlist(plid);
    const stale = { ...pl, title: "Ma soirée", tracks: pl.tracks.filter((t) => t.id !== "130"), spotify: { ...pl.spotify, rev: 1 } };
    await call("PUT", `/api/profiles/${pid}/playlists/${plid}`, stale);
    const after = await playlist(plid);
    assert.equal(after.title, "Ma soirée");
    assert.ok(after.tracks.some((t) => t.id === "130"));
  });

  test("appareil ancien (sans origine des titres) : réordonne sans rien perdre", async () => {
    const pl = await playlist(plid);
    const plain = pl.tracks.map(({ spotifyId, ...t }) => t);
    const { spotify: _, ...bare } = pl;
    // Crazy In Love passe en tête
    await call("PUT", `/api/profiles/${pid}/playlists/${plid}`, { ...bare, tracks: [plain[3], plain[0], plain[1], plain[2], plain[4]] });
    const after = await playlist(plid);
    assert.equal(after.spotify.id, PLAYLIST_ID);
    assert.deepEqual(titles(after).slice(0, 1), ["Crazy In Love (feat. JAY-Z)"]);
    assert.deepEqual(after.tracks.map((t) => !!t.spotifyId), [true, true, true, false, true]);
  });

  test("mise à jour depuis Spotify : même playlist, ordre Spotify, retirés enlevés, ajout manuel gardé", async () => {
    // Spotify : One More Time et le remix retirés, ordre changé, Genesis (dans Plex) ajouté
    spotify.playlists.set(PLAYLIST_ID, {
      name: "Soirée (nouveau nom)",
      subtitle: "Mattéo",
      tracks: [SOIREE[1], SOIREE[3], SOIREE[0], SOIREE[4], track("genesis", "Genesis", ["Justice"])],
    });
    const { status, body } = await call("POST", `/api/profiles/${pid}/spotify/import`, { url: `spotify:playlist:${PLAYLIST_ID}` });
    assert.equal(status, 200);
    assert.equal(body.created, false);
    assert.equal(body.playlist.id, plid);
    const after = await playlist(plid);
    assert.equal(after.title, "Ma soirée", "nom choisi dans Nomad gardé");
    // Highway to Hell suivait Nightcall : il le suit toujours
    assert.deepEqual(titles(after).filter((t) => !t.startsWith("Get Lucky")), [
      "Nightcall", "Highway to Hell", "Crazy In Love (feat. JAY-Z)", "Around the World", "Genesis",
    ]);
    assert.match(titles(after)[3], /^Get Lucky/);
    assert.deepEqual(body.progress, { total: 5, inLibrary: 5, pending: 0, notFound: 0, missing: 0, sources: { "FLAC · Soulseek": 1 } });
    assert.equal((await call("GET", `/api/profiles/${pid}/data`)).body.playlists.filter((p) => p.spotify).length, 1);
    const preview = await call("GET", `/api/profiles/${pid}/spotify/preview?url=${PLAYLIST_ID}`);
    assert.deepEqual(preview.body.existing, { id: plid, title: "Ma soirée" });
  });

  test("avancement d'une playlist ordinaire : 404", async () => {
    await call("PUT", `/api/profiles/${pid}/playlists/pl_simple`, { title: "Simple", tracks: [] });
    assert.equal((await call("GET", `/api/profiles/${pid}/playlists/pl_simple/spotify`)).status, 404);
  });
});

describe("import sans service de musique", () => {
  let plex;
  let spotify;
  let gw;
  before(async () => {
    plex = await startFakePlex();
    spotify = await startFakeSpotify();
    spotify.playlists.set(PLAYLIST_ID, { name: "Soirée", subtitle: "", tracks: SOIREE });
    gw = await launch({ PLEX_URL: plex.url, SPOTIFY_URL: spotify.url });
  });
  after(() => {
    gw?.stop();
    plex?.close();
    spotify?.close();
  });

  test("les titres présents sont importés, les autres signalés absents", async () => {
    const post = (p, body) => fetch(`${gw.base}${p}`, { method: "POST", headers: { "Content-Type": "application/json" }, body: JSON.stringify(body) }).then((r) => r.json());
    const { id } = await post("/api/profiles", { name: "Test" });
    const body = await post(`/api/profiles/${id}/spotify/import`, { url: PLAYLIST_ID });
    assert.deepEqual(body.progress, { total: 6, inLibrary: 3, pending: 0, notFound: 0, missing: 3, sources: null });
  });
});
