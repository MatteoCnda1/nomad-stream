// Animés et séries : une seule bibliothèque Plex de séries, séparée en deux onglets dans Nomad.
// Règle validée sur la bibliothèque de la maison (206 séries, décembre 2026 : les 97 animés
// connus de Sonarr reconnus, aucun raté) :
// - genre « Anime » (ou « Animé ») : animé, quel que soit le pays ;
// - pays Japon et genre « Animation », ou aucun genre (fiche Plex incomplète) : animé ;
// - le reste est une série, y compris une série japonaise en prises de vue réelles (Japon, Drame).
// Piège : la liste d'une bibliothèque (/all) ne renvoie que les 2 ou 3 premiers genres d'une série
// (« 86 Eighty Six » : Drame, Guerre, sans Animation). Au premier déploiement, 38 animés sur 98
// restaient ainsi dans les séries. Les genres complets viennent du filtre de genre de Plex
// (`/all?genre=<id>`) : `genreSets` = { animation, anime }, ensembles de ratingKey (routes/catalog.js).
// Sans eux (recherche, fiche d'une série, dont les genres sont complets), les genres de l'élément
// sont pris tels quels.
// Les genres de Plex sont en français (« Animation », « Drame », « Anime »…), les pays en anglais
// (« Japan ») : les deux langues sont acceptées.

// « Animé » → « anime », « Japon » → « japon »
const normalize = (text) =>
  String(text)
    .normalize("NFD")
    .replace(/[̀-ͯ]/g, "")
    .toLowerCase()
    .trim();

// Étiquettes d'un tableau Plex (`Genre`, `Country` : objets { tag }), normalisées
const tags = (list) => (Array.isArray(list) ? list : []).map((t) => normalize(t?.tag ?? t)).filter(Boolean);

const JAPAN = new Set(["japan", "japon"]);
const ANIME_GENRES = new Set(["anime"]);
const ANIMATION = "animation";

// Série Plex (réponse brute de Plex, avec `Genre` et `Country`) : est-ce un animé ?
// `genreSets` (facultatif) : séries ayant le genre « Animation » et « Anime » d'après Plex, genres complets.
export function isAnime(item, genreSets = null) {
  if (!item) return false;
  const key = String(item.ratingKey);
  const genres = tags(item.Genre);
  if (genres.some((g) => ANIME_GENRES.has(g)) || genreSets?.anime?.has(key)) return true;
  if (!tags(item.Country).some((c) => JAPAN.has(c))) return false;
  if (genres.length === 0 || genres.includes(ANIMATION)) return true;
  return genreSets?.animation?.has(key) === true;
}

// Genres de Plex utiles à la règle, par leur titre normalisé
export const genreKind = (title) => {
  const t = normalize(title);
  return ANIME_GENRES.has(t) ? "anime" : t === ANIMATION ? "animation" : null;
};

// Filtre `kind` de /api/shows : « anime » (animés), « series » (le reste)
export const SHOW_KINDS = new Set(["anime", "series"]);
export const matchesKind = (item, kind) => (kind === "anime" ? item.anime === true : item.anime !== true);
