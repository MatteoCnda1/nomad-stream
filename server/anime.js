// Animés et séries : une seule bibliothèque Plex de séries, séparée en deux onglets dans Nomad.
// Règle validée sur la bibliothèque de la maison (206 séries, décembre 2026 : les 97 animés
// connus de Sonarr reconnus, aucun raté) :
// - genre « Anime » (ou « Animé ») : animé, quel que soit le pays ;
// - pays Japon et genre « Animation », ou aucun genre (fiche Plex incomplète) : animé ;
// - le reste est une série, y compris une série japonaise en prises de vue réelles (Japon, Drame).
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
export function isAnime(item) {
  if (!item) return false;
  const genres = tags(item.Genre);
  if (genres.some((g) => ANIME_GENRES.has(g))) return true;
  if (!tags(item.Country).some((c) => JAPAN.has(c))) return false;
  return genres.length === 0 || genres.includes(ANIMATION);
}

// Filtre `kind` de /api/shows : « anime » (animés), « series » (le reste)
export const SHOW_KINDS = new Set(["anime", "series"]);
export const matchesKind = (item, kind) => (kind === "anime" ? item.anime === true : item.anime !== true);
