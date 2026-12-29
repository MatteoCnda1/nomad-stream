// Plex se fige quand trop de fichiers sont ouverts à la fois (28/12/2026) : la passerelle limite
// les ouvertures, sans perdre de demande ni limiter les transferts déjà commencés.
import { test } from "node:test";
import assert from "node:assert/strict";
import http from "node:http";
import { launch } from "./helpers.js";

test("50 titres demandés d'un coup : 6 ouvertures au plus chez Plex, tous servis", async () => {
  let opening = 0;
  let max = 0;
  const plex = http.createServer((req, res) => {
    if (!req.url.startsWith("/library/parts/")) return res.writeHead(404).end();
    // Sans download=1, Plex coupe un fichier dès qu'un autre est demandé
    if (!new URL(req.url, "http://x").searchParams.has("download")) return res.writeHead(503).end();
    max = Math.max(max, ++opening);
    setTimeout(() => {
      opening--;
      res.writeHead(200, { "content-type": "audio/mpeg", "content-length": 4 });
      res.end("test");
    }, 20);
  });
  await new Promise((resolve) => plex.listen(0, "127.0.0.1", resolve));
  const gw = await launch({ PLEX_URL: `http://127.0.0.1:${plex.address().port}` });
  try {
    const bodies = await Promise.all(Array.from({ length: 50 }, async (_, i) => {
      const r = await fetch(`${gw.base}/api/stream/audio?key=${encodeURIComponent(`/library/parts/${i + 1}/1/file.mp3`)}`);
      return `${r.status} ${await r.text()}`;
    }));
    assert.ok(bodies.every((b) => b === "200 test"));
    assert.ok(max > 1 && max <= 6, `ouvertures simultanées : ${max}`);
  } finally {
    gw.stop();
    plex.closeAllConnections();
    plex.close();
  }
});

test("Plex muet : l'accueil répond une erreur, pas un accueil vide", async () => {
  const gw = await launch();
  try {
    const r = await fetch(`${gw.base}/api/hubs`);
    assert.equal(r.status, 503);
    assert.match((await r.json()).error, /Plex ne répond pas/);
  } finally {
    gw.stop();
  }
});
