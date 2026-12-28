// Playlists importées de Spotify : ce que Nomad en retient, et où vont les titres.
//
// Une playlist importée reste une playlist Nomad ordinaire (on y ajoute des titres, on la
// réordonne, on en retire). Elle porte en plus `spotify` : l'identifiant de la playlist Spotify
// et ses titres dans l'ordre Spotify, chacun avec son état :
//   ok        dans la bibliothèque, mis dans la playlist
//   pending   demandé au service de musique, pas encore dans Plex
//   notfound  introuvable sur YouTube Music
//   failed    téléchargement raté (réessayé à la prochaine mise à jour)
//   missing   absent, et pas de service de musique pour le télécharger
// Un titre de la playlist venu de Spotify porte `spotifyId` ; un ajout fait dans Nomad n'en a pas.
// `spotify.rev` augmente à chaque changement fait par la passerelle (arrivée d'un titre, mise à
// jour) ; chaque titre placé par la passerelle retient la sienne (`rev`).
//
// Règles d'ordre :
// - Arrivée d'un titre téléchargé : il est inséré juste après le titre Spotify qui le précède
//   dans l'ordre Spotify et qui est dans la playlist (sinon avant le premier qui le suit, sinon
//   à la fin). Rien d'autre ne bouge : un ordre choisi à la main est gardé.
// - « Mettre à jour depuis Spotify » : les titres Spotify reprennent l'ordre Spotify ; ceux qui
//   n'y sont plus sont retirés ; les ajouts faits dans Nomad restent, chacun derrière le titre
//   Spotify qui le précédait (si ce titre est retiré, derrière le précédent encore là ; en tête
//   de playlist s'il n'y en a pas). Un titre Spotify retiré à la main revient s'il est encore
//   dans la playlist Spotify.

export const SPOTIFY_STATUSES = new Set(["ok", "pending", "notfound", "failed", "missing"]);

// Titres d'une playlist → identifiants Spotify présents
const sidsOf = (tracks) => new Set(tracks.map((t) => t.spotifyId).filter(Boolean));

// Insère les titres arrivés (Map sid → élément) à leur place, sans déplacer les autres
export function insertArrived(tracks, order, arrived) {
  const out = [...tracks];
  const present = sidsOf(out);
  order.forEach((sid, i) => {
    const item = arrived.get(sid);
    if (!item || present.has(sid)) return;
    let at = -1;
    for (let j = i - 1; j >= 0 && at < 0; j--) {
      if (present.has(order[j])) at = out.findIndex((t) => t.spotifyId === order[j]) + 1;
    }
    for (let j = i + 1; j < order.length && at < 0; j++) {
      if (present.has(order[j])) at = out.findIndex((t) => t.spotifyId === order[j]);
    }
    out.splice(at < 0 ? out.length : at, 0, { ...item, spotifyId: sid });
    present.add(sid);
  });
  return out;
}

// Mise à jour depuis Spotify : `order` (sid, ordre Spotify) ; `available` (Map sid → élément) :
// titres de la bibliothèque à mettre s'ils ne sont pas déjà dans la playlist
export function layoutUpdate(tracks, order, available) {
  const groups = new Map([[null, []]]);
  const anchors = [null];
  const existing = new Map();
  let anchor = null;
  for (const t of tracks) {
    if (t.spotifyId) {
      if (existing.has(t.spotifyId)) continue; // doublon
      existing.set(t.spotifyId, t);
      anchor = t.spotifyId;
      anchors.push(anchor);
      groups.set(anchor, []);
    } else {
      groups.get(anchor).push(t);
    }
  }
  const wanted = new Set(order);
  const kept = (sid) => sid === null || wanted.has(sid);
  // Ajouts faits dans Nomad derrière un titre retiré : derrière le précédent encore là
  for (let i = 1; i < anchors.length; i++) {
    if (kept(anchors[i])) continue;
    let j = i - 1;
    while (!kept(anchors[j])) j--;
    groups.get(anchors[j]).push(...groups.get(anchors[i]));
    groups.set(anchors[i], []);
  }
  const out = [...groups.get(null)];
  for (const sid of order) {
    const track = existing.get(sid) ?? (available.has(sid) ? { ...available.get(sid), spotifyId: sid } : null);
    if (track) out.push(track);
    out.push(...(groups.get(sid) || []));
  }
  return out;
}

// Playlist envoyée par un appareil (PUT) sur une playlist importée : la passerelle garde la main
// sur `spotify`. Un appareil ancien (sans `spotifyId` ni `spotify`) ne fait pas perdre l'origine
// des titres : elle est retrouvée par l'identifiant Plex. Les titres placés par la passerelle
// depuis la version que l'appareil connaissait (spotify.rev) et qu'il n'a donc jamais vus sont
// remis à leur place, au lieu d'être effacés par sa copie en retard.
export function mergeIncoming(stored, incoming) {
  if (!stored?.spotify) return incoming;
  const pool = new Map();
  for (const t of stored.tracks) {
    if (!t.spotifyId) continue;
    if (!pool.has(t.id)) pool.set(t.id, []);
    pool.get(t.id).push(t.spotifyId);
  }
  const seen = new Set();
  let tracks = incoming.tracks.map((t) => {
    if (t.spotifyId) {
      seen.add(t.spotifyId);
      return t;
    }
    const sids = pool.get(t.id);
    while (sids?.length) {
      const sid = sids.shift();
      if (seen.has(sid) || incoming.tracks.some((o) => o.spotifyId === sid)) continue;
      seen.add(sid);
      return { ...t, spotifyId: sid };
    }
    return t;
  });
  const known = incoming.spotify?.id === stored.spotify.id ? incoming.spotify.rev || 0 : 0;
  const unseen = new Map();
  for (const e of stored.spotify.tracks) {
    if (e.status !== "ok" || (e.rev || 0) <= known || seen.has(e.sid)) continue;
    const track = stored.tracks.find((t) => t.spotifyId === e.sid);
    if (track) unseen.set(e.sid, track);
  }
  if (unseen.size) tracks = insertArrived(tracks, stored.spotify.tracks.map((e) => e.sid), unseen);
  return { ...incoming, tracks, spotify: stored.spotify };
}

// Avancement d'une playlist importée (affiché par les applis)
export function spotifyProgress(spotify) {
  const count = (s) => spotify.tracks.filter((t) => t.status === s).length;
  return {
    total: spotify.tracks.length,
    inLibrary: count("ok"),
    pending: count("pending"),
    notFound: count("notfound") + count("failed"),
    missing: count("missing"),
    sources: sourceCounts(spotify.tracks),
  };
}

// Titres téléchargés par source et qualité : { "FLAC · Soulseek": 8, "MP3 · YouTube": 2 }
function sourceCounts(tracks) {
  const out = {};
  for (const t of tracks) if (t.status === "ok" && t.source) out[t.source] = (out[t.source] || 0) + 1;
  return Object.keys(out).length ? out : null;
}
