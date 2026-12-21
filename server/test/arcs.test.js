// Arcs de One Piece à la place de ses saisons (Plex le range en ordre absolu)
import { describe, test, before, after } from "node:test";
import assert from "node:assert/strict";
import { ARC_TABLES, arcOf, arcTableFor, assignArcs, tvdbId } from "../arcs.js";
import { launch } from "./helpers.js";
import { startFakePlex } from "./fake-plex.js";

const onePiece = ARC_TABLES[81797];
const title = (n) => arcOf(onePiece, n)?.title ?? null;
const ep = (season, index) => ({ id: `${season}-${index}`, type: "episode", seasonNumber: season, episodeNumber: index });

describe("arcs (unitaire)", () => {
  test("identifiant TheTVDB : nouvel agent ou ancien agent", () => {
    assert.equal(tvdbId({ Guid: [{ id: "imdb://tt0388629" }, { id: "tvdb://81797" }] }), "81797");
    assert.equal(tvdbId({ guid: "com.plexapp.agents.thetvdb://81797?lang=fr" }), "81797");
    assert.equal(tvdbId({ guid: "plex://show/5d9c086c46115600200aa2fe" }), null);
    assert.equal(tvdbId(null), null);
  });

  test("seul le One Piece animé a des arcs (pas le live action)", () => {
    assert.equal(arcTableFor({ Guid: [{ id: "tvdb://81797" }] }), onePiece);
    assert.equal(arcTableFor({ Guid: [{ id: "tvdb://392276" }] }), null);
    assert.equal(arcTableFor({}), null);
  });

  test("un épisode appartient au dernier arc commencé", () => {
    assert.equal(title(1), "Romance Dawn");
    assert.equal(title(3), "Romance Dawn");
    assert.equal(title(4), "Orange Town");
    assert.equal(title(130), "Alabasta");
    assert.equal(title(131), "Après Alabasta");
    assert.equal(title(518), "Retour à Sabaody");
    assert.equal(title(1155), "Egghead");
    assert.equal(title(1156), "Elbaph");
    assert.equal(title(2000), "Elbaph", "arc en cours");
    assert.equal(title(0), null);
    assert.equal(title(undefined), null);
  });

  test("table en ordre croissant, numérotée de 1 à n", () => {
    onePiece.arcs.forEach((arc, i) => {
      assert.equal(arc.number, i + 1);
      if (i > 0) assert.ok(arc.from > onePiece.arcs[i - 1].from, arc.title);
    });
    assert.equal(onePiece.arcs.length, 50);
  });

  test("arc ajouté aux épisodes de la saison 1, arcs présents avec leurs bornes", () => {
    const { episodes, arcs } = assignArcs(onePiece, [ep(1, 1), ep(1, 3), ep(1, 4), ep(1, 1156), ep(14, 1), ep(0, 2)]);
    assert.deepEqual(episodes.map((e) => e.arc ?? null), [
      { number: 1, title: "Romance Dawn" },
      { number: 1, title: "Romance Dawn" },
      { number: 2, title: "Orange Town" },
      { number: 50, title: "Elbaph" },
      null, // saison 14 parasite
      null, // épisode spécial
    ]);
    assert.deepEqual(arcs, [
      { number: 1, title: "Romance Dawn", from: 1, to: 3, episodeCount: 2 },
      { number: 2, title: "Orange Town", from: 4, to: 8, episodeCount: 1 },
      { number: 50, title: "Elbaph", from: 1156, episodeCount: 1 },
    ]);
  });
});

describe("fiche d'une série avec arcs", () => {
  let plex;
  let gw;
  before(async () => {
    plex = await startFakePlex();
    gw = await launch({ PLEX_URL: plex.url });
  });
  after(() => {
    gw?.stop();
    plex?.close();
  });
  const detail = async (id) => (await fetch(`${gw.base}/api/shows/${id}`)).json();

  test("One Piece : arcs et arc de chaque épisode", async () => {
    const body = await detail(500);
    assert.equal(body.show.anime, true);
    assert.deepEqual(body.arcs.map((a) => [a.number, a.title, a.episodeCount]), [
      [1, "Romance Dawn", 2],
      [2, "Orange Town", 1],
      [37, "Retour à Sabaody", 1],
      [49, "Egghead", 1],
      [50, "Elbaph", 1],
    ]);
    const s14 = body.episodes.find((e) => e.seasonNumber === 14);
    assert.equal(s14.arc, undefined);
    assert.equal(body.episodes.find((e) => e.episodeNumber === 518).arc.title, "Retour à Sabaody");
    assert.equal(body.seasons.length, 2, "saisons toujours renvoyées");
  });

  test("One Piece live action : saisons seulement", async () => {
    const body = await detail(515);
    assert.equal(body.arcs, undefined);
    assert.ok(body.episodes.every((e) => e.arc === undefined));
    assert.equal(body.show.anime, false);
  });
});
