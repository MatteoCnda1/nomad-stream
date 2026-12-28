// Libellé des sources de téléchargement (« 8 en FLAC · Soulseek »). Lancé par « npm test ».
import { test } from "node:test";
import assert from "node:assert/strict";
import { sourcesLabel } from "./format.ts";

test("sources : un titre, la source seule ; plusieurs, par nombre décroissant", () => {
  assert.equal(sourcesLabel({ "FLAC · Soulseek": 1 }), "FLAC · Soulseek");
  assert.equal(sourcesLabel({ "MP3 · YouTube": 2, "FLAC · Soulseek": 8 }), "8 en FLAC · Soulseek, 2 en MP3 · YouTube");
  assert.equal(sourcesLabel(null), null);
  assert.equal(sourcesLabel({}), null);
});
