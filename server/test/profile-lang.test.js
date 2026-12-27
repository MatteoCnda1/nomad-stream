import { test } from "node:test";
import assert from "node:assert/strict";
import { cleanProfileFields } from "../userdata.js";

test("langue préférée du profil : code à deux lettres ou null", () => {
  assert.deepEqual(cleanProfileFields({ lang: "fr" }, { partial: true }), { fields: { lang: "fr" } });
  assert.deepEqual(cleanProfileFields({ lang: null }, { partial: true }), { fields: { lang: null } });
  assert.ok(cleanProfileFields({ lang: "FR" }, { partial: true }).error);
  assert.ok(cleanProfileFields({ lang: "fre" }, { partial: true }).error);
  assert.ok(cleanProfileFields({ lang: 3 }, { partial: true }).error);
});
