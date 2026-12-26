// Adresses des écrans (router.ts). Lancé par « npm test » (Node lit le TypeScript).
import { test } from "node:test";
import assert from "node:assert/strict";
import { parseRoute, routePath } from "./router.ts";

test("animés : liste, tri et fiche, comme les séries", () => {
  assert.deepEqual(parseRoute("/animes"), { tab: "anime", sort: undefined });
  assert.deepEqual(parseRoute("/animes", "?tri=addedAt:desc"), { tab: "anime", sort: "addedAt:desc" });
  assert.deepEqual(parseRoute("/animes/28017"), { tab: "anime", showId: "28017" });
  assert.equal(routePath({ tab: "anime" }), "/animes");
  assert.equal(routePath({ tab: "anime", sort: "addedAt:desc" }), "/animes?tri=addedAt%3Adesc");
  assert.equal(routePath({ tab: "anime", showId: "28017" }), "/animes/28017");
});

test("séries : inchangé, une fiche d'animé s'ouvre aussi par /series/:id", () => {
  assert.deepEqual(parseRoute("/series"), { tab: "shows", sort: undefined });
  assert.deepEqual(parseRoute("/series/28017"), { tab: "shows", showId: "28017" });
  assert.equal(routePath({ tab: "shows", showId: "28017" }), "/series/28017");
});

test("aller-retour adresse → écran → adresse", () => {
  for (const p of ["/", "/films", "/series", "/animes", "/animes/12", "/musique/genres", "/recherche?q=one+piece", "/demander", "/demander?q=dune", "/demander?q=jul&type=musique"]) {
    const [path, search = ""] = p.split("?");
    assert.equal(routePath(parseRoute(path, search ? `?${search}` : "")), p);
  }
});

test("demander : recherche dans l'adresse", () => {
  assert.deepEqual(parseRoute("/demander", "?q=dune"), { tab: "request", q: "dune" });
  assert.deepEqual(parseRoute("/demander"), { tab: "request", q: "" });
  assert.equal(routePath({ tab: "request", q: "one piece" }), "/demander?q=one+piece");
});

test("demander : onglet Musique dans l'adresse", () => {
  assert.deepEqual(parseRoute("/demander", "?q=jul&type=musique"), { tab: "request", q: "jul", requestKind: "music" });
  assert.equal(routePath({ tab: "request", q: "", requestKind: "music" }), "/demander?type=musique");
});
