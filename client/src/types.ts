export interface MediaItem {
  id: string;
  key: string;
  type: "movie" | "episode" | "track" | "show" | "album" | "artist";
  title: string;
  originalTitle?: string;
  parentTitle?: string;
  grandparentTitle?: string;
  seasonNumber?: number;
  episodeNumber?: number;
  summary: string;
  year?: number;
  duration: number;
  durationMinutes: number;
  viewOffset: number;
  progressPercent: number;
  watched?: boolean; // film, épisode : vu en entier au moins une fois (par le profil)
  lastViewedAt?: number | null; // film, épisode : dernière lecture (ms), finie ou entamée
  showId?: string; // épisode : sa série
  anime?: boolean; // série (et épisode de « Continuer la lecture ») : animé, onglet « Animés »
  arc?: { number: number; title: string }; // épisode d'une série rangée par arcs (One Piece)
  rating?: number | null;
  contentRating?: string;
  studio?: string;
  tagline?: string;
  addedAt: number;
  thumb: string | null;
  art: string | null;
  parentThumb: string | null;
  grandparentThumb: string | null;
  genres: string[];
  directors: string[];
  roles: string[];
  partKey: string | null;
  partId?: string | null;
  bitrate?: number | null; // kb/s
  container?: string | null;
  videoCodec?: string | null;
  audioCodec?: string | null;
  videoResolution?: string | null;
  streamUrl?: string;
  trackNumber?: number;
  score?: number; // pertinence dans une recherche (0 à 1)
  autoplay?: boolean; // ajouté à la file par la lecture continue
  unavailable?: boolean; // playlist, « Ma liste » : introuvable dans la bibliothèque (#67)
  spotifyId?: string; // titre d'une playlist importée de Spotify (absent : ajouté dans Nomad)
}

export interface StreamTrack {
  id: number;
  index: number;
  language: string;
  languageCode: string;
  title: string;
  codec?: string;
  channels?: number;
  selected: boolean;
  forced?: boolean;
}

export interface MediaDetail extends MediaItem {
  audioStreams: StreamTrack[];
  subtitleStreams: StreamTrack[];
  directStreamUrl: string;
  hlsStreamUrl: string;
  // Fichier absent du disque du serveur (fiche Plex encore présente) : ni lecture ni téléchargement
  missing?: boolean;
  // Version lue (index Plex) quand la fiche en compte plusieurs, dont certaines disparues
  mediaIndex?: number;
  // Début du générique de fin (ms), quand Plex l'a détecté (Plex Pass) : l'épisode suivant est
  // proposé à ce moment-là plutôt qu'à la toute fin
  creditsStart?: number | null;
}

export interface Season {
  id: string;
  key: string;
  title: string;
  seasonNumber: number;
  episodeCount: number;
  thumb: string | null;
}

// Arc narratif d'une série rangée par arcs plutôt que par saisons (One Piece, en ordre absolu)
export interface Arc {
  number: number;
  title: string;
  from: number; // premier épisode (numéro absolu)
  to?: number; // dernier épisode ; absent pour l'arc en cours de diffusion
  episodeCount: number; // épisodes présents dans la bibliothèque
}

export interface ShowDetail {
  show: MediaItem;
  seasons: Season[];
  episodes: MediaItem[];
  arcs?: Arc[]; // présent : les épisodes se choisissent par arc et non par saison
}

export interface ArtistDetail {
  artist: MediaItem;
  albums: MediaItem[];
}

export interface AlbumDetail {
  album: MediaItem;
  tracks: MediaItem[];
}

export interface Playlist {
  id: string;
  title: string;
  description?: string;
  createdAt: number;
  updatedAt: number;
  tracks: MediaItem[];
  coverArt?: string | null;
  spotify?: SpotifyLink; // playlist importée de Spotify (gérée par la passerelle)
}

// Import d'une playlist Spotify (server/spotify-playlist.js) : état de chaque titre Spotify
export type SpotifyTrackStatus = "ok" | "pending" | "notfound" | "failed" | "missing";
export interface SpotifyLink {
  id: string;
  name: string;
  owner?: string;
  cover?: string | null;
  total?: number | null; // titres annoncés par Spotify
  truncated?: boolean; // plus de 100 titres : seuls les 100 premiers ont pu être lus
  syncedAt: number;
  rev: number;
  // source : « FLAC · Soulseek », « MP3 · YouTube »… pour un titre téléchargé
  tracks: { sid: string; title: string; artists: string[]; durationMs?: number | null; status: SpotifyTrackStatus; source?: string }[];
}

// Titres téléchargés par source et qualité : { "FLAC · Soulseek": 8, "MP3 · YouTube": 2 }
export type SourceCounts = Record<string, number>;

export interface SpotifyProgress {
  total: number;
  inLibrary: number;
  pending: number;
  notFound: number;
  missing: number;
  sources?: SourceCounts | null;
}

export interface SpotifyPreview {
  id: string;
  url: string;
  name: string;
  owner: string;
  cover: string | null;
  readable: number;
  total: number | null;
  truncated: boolean;
  inLibrary: number;
  missing: number;
  canDownload: boolean;
  existing: { id: string; title: string } | null;
}

// Genre de la musique (#50) : un dossier de genre de la bibliothèque (« Rap FR », « Reggae »…)
export interface MusicGenre {
  id: string;
  name: string;
  trackCount: number;
  artistCount: number;
  covers: string[]; // pochettes des albums phares du genre, pour la mosaïque
}

// Mix tout fait : titres du genre tirés au hasard par la passerelle
export interface GenreMix {
  genre: MusicGenre;
  items: MediaItem[];
}

export interface HubData {
  onDeck: MediaItem[];
  recentMovies: MediaItem[];
  recentShows: MediaItem[]; // séries et animés mêlés
  recentSeries?: MediaItem[]; // séries seulement (absent d'un serveur plus ancien)
  recentAnime?: MediaItem[]; // animés seulement
  recentMusic: MediaItem[];
}

export interface SearchResults {
  top: MediaItem | null; // meilleur résultat, tous types confondus
  movies: MediaItem[];
  shows: MediaItem[];
  artists: MediaItem[];
  albums: MediaItem[];
  tracks: MediaItem[];
}

// --- Demandes (page « Demander », par Seerr côté serveur) ---

// none : à demander ; pending : en attente d'approbation ; processing : en cours de
// téléchargement ; partial : en partie disponible ; available : disponible ; blocked : refusé ;
// failed : téléchargement en échec (musique), la demande peut être refaite
export type RequestStatus = "none" | "pending" | "processing" | "partial" | "available" | "blocked" | "failed";

export interface RequestResult {
  type: "movie" | "show";
  tmdbId: number;
  title: string;
  originalTitle: string | null;
  year: number | null;
  overview: string;
  poster: string | null;
  status: RequestStatus;
  plexId: string | null; // fiche Nomad quand le titre est (en partie) disponible
}

export interface RequestSeason {
  number: number;
  name: string;
  episodes: number;
  year: number | null;
  status: RequestStatus;
}

export interface RequestShow extends RequestResult {
  seasons: RequestSeason[];
}

// Musique demandée (service du LXC 103 : YouTube Music + yt-dlp)
// artist : ses 20 titres les plus écoutés qui manquent à la bibliothèque
export type MusicKind = "artist" | "album" | "single" | "ep" | "song";

export interface MusicRequestResult {
  type: "music";
  kind: MusicKind;
  id: string;
  title: string;
  artist: string;
  year: number | null;
  album: string | null; // titre seul : son album
  cover: string | null;
  status: RequestStatus;
  plexAlbumId: string | null; // album Nomad qui le contient déjà
  plexArtistId: string | null; // artiste déjà dans Nomad
  progress: { done: number; total: number } | null; // en cours, ou terminée en partie (17 / 20)
  error: string | null;
  note: string | null; // « déjà tous dans la bibliothèque »
  sources?: SourceCounts | null; // source et qualité des titres faits
}
