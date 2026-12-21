// Animés séparés des séries : règle de détection, listes filtrées et rangées de l'accueil
import { describe, test, before, after } from "node:test";
import assert from "node:assert/strict";
import { isAnime } from "../anime.js";
import { formatMediaItem, formatListItem } from "../plex.js";
import { launch } from "./helpers.js";
import { startFakePlex } from "./fake-plex.js";

const show = (genres, countries) => ({
  type: "show",
  ratingKey: "1",
  title: "Série",
  ...(genres && { Genre: genres.map((tag) => ({ tag })) }),
  ...(countries && { Country: countries.map((tag) => ({ tag })) }),
});

describe("animé ou série (unitaire)", () => {
  test("japonais et animation : animé", () => {
    assert.equal(isAnime(show(["Animation", "Action"], ["Japan"])), true);
    assert.equal(isAnime(show(["Aventure", "Animation"], ["United States of America", "Japan"])), true, "coproduction");
    assert.equal(isAnime(show(["animation"], ["Japon"])), true, "pays en français, casse");
  });

  test("genre Anime ou Animé : animé, quel que soit le pays", () => {
    assert.equal(isAnime(show(["Anime", "Science-Fiction"], ["United States of America"])), true, "Star Wars: Visions");
    assert.equal(isAnime(show(["Animé"])), true);
  });

  test("japonais sans aucun genre (fiche Plex incomplète) : animé", () => {
    assert.equal(isAnime(show([], ["Japan"])), true);
    assert.equal(isAnime(show(undefined, ["Japan"])), true);
  });

  test("genres complets de Plex (filtre de genre) : la liste tronquée ne trompe pas", () => {
    const sets = { animation: new Set(["7"]), anime: new Set(["8"]) };
    const raw = (id, genres, countries) => ({ ...show(genres, countries), ratingKey: id });
    assert.equal(isAnime(raw("7", ["Drame", "Guerre"], ["Japan"]), sets), true, "86 Eighty Six");
    assert.equal(isAnime(raw("9", ["Drame", "Thriller"], ["Japan"]), sets), false, "Alice in Borderland");
    assert.equal(isAnime(raw("8", ["Science-Fiction"], ["United States of America"]), sets), true, "genre Anime caché");
    assert.equal(isAnime(raw("7", ["Animation"], ["United States of America"]), sets), false, "dessin animé américain");
    assert.equal(isAnime(raw("9", [], ["Japan"]), sets), true, "fiche incomplète");
  });

  test("série japonaise en prises de vue réelles : série", () => {
    assert.equal(isAnime(show(["Drame", "Thriller"], ["Japan"])), false);
  });

  test("animation non japonaise, série sans pays : série", () => {
    assert.equal(isAnime(show(["Animation", "Comédie"], ["United States of America"])), false, "dessin animé américain");
    assert.equal(isAnime(show(["Animation"])), false);
    assert.equal(isAnime(show()), false);
    assert.equal(isAnime(null), false);
  });

  test("champ anime sur les séries mises en forme, absent ailleurs", () => {
    assert.equal(formatMediaItem(show(["Animation"], ["Japan"])).anime, true);
    assert.equal(formatListItem(show(["Drame"], ["Japan"])).anime, false);
    assert.equal("anime" in formatMediaItem({ type: "movie", ratingKey: "2", Genre: [{ tag: "Anime" }] }), false);
  });
});

describe("listes et accueil", () => {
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
  const get = async (p) => {
    const res = await fetch(`${gw.base}${p}`);
    return { status: res.status, body: await res.json() };
  };
  const titles = (items) => items.map((i) => i.title);

  test("sans kind : toute la bibliothèque, comme avant (télé, Apple)", async () => {
    const { body } = await get("/api/shows?limit=30");
    assert.equal(body.totalSize, 8);
    assert.equal(body.items.length, 8);
    assert.ok(body.items.every((s) => typeof s.anime === "boolean"));
  });

  test("kind=anime : les animés seulement, total filtré", async () => {
    const { status, body } = await get("/api/shows?kind=anime");
    assert.equal(status, 200);
    assert.deepEqual(titles(body.items), ["One Piece", "Frieren", "Star Wars: Visions", "Fiche incomplète", "86 Eighty Six"]);
    assert.equal(body.totalSize, 5, "86 Eighty Six : Animation absent de la liste, trouvé par le filtre de genre");
  });

  test("kind=series : le reste, pagination après le filtre, tri transmis à Plex", async () => {
    const { body } = await get("/api/shows?kind=series&offset=1&limit=2&sort=titleSort:desc");
    assert.equal(body.totalSize, 3);
    assert.equal(body.offset, 1);
    assert.deepEqual(titles(body.items), ["Alice in Borderland", "Breaking Bad"]);
    const all = await get("/api/shows?kind=series");
    assert.deepEqual(titles(all.body.items), ["Breaking Bad", "Alice in Borderland", "One Piece (2023)"]);
  });

  test("kind inconnu : refusé", async () => {
    assert.equal((await get("/api/shows?kind=films")).status, 400);
  });

  test("accueil : séries récentes et animés récents à part, recentShows inchangé", async () => {
    const { body } = await get("/api/hubs");
    assert.equal(body.recentShows.length, 8);
    assert.deepEqual(titles(body.recentSeries), ["Breaking Bad", "Alice in Borderland", "One Piece (2023)"]);
    assert.deepEqual(titles(body.recentAnime), ["One Piece", "Frieren", "Star Wars: Visions", "Fiche incomplète", "86 Eighty Six"]);
  });
});
