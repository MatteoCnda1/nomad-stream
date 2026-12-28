// Faux Plex Media Server pour les tests : quelques réponses JSON et images, avec pannes
// et lenteurs programmables, et la liste des chemins réellement demandés à "Plex".
import http from "node:http";

const movie = (id, title) => ({
  ratingKey: String(id),
  key: `/library/metadata/${id}`,
  type: "movie",
  title,
  summary: `Résumé de ${title}, que seule la fiche affiche.`,
  year: 2020,
  duration: 6_000_000,
  thumb: `/library/metadata/${id}/thumb/1700000000`,
  Media: [{ container: "mp4", videoCodec: "h264", audioCodec: "aac", Part: [{ id: 10 + id, key: `/library/parts/${10 + id}/file.mp4`, file: `/media/Films/${id}.mp4` }] }],
});

// Série 300 et ses trois épisodes (progression des profils, #39)
export const EPISODES = [301, 302, 303].map((id, i) => ({
  ratingKey: String(id),
  key: `/library/metadata/${id}`,
  type: "episode",
  title: `Épisode ${i + 1}`,
  grandparentTitle: "Série",
  grandparentRatingKey: "300",
  parentIndex: 1,
  index: i + 1,
  duration: 1_200_000,
  Media: [{ container: "mp4", Part: [{ id: id + 10, key: `/library/parts/${id + 10}/file.mp4`, file: `/media/Films/${id}.mp4` }] }],
  // Épisode 2 : générique de fin détecté par Plex (marqueurs, Plex Pass)
  ...(id === 302 ? { Marker: [{ type: "intro", startTimeOffset: 0, endTimeOffset: 60_000 }, { type: "credits", startTimeOffset: 1_150_000, endTimeOffset: 1_200_000, final: true }] } : {}),
}));

// Série 400 vue en partie par le compte Plex (#98) : un épisode spécial vu (saison 0, rangée
// en premier par Plex), S01E01 et S01E02 vus, S01E03 entamé avant eux, S01E04 jamais lancé
export const SHOW_400 = { ratingKey: "400", key: "/library/metadata/400/children", type: "show", title: "Autre série", childCount: 2 };
export const SEASONS_400 = [0, 1].map((n) => ({ ratingKey: String(490 + n), type: "season", title: n ? "Saison 1" : "Specials", index: n, leafCount: n ? 4 : 1 }));
export const EPISODES_400 = [
  { id: 401, season: 0, index: 1, viewCount: 1, lastViewedAt: 1_700_000_010 },
  { id: 411, season: 1, index: 1, viewCount: 1, lastViewedAt: 1_700_000_100 },
  { id: 412, season: 1, index: 2, viewCount: 2, lastViewedAt: 1_700_000_200 },
  { id: 413, season: 1, index: 3, viewOffset: 300_000, lastViewedAt: 1_700_000_050 },
  { id: 414, season: 1, index: 4 },
].map(({ id, season, index, ...seen }) => ({
  ratingKey: String(id),
  key: `/library/metadata/${id}`,
  type: "episode",
  title: `Épisode ${index}`,
  grandparentTitle: "Autre série",
  grandparentRatingKey: "400",
  parentIndex: season,
  index,
  duration: 1_200_000,
  ...seen,
  Media: [{ container: "mp4", Part: [{ id: id + 10, key: `/library/parts/${id + 10}/file.mp4`, file: `/media/Series/${id}.mp4` }] }],
}));

// Bibliothèque de séries (section 2) : séries et animés mêlés, comme chez Plex
// `fullGenres` : genres complets, quand la liste /all n'en montre que les premiers (comme Plex)
const show = (id, title, { genres = [], countries = [], guid, fullGenres } = {}) => ({
  ratingKey: String(id),
  key: `/library/metadata/${id}/children`,
  type: "show",
  title,
  thumb: `/library/metadata/${id}/thumb/1700000000`,
  Genre: genres.map((tag) => ({ tag })),
  Country: countries.map((tag) => ({ tag })),
  ...(guid && { Guid: [{ id: guid }] }),
  _fullGenres: fullGenres || genres,
});
const GENRE_KEYS = { 110: "Animation", 601: "Anime", 20: "Drame" };
const USA = ["United States of America"];
export const SHOWS = [
  show(500, "One Piece", { genres: ["Animation", "Action"], countries: ["Japan"], guid: "tvdb://81797" }),
  show(510, "Breaking Bad", { genres: ["Drame"], countries: USA }),
  show(511, "Frieren", { genres: ["Animation", "Aventure"], countries: ["Japan"] }),
  show(512, "Star Wars: Visions", { genres: ["Anime", "Science-Fiction"], countries: USA }),
  show(513, "Alice in Borderland", { genres: ["Drame", "Thriller"], countries: ["Japan"] }),
  show(514, "Fiche incomplète", { countries: ["Japan"] }),
  show(515, "One Piece (2023)", { genres: ["Action"], countries: USA, guid: "tvdb://392276" }),
  // Genres tronqués dans la liste : « Animation » n'apparaît qu'avec le filtre de genre
  show(516, "86 Eighty Six", { genres: ["Drame", "Guerre"], countries: ["Japan"], fullGenres: ["Drame", "Guerre", "Animation"] }),
];
// Épisodes d'une série : [saison, numéro] ; One Piece en ordre absolu (saison 1), plus une
// « saison 14 » parasite d'un épisode, comme chez nous
const showEpisodes = (showId, list) =>
  list.map(([season, index], i) => ({
    ratingKey: String(showId * 10 + i),
    key: `/library/metadata/${showId * 10 + i}`,
    type: "episode",
    title: `Épisode ${index}`,
    grandparentRatingKey: String(showId),
    parentIndex: season,
    index,
    duration: 1_400_000,
  }));
export const SHOW_EPISODES = {
  500: showEpisodes(500, [[1, 1], [1, 3], [1, 4], [1, 518], [1, 1155], [1, 1156], [14, 1]]),
  515: showEpisodes(515, [[1, 1], [1, 2]]),
};
const seasonsOf = (showId) =>
  [...new Set(SHOW_EPISODES[showId].map((e) => e.parentIndex))].map((n) => ({
    ratingKey: `${showId}${n}`,
    type: "season",
    title: `Saison ${n}`,
    index: n,
    leafCount: SHOW_EPISODES[showId].filter((e) => e.parentIndex === n).length,
  }));

// Bibliothèque musicale : artistes (type 8), albums (9) et titres (10)
const artist = (id, title, genres = [], similar = []) => ({
  ratingKey: String(id),
  key: `/library/metadata/${id}/children`,
  type: "artist",
  title,
  Genre: genres.map((tag) => ({ tag })),
  Similar: similar.map((tag) => ({ tag })),
});
const ARTIST_IDS = { "Daft Punk": 100, "Beyoncé": 101, "AC/DC": 102, Justice: 103, "Kavinsky": 104 };
// Bibliothèque rangée par genre, comme celle de la maison : /media/Music/<genre>/<artiste>/<album>/
export const MUSIC_ROOT = "/media/Music";
const FOLDERS = { "Daft Punk": "Electro", Justice: "Electro", Kavinsky: "Electro", "AC/DC": "Rock", "Beyoncé": "R&B" };
const ALBUM_IDS = { "Random Access Memories": 110, "Highway to Hell": 111 };
const album = (id, title, artistName) => ({ ratingKey: String(id), type: "album", title, parentTitle: artistName });
const track = (id, title, artistName, albumName, viewCount = 0) => {
  const albumId = ALBUM_IDS[albumName] ?? 200 + id;
  return {
    ratingKey: String(id),
    type: "track",
    title,
    grandparentTitle: artistName,
    grandparentRatingKey: String(ARTIST_IDS[artistName]),
    parentTitle: albumName,
    parentRatingKey: String(albumId),
    parentThumb: `/library/metadata/${albumId}/thumb/1700000000`,
    viewCount,
    duration: 240_000,
    Media: [{
      Part: [{
        id: 1000 + id,
        key: `/library/parts/${1000 + id}/file.mp3`,
        file: `${MUSIC_ROOT}/${FOLDERS[artistName]}/${artistName}/${albumName}/${title}.mp3`,
      }],
    }],
  };
};
export const MUSIC = {
  8: [
    artist(100, "Daft Punk", ["Electronic"], ["Justice", "Inconnu au bataillon"]),
    artist(101, "Beyoncé", ["R&B"]),
    artist(102, "AC/DC", ["Rock"]),
    artist(103, "Justice", ["Electronic"]),
    artist(104, "Kavinsky", ["Electronic"]),
  ],
  9: [album(110, "Random Access Memories", "Daft Punk"), album(111, "Highway to Hell", "AC/DC")],
  10: [
    track(120, "Get Lucky (feat. Pharrell Williams)", "Daft Punk", "Random Access Memories", 5),
    track(121, "Instant Crush", "Daft Punk", "Random Access Memories"),
    track(122, "Highway to Hell", "AC/DC", "Highway to Hell"),
    track(123, "Crazy In Love (feat. JAY-Z)", "Beyoncé", "Dangerously In Love"),
    track(124, "D.A.N.C.E.", "Justice", "†"),
    track(125, "Genesis", "Justice", "†"),
    track(126, "Nightcall", "Kavinsky", "OutRun"),
    track(127, "Get Lucky (Radio Edit)", "Daft Punk", "Get Lucky - Single"),
  ],
};

const IMAGE = Buffer.from("FAUSSE-IMAGE");
// JPEG minimal en niveaux de gris (JFIF + en-tête de trame à 1 composante), comme les pochettes
// qui font planter le transcodeur photo de Plex : image brute de /library/metadata/50/…
export const GRAY_JPEG = Buffer.from("ffd8ffe000104a46494600010101012c012c0000ffc0000b080010001001011100ffd9", "hex");

function respond(url, res) {
  const json = (data) => {
    res.writeHead(200, { "Content-Type": "application/json" });
    res.end(JSON.stringify({ MediaContainer: data }));
  };
  const p = url.pathname;
  if (p === "/") return json({ friendlyName: "Faux Plex", version: "1.0.0" });
  if (p === "/library/sections") {
    return json({
      Directory: [
        { key: "1", type: "movie", title: "Films", Location: [{ path: "/media/Films" }] },
        { key: "5", type: "artist", title: "Musique", Location: [{ path: MUSIC_ROOT }] },
      ],
    });
  }
  if (p === "/library/sections/1/all") return json({ totalSize: 2, Metadata: [movie(1, "Alpha"), movie(2, "Bravo")] });
  if (p === "/library/sections/2/genre") {
    return json({ Directory: Object.entries(GENRE_KEYS).map(([key, title]) => ({ key, title })) });
  }
  if (p === "/library/sections/2/all") {
    // Filtre de genre (genres complets) ; tri par titre décroissant : liste inversée ; pagination comme Plex
    const genre = GENRE_KEYS[url.searchParams.get("genre")];
    const shows = genre ? SHOWS.filter((s) => s._fullGenres.includes(genre)) : SHOWS;
    const sorted = url.searchParams.get("sort") === "titleSort:desc" ? [...shows].reverse() : shows;
    const start = Number(url.searchParams.get("X-Plex-Container-Start") || 0);
    const size = Number(url.searchParams.get("X-Plex-Container-Size") || sorted.length);
    return json({ totalSize: shows.length, Metadata: sorted.slice(start, start + size) });
  }
  const showMatch = p.match(/^\/library\/metadata\/(\d+)(\/children|\/allLeaves)?$/);
  if (showMatch && SHOW_EPISODES[showMatch[1]]) {
    const [, id, sub] = showMatch;
    if (!sub) return json({ Metadata: [SHOWS.find((s) => s.ratingKey === id)] });
    return json({ Metadata: sub === "/children" ? seasonsOf(id) : SHOW_EPISODES[id] });
  }
  if (p === "/library/sections/5/all") {
    const items = MUSIC[url.searchParams.get("type")] || MUSIC[8];
    return json({ totalSize: items.length, Metadata: items });
  }
  // Recherche de Plex : un film trouvé par l'un de ses acteurs
  if (p === "/hubs/search") {
    const byActor = /brad/i.test(url.searchParams.get("query") || "")
      ? [{ ...movie(3, "Charlie"), reason: "actor", reasonTitle: "Brad Pitt" }]
      : [];
    return json({ Hub: [{ type: "movie", Metadata: byActor }] });
  }
  if (p === "/transcode/sessions") {
    return json({
      TranscodeSession: [
        { key: "/transcode/sessions/nomad-autre", speed: 9.9, throttled: true },
        { key: "/transcode/sessions/nomad-test123", speed: 2.4, throttled: false, videoDecision: "transcode" },
      ],
    });
  }
  // « En cours » du compte Plex : le film 1, entamé
  if (p === "/library/onDeck") return json({ Metadata: [{ ...movie(1, "Alpha"), viewOffset: 600_000 }] });
  if (p === "/library/metadata/300/allLeaves") return json({ Metadata: EPISODES });
  if (p === "/library/metadata/400") return json({ Metadata: [SHOW_400] });
  if (p === "/library/metadata/400/children") return json({ Metadata: SEASONS_400 });
  if (p === "/library/metadata/400/allLeaves") return json({ Metadata: EPISODES_400 });
  const episode = [...EPISODES, ...EPISODES_400].find((e) => p === `/library/metadata/${e.ratingKey}`);
  if (episode) return json({ Metadata: [episode] });
  if (/^\/library\/metadata\/\d+$/.test(p)) {
    const id = p.split("/")[3];
    const music = Object.values(MUSIC).flat().find((m) => m.ratingKey === id);
    const item = music || movie(Number(id), "Alpha");
    if (!music && url.searchParams.get("checkFiles") === "1") {
      // checkFiles=1 : le film 60 n'a plus de fichier sur le disque
      item.Media[0].Part[0].exists = id !== "60";
      // Film 61 réencodé : l'ancienne version (fichier disparu) reste en tête, la nouvelle en second
      if (id === "61") {
        item.Media = [
          { container: "mkv", videoCodec: "h264", audioCodec: "truehd", Part: [{ id: 610, key: "/library/parts/610/file.mkv", exists: false }] },
          { container: "mkv", videoCodec: "hevc", audioCodec: "aac", Part: [{ id: 611, key: "/library/parts/611/file.mkv", exists: true }] },
        ];
      }
    }
    return json({ Metadata: [item] });
  }
  if (p === "/photo/:/transcode") {
    res.writeHead(200, { "Content-Type": `image/${url.searchParams.get("format") || "jpeg"}` });
    return res.end(IMAGE);
  }
  if (/^\/library\/metadata\/\d+\/thumb\/\d+$/.test(p)) {
    res.writeHead(200, { "Content-Type": "image/jpeg" });
    return res.end(p.startsWith("/library/metadata/50/") ? GRAY_JPEG : IMAGE);
  }
  res.writeHead(404);
  res.end();
}

export async function startFakePlex() {
  const requests = [];
  const transcoded = []; // images demandées au transcodeur photo
  const transcodes = { active: 0, peak: 0 }; // transcodages photo simultanés
  const behaviors = new Map();
  const added = [];
  let down = false;
  const server = http.createServer((req, res) => {
    const url = new URL(req.url, "http://plex");
    requests.push(url.pathname);
    const inner = url.pathname === "/photo/:/transcode" ? url.searchParams.get("url")?.split("?")[0] : null;
    if (inner) transcoded.push(inner);
    if (down) return req.socket.destroy(); // planté : connexions coupées jusqu'à restart()
    const b = behaviors.get(`transcode ${inner}`) ?? behaviors.get(url.pathname);
    if (b?.crash) {
      down = true;
      return req.socket.destroy();
    }
    if (b?.drop > 0) {
      b.drop--;
      return req.socket.destroy();
    }
    if (b?.hang) return; // ne répond jamais
    if (b?.fail > 0) {
      b.fail--;
      res.writeHead(500);
      return res.end();
    }
    if (inner) {
      transcodes.peak = Math.max(transcodes.peak, ++transcodes.active);
      res.on("close", () => transcodes.active--);
    }
    if (b?.delayMs) return setTimeout(() => respond(url, res), b.delayMs);
    respond(url, res);
  });
  await new Promise((r) => server.listen(0, "127.0.0.1", r));
  return {
    url: `http://127.0.0.1:${server.address().port}`,
    image: IMAGE,
    requests,
    transcoded,
    transcodes,
    // { fail: n } : n réponses 500 avant de répondre normalement ; { hang: true } : jamais de réponse ;
    // { drop: n } : n connexions coupées sans réponse ; { delayMs } : réponse retardée
    behave: (pathname, behavior) => behaviors.set(pathname, behavior),
    // Comportement du transcodeur photo pour une image donnée ; { crash: true } : Plex plante
    // (toutes les connexions coupées) chaque fois qu'on lui demande cette image
    onTranscode: (imagePath, behavior) => behaviors.set(`transcode ${imagePath}`, behavior),
    restart: () => (down = false),
    // Titre arrivé dans la bibliothèque (téléchargé puis analysé par Plex)
    addTrack: (id, title, artistName, albumName) => {
      MUSIC[10].push(track(id, title, artistName, albumName));
      added.push(String(id));
    },
    close: () => {
      MUSIC[10] = MUSIC[10].filter((t) => !added.includes(t.ratingKey));
      server.closeAllConnections();
      server.close();
    },
  };
}
