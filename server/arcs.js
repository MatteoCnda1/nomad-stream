// Arcs narratifs : certaines séries se regardent par arc plutôt que par saison. One Piece est
// rangé dans Plex en ordre absolu (une seule saison, épisode 518 = S01E518) : ses « saisons »
// ne veulent rien dire, ses arcs si. Une table par série, repérée par son identifiant TheTVDB
// (le One Piece en prises de vue réelles, tvdb 392276, n'en a pas).

// Début de chaque arc (numéro d'épisode absolu) et son titre, dans l'ordre
const ONE_PIECE = [
  [1, "Romance Dawn"],
  [4, "Orange Town"],
  [9, "Village de Sirop"],
  [19, "Baratie"],
  [31, "Arlong Park"],
  [45, "Les aventures de Baggy"],
  [48, "Loguetown"],
  [54, "L'île du navire de guerre"],
  [62, "Reverse Mountain"],
  [64, "Whiskey Peak"],
  [68, "Koby et Hermep"],
  [70, "Little Garden"],
  [78, "Drum"],
  [92, "Alabasta"],
  [131, "Après Alabasta"],
  [136, "L'île aux chèvres"],
  [139, "L'île de Ruluka"],
  [144, "Jaya"],
  [153, "Skypiea"],
  [196, "G-8"],
  [207, "Long Ring Long Land"],
  [220, "Ocean's Dream"],
  [225, "Le retour de Foxy"],
  [229, "Water Seven"],
  [264, "Enies Lobby"],
  [313, "Après Enies Lobby"],
  [326, "Ice Hunter"],
  [337, "Thriller Bark"],
  [382, "L'île thermale"],
  [385, "Archipel Sabaody"],
  [408, "Amazon Lily"],
  [422, "Impel Down"],
  [426, "Little East Blue"],
  [430, "Impel Down (suite)"],
  [457, "Marineford"],
  [490, "Après-guerre"],
  [517, "Retour à Sabaody"],
  [523, "L'île des Hommes-Poissons"],
  [575, "L'ambition de Z"],
  [579, "Punk Hazard"],
  [626, "Le sauvetage de Caesar"],
  [629, "Dressrosa"],
  [747, "La mine d'argent"],
  [751, "Zou"],
  [780, "Marine Rookie"],
  [783, "Whole Cake Island"],
  [878, "Rêverie"],
  [890, "Wano"],
  [1086, "Egghead"],
  [1156, "Elbaph"],
];

// Tables par identifiant TheTVDB de la série. `season` : saison Plex numérotée en ordre absolu.
export const ARC_TABLES = {
  81797: { season: 1, arcs: ONE_PIECE.map(([from, title], i) => ({ number: i + 1, title, from })) },
};

// Identifiant TheTVDB d'une série Plex : `Guid` (nouvel agent, includeGuids=1) ou `guid` de
// l'ancien agent TheTVDB (com.plexapp.agents.thetvdb://81797?lang=fr)
export function tvdbId(item) {
  const guids = [...(item?.Guid || []).map((g) => g?.id), item?.guid];
  for (const guid of guids) {
    const m = typeof guid === "string" && guid.match(/^(?:tvdb|com\.plexapp\.agents\.thetvdb):\/\/(\d+)/);
    if (m) return m[1];
  }
  return null;
}

export const arcTableFor = (item) => ARC_TABLES[tvdbId(item)] ?? null;

// Arc d'un épisode : le dernier dont le début est ≤ son numéro (null avant le premier arc)
export function arcOf(table, absolute) {
  if (!Number.isInteger(absolute) || absolute < 1) return null;
  let found = null;
  for (const arc of table.arcs) {
    if (arc.from > absolute) break;
    found = arc;
  }
  return found;
}

// Épisodes mis en forme (formatMediaItem) : `arc` ajouté à ceux de la saison en ordre absolu,
// et liste des arcs qui ont au moins un épisode présent. `to` : dernier épisode de l'arc,
// absent pour l'arc en cours de diffusion.
export function assignArcs(table, episodes) {
  const counts = new Map();
  const withArcs = episodes.map((ep) => {
    const arc = ep && ep.seasonNumber === table.season ? arcOf(table, ep.episodeNumber) : null;
    if (!arc) return ep;
    counts.set(arc.number, (counts.get(arc.number) || 0) + 1);
    return { ...ep, arc: { number: arc.number, title: arc.title } };
  });
  const arcs = table.arcs
    .map((arc, i) => {
      const next = table.arcs[i + 1];
      return { number: arc.number, title: arc.title, from: arc.from, ...(next && { to: next.from - 1 }), episodeCount: counts.get(arc.number) || 0 };
    })
    .filter((arc) => arc.episodeCount > 0);
  return { episodes: withArcs, arcs };
}
