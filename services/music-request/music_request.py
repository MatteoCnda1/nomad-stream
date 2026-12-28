#!/opt/media/venv-spotdl/bin/python3
"""Demandes de musique de Nomad (page « Demander », onglet Musique). Tourne dans le LXC 103.

Recherche sur YouTube Music (artistes, albums, singles, EP et titres) et téléchargement à la
demande, de plusieurs sources (sources.py) ; tags et pochette posés avec mutagen, en MP3 comme en
FLAC. Ce qu'on demande :
  - un album (single, EP) : l'album entier ;
  - un titre : ce titre seul, rangé dans le dossier de son album avec son numéro de piste ;
  - un artiste : ses ARTIST_TOP (20) titres les plus écoutés qui manquent à la bibliothèque (ceux
    que Plex connaît déjà pour cet artiste, et les fichiers déjà dans son dossier, sont sautés) ;
  - un lot de titres (kind « tracks ») : une liste {ref, title, artists, durationMs} venue d'ailleurs
    (playlist Spotify importée dans Nomad), décrite par YouTube Music (titre officiel, album,
    durée) ; ceux qu'aucune source n'a sont « introuvables ». Chaque titre a son état (items).

Sources, dans l'ordre (chaque titre fait garde la sienne : « FLAC · Soulseek », « MP3 · YouTube ») :
  - un titre : Soulseek (slskd du LXC 103) en FLAC, sinon en MP3 de 256k au moins ; le fichier doit
    porter le titre et l'artiste (nom ou dossier), durer ±3 s, et n'être ni live, ni remix, ni
    instrumental, ni accéléré… sauf si c'est ce qui est demandé. Recherche de 20 s, 3 personnes
    essayées au plus, SLSK_TIMEOUT par téléchargement. Sinon YouTube Music : résultat « song »
    officiel, durée vérifiée, mêmes variantes écartées ; MP3 320k par yt-dlp ;
  - un album (single, EP) : un dossier Soulseek complet (FLAC d'abord) ; sinon, pour un album
    (kind « album » seulement : c411 compte le ratio), Lidarr par torrent : ajout ciblé de
    l'artiste (sans surveiller ses autres albums) et de cet album, recherche, import, attendu
    LIDARR_WAIT au plus ; sinon titre par titre comme ci-dessus. Un album incomplet est complété
    titre par titre par les autres sources.
Les fichiers Soulseek quittent le dossier de téléchargement de slskd une fois rangés.
Rangement : <MUSIC_ROOT>/<Artiste>/<Album>/<NN> - <Titre>.<mp3|flac> (MUSIC_ROOT = /nas2/Music,
qui fait partie de la bibliothèque Musique de Plex), puis analyse Plex des seuls dossiers ajoutés.
<Artiste> (et l'« artiste de l'album », TPE2) est le nom que Plex connaît déjà, sinon Plex crée un
doublon : « GIMS » sur YouTube Music est « Maitre Gims » dans Plex (ALIASES, comme plex_name() de
ranger_top_ytm.py, puis comparaison sans casse, accents ni ponctuation).

Pourquoi pas Spotify ni spotDL : l'API de Spotify répond 403 (« Active premium subscription
required for the owner of the app ») depuis début décembre 2026.

Une seule demande téléchargée à la fois, dans l'ordre d'arrivée ; une relance reprend là où elle
s'était arrêtée (titres déjà présents sautés). État des demandes : MUSIC_REQUEST_STATE (JSON).

API (en-tête X-Nomad-Token obligatoire, même jeton que MUSIC_REQUEST_TOKEN de Nomad) :
  GET  /health
  GET  /search?q=…           {"results": [{kind, id, title, artist, year, album, cover, request}]}
  GET  /requests             {"requests": [...]} (les 100 plus récentes)
  POST /requests {kind, id}  kind : artist | album | single | ep | song ; 201 (nouvelle) ou 200 (déjà là)
  POST /requests {kind: "tracks", id, title, tracks: [{ref, title, artists, durationMs}]}
                             lot de titres (MAX_LOT au plus) ; 201. Un lot de même id remplace le
                             précédent (ou le suit, s'il est en cours de téléchargement)
  GET  /requests/<kind>/<id> une demande, avec l'état de chaque titre pour un lot (items)

Une demande en échec, ou terminée avec des titres manquants (« 17 / 20 »), peut être refaite :
seuls les titres absents sont repris. Chaque titre a 3 essais espacés (yt-dlp reçoit souvent des
« HTTP Error 403 » passagers) ; si YouTube bloque (« not a bot », 429), la demande s'arrête.

Configuration (variables d'environnement, voir music-request.env.example) : MUSIC_REQUEST_TOKEN,
MUSIC_REQUEST_LISTEN (0.0.0.0:5057), MUSIC_ROOT, MUSIC_REQUEST_STATE, MUSIC_REQUEST_WORK, YTDLP,
WRITE_UID (1000 : le NFS du NAS écrase root), PLEX_URL et PLEX_TOKEN.
"""
import hmac
import json
import os
import re
import shutil
import subprocess
import threading
import time
import unicodedata
import urllib.parse
import urllib.request
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

from sources import AUDIO, Lidarr, Soulseek, ext_of, pick_files, pick_folder, read_key, simple_title, variants

ALBUM_ID = re.compile(r"^MPREb_[A-Za-z0-9_-]{5,40}$")
VIDEO_ID = re.compile(r"^[A-Za-z0-9_-]{11}$")
ARTIST_ID = re.compile(r"^UC[A-Za-z0-9_-]{22}$")
KINDS = {"artist", "album", "single", "ep", "song"}
ID_FORMAT = {"artist": ARTIST_ID, "song": VIDEO_ID}  # les autres : ALBUM_ID
ARTIST_TOP = 20
LOT = "tracks"
LOT_ID = re.compile(r"^[A-Za-z0-9_-]{1,64}$")
REF = re.compile(r"^[A-Za-z0-9:_-]{1,64}$")
MAX_LOT = 300
SEARCH_PAUSE = 3.0  # secondes entre deux recherches d'un lot (rythme lent, YouTube bloque les rafales)
SLSK_TIMEOUT = 300  # délai maximum d'un téléchargement Soulseek (secondes, par titre)
LIDARR_WAIT = 6 * 3600  # attente maximum d'un torrent par Lidarr avant de compléter avec les autres sources
LIDARR_POLL = 300  # état de Lidarr relu toutes les 5 minutes
RETRY_WAITS = (20, 60)  # secondes avant le 2e et le 3e essai d'un titre
MAX_LISTED = 100
# Noms YouTube Music → noms Plex que la comparaison simple ne trouve pas
ALIASES = {"gims": "Maitre Gims"}
BLOCKED = re.compile(r"not a bot|confirm you|cookies|HTTP Error 429|rate.?limit", re.I)
# Erreurs passagères qui valent un nouvel essai (403 sur l'audio : fréquent, souvent levé ensuite)
TRANSIENT = re.compile(r"HTTP Error 403|Forbidden|HTTP Error 5\d\d|timed? ?out|Connection|Temporary failure|fragment", re.I)


def log(*a):
    print(time.strftime("%F %T"), *a, flush=True)


def norm(s):
    return re.sub(r"[^a-z0-9]", "", unicodedata.normalize("NFKD", s or "").encode("ascii", "ignore").decode().lower())


def clean(s):
    """Titre comparable : sans « (feat. …) », « [Remastered] », casse ni accents."""
    return norm(re.sub(r"\s*[(\[].*?[)\]]", "", s or ""))


def file_title(name):
    """« 03 - Titre.mp3 » → « Titre »."""
    return re.sub(r"^\d+\s*[-.]\s*", "", os.path.splitext(name)[0])


def safe(s, n=110):
    """Nom de fichier ou de dossier sûr (jamais vide, jamais « . » ni « .. »)."""
    s = re.sub(r'[\\/:*?"<>|\x00-\x1f]', "-", s or "").strip().strip(".").strip()
    return s[:n].rstrip() or "Sans titre"


def cover_url(thumbnails, size=544):
    """Plus grande vignette, agrandie en carré (les vignettes Google acceptent =wN-hN)."""
    url = (thumbnails or [{}])[-1].get("url") or ""
    if "googleusercontent.com" in url or "ggpht.com" in url:
        return re.sub(r"=w\d+-h\d+.*$", "", url) + f"=w{size}-h{size}-l90-rj"
    return url or None


def artists_of(item):
    return [a.get("name") for a in item.get("artists") or [] if a.get("name")]


def seconds(t):
    """Durée d'un titre de YouTube Music en secondes (duration_seconds, ou « 3:45 »)."""
    if isinstance(t.get("duration_seconds"), (int, float)):
        return t["duration_seconds"]
    m = re.match(r"^(?:(\d+):)?(\d+):(\d\d)$", str(t.get("duration") or t.get("length") or ""))
    return (int(m.group(1) or 0) * 3600 + int(m.group(2)) * 60 + int(m.group(3))) if m else None


def request_key(kind, id_):
    return f"{kind if kind in ('song', 'artist', LOT) else 'album'}:{id_}"


# Version d'un titre qui le distingue de l'original (comme music-requests.js de Nomad) ;
# « radio edit », « remastered » ou « feat. » ne comptent pas
VERSION = re.compile(r"\b(?:re)?mix\b|\blive\b|\bacousti|\binstrumental\b|(?<!radio )\bedit\b|\brework\b|\bcover\b", re.I)


def base_title(s):
    """« Titre - Radio Edit » (façon Spotify) ou « Titre (feat. X) » → « titre » comparable."""
    return clean(re.sub(r"\s+-\s+.*$", "", s or "")) or clean(s)


def is_version(s):
    return bool(VERSION.search(re.sub(r"^[^(\[-]*", "", s or "")))


def clean_lot(tracks):
    """Titres d'un lot reçus de Nomad : champs connus, typés et bornés ; ValueError sinon."""
    if not isinstance(tracks, list) or not tracks or len(tracks) > MAX_LOT:
        raise ValueError(f"tracks : de 1 à {MAX_LOT} titres")
    out, seen = [], set()
    for t in tracks:
        if not isinstance(t, dict):
            raise ValueError("titre invalide")
        ref, title = t.get("ref"), t.get("title")
        artists = t.get("artists") or []
        if not isinstance(ref, str) or not REF.match(ref) or not isinstance(title, str) or not title.strip():
            raise ValueError("titre invalide (ref, title)")
        if not isinstance(artists, list) or not all(isinstance(a, str) for a in artists):
            raise ValueError("artists invalide")
        duration = t.get("durationMs")
        if ref in seen:
            continue
        seen.add(ref)
        out.append({"ref": ref, "title": title.strip()[:200], "artists": [a.strip()[:100] for a in artists if a.strip()][:5],
                    "durationMs": int(duration) if isinstance(duration, (int, float)) and 0 < duration < 3_600_000 else None,
                    "status": "queued"})
    return out


class Store:
    """Demandes, gardées dans un fichier JSON écrit de façon atomique."""

    def __init__(self, path):
        self.path = path
        self.lock = threading.RLock()
        try:
            with open(path) as f:
                self.jobs = json.load(f)
        except FileNotFoundError:
            self.jobs = {}
        # Arrêt pendant un téléchargement : la demande repart (un album confié à Lidarr reste en attente)
        for job in self.jobs.values():
            if job["status"] == "downloading":
                job["status"] = "queued"

    def save(self):
        with self.lock:
            os.makedirs(os.path.dirname(self.path) or ".", exist_ok=True)
            tmp = f"{self.path}.tmp"
            with open(tmp, "w") as f:
                json.dump(self.jobs, f, ensure_ascii=False, indent=1)
            os.replace(tmp, self.path)

    def get(self, key):
        with self.lock:
            job = self.jobs.get(key)
            return dict(job) if job else None

    def update(self, key, **fields):
        with self.lock:
            self.jobs[key].update(fields, updated=time.time())
            self.save()
            return dict(self.jobs[key])

    def add(self, key, job):
        with self.lock:
            self.jobs[key] = job
            self.save()
            return dict(job)

    def next_queued(self):
        with self.lock:
            queued = [j for j in self.jobs.values() if j["status"] == "queued"]
            return dict(min(queued, key=lambda j: j["created"])) if queued else None

    def waiting(self):
        with self.lock:
            return [dict(j) for j in self.jobs.values() if j["status"] == "waiting"]

    def recent(self):
        with self.lock:
            return sorted((dict(j) for j in self.jobs.values()), key=lambda j: -j["created"])[:MAX_LISTED]


def public(job, items=False):
    """Ce que Nomad voit d'une demande ; `items` : l'état de chaque titre d'un lot."""
    if not job:
        return None
    keep = ("kind", "id", "title", "artist", "status", "error", "note", "tracksDone", "tracksTotal", "created", "updated")
    out = {k: job.get(k) for k in keep}
    # Source et qualité des titres faits : {« FLAC · Soulseek » : 8, « MP3 · YouTube » : 2}
    sources = {}
    for i in job.get("items") or []:
        if i.get("source") and i.get("status") == "done":
            sources[i["source"]] = sources.get(i["source"], 0) + 1
    out["sources"] = sources or None
    if items and job.get("items"):
        out["items"] = [{k: i.get(k) for k in ("ref", "title", "status", "got", "source") if i.get(k) is not None}
                        for i in job.get("items") or []]
    return out


class NoLibrary:
    """Bibliothèque inconnue (Plex non configuré) : noms de YouTube Music, rien de déjà présent."""

    def artist_name(self, name):
        return ALIASES.get(norm(name), name)

    def titles(self, name):
        return set()


class PlexLibrary:
    """Artistes de la musique de Plex (section 5) : leur nom exact et leurs titres."""

    def __init__(self, url, token, section="5", ttl=3600):
        self.url, self.token, self.section, self.ttl = url.rstrip("/"), token, section, ttl
        self.artists, self.loaded = {}, 0
        self.lock = threading.Lock()

    def get(self, path):
        sep = "&" if "?" in path else "?"
        req = urllib.request.Request(f"{self.url}{path}{sep}X-Plex-Token={self.token}", headers={"Accept": "application/json"})
        with urllib.request.urlopen(req, timeout=60) as r:
            return json.load(r)["MediaContainer"].get("Metadata") or []

    def find(self, name):
        with self.lock:
            if time.time() - self.loaded > self.ttl:
                try:
                    self.artists = {norm(a["title"]): a for a in self.get(f"/library/sections/{self.section}/all?type=8")}
                    self.loaded = time.time()
                except Exception as e:
                    log("Plex : artistes illisibles :", e)
            return self.artists.get(norm(ALIASES.get(norm(name), name)))

    def artist_name(self, name):
        found = self.find(name)
        return found["title"] if found else ALIASES.get(norm(name), name)

    def titles(self, name):
        found = self.find(name)
        if not found:
            return set()
        try:
            return {clean(t.get("title")) for t in self.get(f"/library/metadata/{found['ratingKey']}/allLeaves")}
        except Exception as e:
            log("Plex : titres illisibles :", name, e)
            return set()


class MusicService:
    def __init__(self, ytm, store, root, download, write, refresh, library=None, pause=2.0, retry_waits=RETRY_WAITS,
                 search_pause=SEARCH_PAUSE, slsk=None, lidarr=None, discard=None, work="/var/tmp/music-request",
                 slsk_timeout=SLSK_TIMEOUT, lidarr_wait=LIDARR_WAIT, lidarr_poll=LIDARR_POLL):
        self.ytm = ytm  # ytmusicapi.YTMusic (ou un faux, en test)
        self.store = store
        self.root = root
        self.download = download  # (videoId, base) -> chemin du MP3, ou exception
        self.write = write  # (source, destination) : copie avec le bon propriétaire
        self.refresh = refresh  # (dossier) : analyse Plex
        self.library = library or NoLibrary()  # noms et titres déjà dans Plex
        self.pause = pause
        self.retry_waits = retry_waits
        self.search_pause = search_pause
        self.slsk = slsk  # sources.Soulseek (ou un faux) ; None : pas de Soulseek
        self.lidarr = lidarr  # sources.Lidarr (ou un faux) ; None : pas de torrents
        self.discard = discard or (lambda path: os.remove(path))  # efface un fichier reçu de Soulseek
        self.work = work
        self.slsk_timeout = slsk_timeout
        self.lidarr_wait = lidarr_wait
        self.lidarr_poll = lidarr_poll
        self.wake = threading.Event()

    # --- recherche ---
    def search(self, q):
        results = []
        nq = norm(q)
        # Artistes : le premier que propose YouTube Music, et ceux dont le nom est cherché
        for i, r in enumerate((self.ytm.search(q, filter="artists", limit=5) or [])[:5]):
            name = r.get("artist") or ""
            if r.get("resultType") != "artist" or not ARTIST_ID.match(r.get("browseId") or "") or not name:
                continue
            if i == 0 or (norm(name) and norm(name) in nq):
                results.append({"kind": "artist", "id": r["browseId"], "title": name, "artist": name,
                                "year": None, "album": None, "cover": cover_url(r.get("thumbnails"))})
        for r in self.ytm.search(q, filter="albums", limit=20) or []:
            kind = str(r.get("type") or "Album").lower()
            if r.get("resultType") != "album" or not ALBUM_ID.match(r.get("browseId") or ""):
                continue
            results.append({
                "kind": kind if kind in KINDS else "album",
                "id": r["browseId"],
                "title": r.get("title") or "",
                "artist": " & ".join(artists_of(r)[:3]),
                "year": int(r["year"]) if str(r.get("year") or "").isdigit() else None,
                "album": None,
                "cover": cover_url(r.get("thumbnails")),
            })
        for r in (self.ytm.search(q, filter="songs", limit=10) or [])[:10]:
            if r.get("resultType") != "song" or not VIDEO_ID.match(r.get("videoId") or ""):
                continue
            results.append({
                "kind": "song",
                "id": r["videoId"],
                "title": r.get("title") or "",
                "artist": " & ".join(artists_of(r)[:3]),
                "year": None,
                "album": (r.get("album") or {}).get("name"),
                "cover": cover_url(r.get("thumbnails")),
            })
        # Artistes, puis les sorties de l'artiste cherché (YouTube Music mêle hommages, reprises
        # et berceuses à la discographie), chacune dans l'ordre de YouTube Music, titres à la fin
        own = lambda r: bool(norm(r["artist"].split(" & ")[0])) and norm(r["artist"].split(" & ")[0]) in nq
        results.sort(key=lambda r: (r["kind"] != "artist", r["kind"] == "song", not own(r)))
        for r in results:
            r["request"] = public(self.store.get(request_key(r["kind"], r["id"])))
        return results

    # --- demandes ---
    def request(self, kind, id_, tracks=None, title=None):
        if kind == LOT:
            return self.request_lot(id_, tracks, title)
        if kind not in KINDS:
            raise ValueError("kind invalide (artist, album, single, ep ou song)")
        if not ID_FORMAT.get(kind, ALBUM_ID).match(id_ or ""):
            raise ValueError("identifiant invalide")
        key = request_key(kind, id_)
        existing = self.store.get(key)
        incomplete = existing and existing["status"] == "done" and (existing.get("tracksDone") or 0) < (existing.get("tracksTotal") or 0)
        if existing and existing["status"] != "failed" and not incomplete:
            return public(existing), False
        now = time.time()
        job = self.store.add(key, {
            "key": key, "kind": kind, "id": id_, "title": None, "artist": None, "status": "queued",
            "error": None, "note": None, "tracksDone": 0, "tracksTotal": None, "created": now, "updated": now,
        })
        log("demande :", key)
        self.wake.set()
        return public(job), True

    def request_lot(self, id_, tracks, title):
        """Lot de titres : toujours accepté (les titres déjà là seront sautés). Pendant un
        téléchargement, le nouveau lot attend la fin de celui en cours (next)."""
        if not LOT_ID.match(id_ or ""):
            raise ValueError("identifiant invalide")
        items = clean_lot(tracks)
        key = request_key(LOT, id_)
        label = str(title or "").strip()[:120] or "Lot de titres"
        existing = self.store.get(key)
        if existing and existing["status"] == "downloading":
            job = self.store.update(key, next=items, title=label)
            log("lot mis en attente :", key, len(items), "titre(s)")
            return public(job, items=True), False
        now = time.time()
        job = self.store.add(key, {
            "key": key, "kind": LOT, "id": id_, "title": label, "artist": None, "status": "queued", "error": None,
            "note": None, "tracksDone": 0, "tracksTotal": len(items), "items": items, "next": None,
            "created": existing["created"] if existing else now, "updated": now,
        })
        log("lot :", key, len(items), "titre(s)")
        self.wake.set()
        return public(job, items=True), True

    def one(self, kind, id_):
        return public(self.store.get(request_key(kind, id_)), items=True)

    def listing(self):
        return [public(j) for j in self.store.recent()]

    # --- bonne version sur YouTube Music ---
    def find_song(self, it):
        """Meilleur résultat de YouTube Music pour un titre, ou None : résultat de type « song »
        (titre officiel, pas un clip), même titre (sans « feat. » ni « radio edit »), un artiste en
        commun (obligatoire), durée proche (plus de 15 s d'écart : écarté) ; aucune variante (live, remix,
        accéléré, reprise…) que le titre demandé n'a pas."""
        artists = {norm(ALIASES.get(norm(a), a)) for a in it["artists"]} | {norm(a) for a in it["artists"]}
        artists.discard("")
        want = base_title(it["title"])
        asked = variants(it["title"])
        duration = it.get("duration") or (it["durationMs"] / 1000 if it.get("durationMs") else None)
        q = f"{it['title']} {' '.join(it['artists'][:2])}".strip()
        best, best_score = None, 0
        for r in (self.ytm.search(q, filter="songs", limit=5) or [])[:5]:
            if r.get("resultType") != "song" or not VIDEO_ID.match(r.get("videoId") or "") or not r.get("title"):
                continue
            if is_version(r["title"]) != is_version(it["title"]) or variants(r["title"]) != asked:
                continue
            got = base_title(r["title"])
            title_score = 2 if got == want else 1 if want and got and (want in got or got in want) else 0
            names = {norm(ALIASES.get(norm(a), a)) for a in artists_of(r)} | {norm(a) for a in artists_of(r)}
            artist_score = 2 if artists & names else 0
            duration_score = 0
            if duration and isinstance(r.get("duration_seconds"), (int, float)):
                delta = abs(r["duration_seconds"] - duration)
                if delta > 15:
                    continue
                duration_score = 2 if delta <= 3 else 1
            score = title_score + artist_score + duration_score
            # Toujours un artiste en commun (un titre exact de même durée mis en ligne par un autre
            # compte est un repost) : titre exact, ou ressemblant et confirmé par la durée
            if title_score and artist_score and score >= 4 and score > best_score:
                best, best_score = r, score
        return best

    # --- obtenir un titre : Soulseek, puis YouTube Music ---
    def from_soulseek(self, it):
        """(fichier local, extension, étiquette) depuis Soulseek, ou None."""
        if not self.slsk:
            return None
        artist = (it.get("artists") or [""])[0]
        try:
            responses = self.slsk.search(f"{artist} {simple_title(it['title'])}".strip())
        except Exception as e:
            log("  Soulseek : recherche impossible :", str(e)[-160:])
            return None
        for c in pick_files(responses, it["title"], it.get("artists") or [], it.get("duration")):
            try:
                got = self.slsk.download(c["username"], [c["file"]], self.slsk_timeout)
            except Exception as e:
                log("  Soulseek : téléchargement impossible :", str(e)[-160:])
                continue
            local = got.get(c["file"]["filename"])
            if local:
                return self.take(local), ext_of(local), f"{c['quality'].split()[0]} · Soulseek"
            log("  Soulseek : rien reçu de", c["username"][:3] + "…")
        return None

    def from_youtube(self, it):
        video = it.get("video_id")
        # Pas d'identifiant, ou un clip (« OMV ») plutôt que le titre officiel : le titre est cherché
        if not video or it.get("video_type") not in (None, "MUSIC_VIDEO_TYPE_ATV"):
            found = self.find_song(it)
            if found:
                video = found["videoId"]
        if not video:
            return None
        return self.fetch(video), "mp3", "MP3 · YouTube"

    def obtain(self, it):
        """Fichier d'un titre (dans le dossier de travail, à étiqueter) : (chemin, extension,
        source). Lève LookupError si aucune source ne l'a ; une erreur YouTube remonte telle quelle."""
        for source in (self.from_soulseek, self.from_youtube):
            got = source(it)
            if got:
                return got
        raise LookupError("introuvable")

    def take(self, path):
        """Fichier reçu de Soulseek : copié dans le dossier de travail (local, modifiable), l'original
        quitte le dossier de téléchargement."""
        os.makedirs(self.work, exist_ok=True)
        local = os.path.join(self.work, f"slsk-{time.time_ns()}{os.path.splitext(path)[1].lower()}")
        shutil.copyfile(path, local)
        self.discard(path)
        return local

    def store_file(self, src, folder, name, it, artist, images, origin=""):
        """Étiquette (titre, artistes, artiste de l'album = nom Plex, pochette) puis range le fichier."""
        if it.get("cover") not in images:
            images[it.get("cover")] = fetch_cover(it.get("cover"))
        tag(src, title=it["title"], artists=" & ".join((it.get("artists") or [artist])[:3]), album_artist=artist,
            album=it.get("album") or "Singles", number=it.get("number"), total=it.get("total"), year=it.get("year"),
            image=images[it.get("cover")], source=it.get("video_id") if "YouTube" in origin or not origin else origin)
        dest = os.path.join(folder, f"{name}.{ext_of(src)}")
        self.write(src, dest)
        os.remove(src)
        return dest

    # --- lot de titres ---
    def run_lot(self, job):
        key = job["key"]
        items = [dict(i) for i in job.get("items") or []]
        done = sum(1 for i in items if i["status"] in ("done", "present"))
        self.store.update(key, status="downloading", tracksTotal=len(items), tracksDone=done, error=None, note=None)
        images = {}
        for it in items:
            if it["status"] in ("done", "present", "notfound"):
                continue
            try:
                found = self.find_song(it)
            except Exception as e:
                log("  recherche impossible", it["title"], "|", str(e)[-200:])
                if BLOCKED.search(str(e)):
                    return self.stop_lot(key, items, done)
                found = None
            finally:
                time.sleep(self.search_pause)
            if not found and not self.slsk:
                it["status"] = "notfound"
                self.store.update(key, items=items)
                continue
            # Métadonnées de YouTube Music quand il a le titre (album, pochette, durée officielle)
            arts = (artists_of(found) if found else []) or it["artists"] or ["Inconnu"]
            track = {
                "title": found["title"] if found else it["title"], "artists": arts,
                "album": ((found or {}).get("album") or {}).get("name") or "Singles",
                "duration": (it["durationMs"] / 1000 if it.get("durationMs") else None) or (found or {}).get("duration_seconds"),
                "video_id": found["videoId"] if found else None, "video_type": None,
                "cover": cover_url(found.get("thumbnails")) if found else None, "number": None, "total": None, "year": None,
            }
            artist = self.library.artist_name(arts[0])
            artist_dir = os.path.join(self.root, safe(artist))
            folder = os.path.join(artist_dir, safe(track["album"]))
            got = {"title": track["title"], "artist": artist, "album": track["album"]}
            if base_title(track["title"]) in {base_title(t) for t in self.present(artist_dir)} | self.library.titles(arts[0]):
                it.update(status="present", got=got)
            else:
                try:
                    path, _, source = self.obtain(track)
                    self.store_file(path, folder, safe(track["title"]), track, artist, images, source)
                except LookupError:
                    it["status"] = "notfound"
                    self.store.update(key, items=items)
                    continue
                except Exception as e:
                    log("  échec", it["title"], "|", str(e)[-200:])
                    if BLOCKED.search(str(e)):
                        return self.stop_lot(key, items, done)
                    it["status"] = "failed"
                    self.store.update(key, items=items)
                    continue
                # Analyse Plex du dossier tout de suite : Nomad range le titre dans la playlist dès que
                # Plex le voit, sans attendre la fin du lot
                self.refresh(folder)
                time.sleep(self.pause)
                it.update(status="done", got=got, source=source)
            done += 1
            self.store.update(key, items=items, tracksDone=done)
        missing = sum(1 for i in items if i["status"] == "notfound")
        failed = sum(1 for i in items if i["status"] == "failed")
        log("lot fini :", key, f"{done}/{len(items)}", f"{missing} introuvable(s)", f"{failed} en échec")
        parts_ = [f"{missing} introuvable(s)" if missing else "", f"{failed} en échec" if failed else ""]
        job = self.store.update(key, status="done" if done or not failed else "failed", tracksDone=done,
                                error=", ".join(p for p in parts_ if p) or None)
        return self.next_lot(key) or job

    def stop_lot(self, key, items, done):
        """YouTube bloque : arrêt, les titres pas encore faits restent à faire (« queued »)."""
        for i in items:
            if i["status"] == "failed":
                i["status"] = "queued"
        job = self.store.update(key, status="failed", items=items, tracksDone=done,
                                error="YouTube refuse les téléchargements pour l'instant, réessayez plus tard")
        return self.next_lot(key) or job

    def next_lot(self, key):
        """Lot arrivé pendant le téléchargement : il prend la suite (états déjà connus gardés)."""
        job = self.store.get(key)
        if not job or not job.get("next"):
            return None
        known = {i["ref"]: i for i in job.get("items") or [] if i["status"] in ("done", "present")}
        items = [dict(known[i["ref"]]) if i["ref"] in known else i for i in job["next"]]
        self.wake.set()
        return self.store.update(key, status="queued", items=items, next=None, tracksTotal=len(items),
                                 tracksDone=sum(1 for i in items if i["status"] in ("done", "present")))

    # --- téléchargement ---
    def plan(self, job):
        """(titre de la demande, artiste, [titres]) ; titre : {number, total, video_id, video_type,
        title, artists, album, year, cover, duration}. L'artiste est le nom de YouTube Music."""
        def item(number, t, title, artists, album, year, cover, total=None):
            return {"number": number, "total": total, "video_id": t.get("videoId"), "video_type": t.get("videoType"),
                    "title": title, "artists": artists, "album": album or "Singles", "year": year, "cover": cover,
                    "duration": seconds(t)}

        if job["kind"] == "artist":
            a = self.ytm.get_artist(job["id"])
            name = a.get("name") or "Inconnu"
            songs = (a.get("songs") or {}).get("results") or []
            playlist = (a.get("songs") or {}).get("browseId")
            if playlist:
                try:
                    songs = self.ytm.get_playlist(playlist, limit=60).get("tracks") or songs
                except Exception as e:
                    log("  liste des titres de l'artiste illisible :", e)
            items = [
                item(None, t, t.get("title"), artists_of(t) or [name], (t.get("album") or {}).get("name"), None,
                     cover_url(t.get("thumbnails")))
                for t in songs
                if t.get("videoId") and t.get("title") and t.get("isAvailable", True) is not False
            ]
            return name, name, items
        if job["kind"] == "song":
            w = self.ytm.get_watch_playlist(job["id"], limit=1)["tracks"][0]
            album = w.get("album") or {}
            if album.get("id") and ALBUM_ID.match(album["id"]):
                a = self.ytm.get_album(album["id"])
                for n, t in enumerate(a.get("tracks") or [], 1):
                    if t.get("videoId") == job["id"] or norm(t.get("title")) == norm(w.get("title")):
                        arts = artists_of(a) or ["Inconnu"]
                        title = t.get("title") or w.get("title")
                        return title, arts[0], [item(t.get("trackNumber") or n, dict(t, videoId=job["id"]), title, artists_of(t) or arts,
                                                     a.get("title") or album.get("name"), a.get("year"), cover_url(a.get("thumbnails")))]
            arts = artists_of(w) or ["Inconnu"]
            return w.get("title"), arts[0], [item(None, dict(w, videoId=job["id"]), w.get("title"), arts, album.get("name"), w.get("year"),
                                                  cover_url(w.get("thumbnail")))]
        a = self.ytm.get_album(job["id"])
        arts = artists_of(a) or ["Inconnu"]
        tracks = [t for t in a.get("tracks") or [] if t.get("videoId") and t.get("isAvailable", True) is not False]
        cover = cover_url(a.get("thumbnails"))
        return a.get("title"), arts[0], [
            item(t.get("trackNumber") or n, t, t.get("title"), artists_of(t) or arts, a.get("title"), a.get("year"),
                 cover, total=len(tracks))
            for n, t in enumerate(tracks, 1)
        ]

    def present(self, artist_dir):
        """Titres déjà dans le dossier de l'artiste (fichiers pas encore vus par Plex compris)."""
        found = set()
        for _, _, files in os.walk(artist_dir):
            found.update(clean(file_title(f)) for f in files if f.lower().endswith((".mp3", ".flac", ".m4a", ".opus", ".ogg")))
        return found

    def fetch(self, video_id):
        """MP3 d'un titre, en 3 essais espacés si l'erreur est passagère ; YouTube qui bloque arrête tout."""
        for attempt, wait in enumerate((0, *self.retry_waits)):
            if wait:
                time.sleep(wait)
            try:
                return self.download(video_id, video_id)
            except Exception as e:
                if BLOCKED.search(str(e)) or not TRANSIENT.search(str(e)) or attempt == len(self.retry_waits):
                    raise
                log(f"  essai {attempt + 1} raté, nouvel essai dans {self.retry_waits[attempt]} s :", str(e)[-120:])

    # --- album : dossier Soulseek complet, puis torrent (Lidarr) ---
    def album_from_soulseek(self, items, states, yt_artist, artist, folder, images):
        """Dossier Soulseek qui a toutes les pistes de l'album (FLAC de préférence). Les pistes
        reçues sont rangées ; les autres restent à faire."""
        album = items[0]["album"]
        try:
            responses = self.slsk.search(f"{yt_artist} {re.sub(r'[(\[].*?[)\]]', '', album)}".strip())
        except Exception as e:
            log("  Soulseek : recherche impossible :", str(e)[-160:])
            return []
        best = pick_folder(responses, items, [yt_artist, artist])
        if not best:
            log("  Soulseek : pas de dossier complet pour", album)
            return []
        log("  Soulseek : dossier complet", best["quality"], "chez", best["username"][:3] + "…")
        try:
            got = self.slsk.download(best["username"], best["files"], self.slsk_timeout * max(1, len(items) // 3))
        except Exception as e:
            log("  Soulseek : téléchargement impossible :", str(e)[-160:])
            return []
        label = f"{best['quality'].split()[0]} · Soulseek"
        stored = []
        for it, st, f in zip(items, states, best["files"]):
            local = got.get(f["filename"])
            if not local or st["status"] in ("done", "present"):
                continue
            try:
                self.store_file(self.take(local), folder, self.track_name(it), it, artist, images, label)
            except Exception as e:
                log("  Soulseek : rangement impossible :", it["title"], str(e)[-160:])
                continue
            st.update(status="done", source=label)
            stored.append(it["title"])
        return stored

    def track_name(self, it):
        return f"{int(it['number']):02d} - {safe(it['title'])}" if it.get("number") else safe(it["title"])

    def album_from_lidarr(self, job, items, states):
        """Après Lidarr : les pistes qu'il a importées sont faites (« FLAC · Torrent ») ; dossiers à analyser."""
        info = job.get("lidarr") or {}
        try:
            state = self.lidarr.state(info["albumId"])
        except Exception as e:
            log("  Lidarr : état illisible :", str(e)[-160:])
            return []
        folders = []
        imported = {base_title(t["title"]): t for t in state["tracks"] if t.get("title")}
        for it, st in zip(items, states):
            t = imported.get(base_title(it["title"]))
            if t and st["status"] not in ("done", "present"):
                st.update(status="done", source=f"{t['quality'].split()[0]} · Torrent")
                folder = os.path.dirname(t["path"] or "")
                if folder and folder not in folders:
                    folders.append(folder)
        if not state["complete"]:
            self.lidarr.give_up(info["albumId"])
        return folders

    def check_waiting(self, now=None):
        """Albums confiés à Lidarr : repris quand ils sont importés, quand plus rien ne se télécharge,
        ou au bout de LIDARR_WAIT (complétés alors par les autres sources). → True si un a repris."""
        now = now if now is not None else time.time()
        for job in self.store.waiting():
            info = job.get("lidarr") or {}
            if info.get("nextCheck", 0) > now:
                continue
            try:
                state = self.lidarr.state(info["albumId"]) if self.lidarr else {"complete": False, "queued": False}
            except Exception as e:
                log("  Lidarr : état illisible :", str(e)[-160:])
                self.store.update(job["key"], lidarr=dict(info, nextCheck=now + self.lidarr_poll))
                continue
            if state["complete"] or not state["queued"] or now - info.get("since", now) > self.lidarr_wait:
                log("Lidarr :", job["key"], "complet" if state["complete"] else "fin d'attente")
                self.store.update(job["key"], status="queued", phase="after_lidarr", lidarr=dict(info, nextCheck=0))
                return True
            self.store.update(job["key"], lidarr=dict(info, nextCheck=now + self.lidarr_poll))
        return False

    def run_job(self, job):
        key = job["key"]
        if job["kind"] == LOT:
            return self.run_lot(job)
        try:
            label, yt_artist, items = self.plan(job)
        except Exception as e:
            log("introuvable :", key, e)
            return self.store.update(key, status="failed", error="Introuvable sur YouTube Music")
        artist = self.library.artist_name(yt_artist)
        artist_dir = os.path.join(self.root, safe(artist))
        if job["kind"] == "artist":
            # Les plus écoutés qui manquent : ni dans Plex, ni déjà dans le dossier
            have = self.library.titles(yt_artist) | self.present(artist_dir)
            todo, seen = [], set()
            for it in items:
                c = clean(it["title"])
                if c and c not in have and c not in seen:
                    seen.add(c)
                    todo.append(it)
            items = todo[:ARTIST_TOP]
            if not items:
                return self.store.update(key, status="done", title=label, artist=artist, tracksDone=0, tracksTotal=0, error=None,
                                         note="Ses titres les plus écoutés sont déjà tous dans la bibliothèque")
        if not items:
            return self.store.update(key, status="failed", error="Aucun titre disponible")
        resumed = job.get("phase") == "after_lidarr"
        known = {i["ref"]: i for i in job.get("items") or []} if resumed else {}
        ref = lambda it: it["video_id"] or f"n{it['number']}"
        states = [dict(known.get(ref(it)) or {"ref": ref(it), "title": it["title"], "status": "queued"}) for it in items]
        count = lambda: sum(1 for s in states if s["status"] in ("done", "present"))
        self.store.update(key, status="downloading", title=label, artist=artist, tracksTotal=len(items), tracksDone=count(),
                          error=None, note=None, items=states)
        images, folders = {}, []
        album_kind = job["kind"] in ("album", "ep", "single")
        if album_kind and not resumed:
            folder = os.path.join(artist_dir, safe(items[0]["album"]))
            # Pistes déjà là (reprise d'une demande) : rien à chercher pour elles
            for it, st in zip(items, states):
                if self.existing(os.path.join(folder, self.track_name(it))):
                    st["status"] = "present"
            if self.slsk and any(s["status"] == "queued" for s in states):
                if self.album_from_soulseek(items, states, yt_artist, artist, folder, images):
                    folders.append(folder)
                self.store.update(key, items=states, tracksDone=count())
            # Album incomplet : torrent par Lidarr (albums seulement : le ratio de c411 compte)
            if job["kind"] == "album" and self.lidarr and any(s["status"] == "queued" for s in states):
                try:
                    started = self.lidarr.start(yt_artist, artist_dir, label)
                except Exception as e:
                    log("  Lidarr : demande impossible :", str(e)[-160:])
                    started = None
                if started:
                    if folders:
                        self.refresh_all(folders)
                    log("  Lidarr : torrent demandé pour", label)
                    return self.store.update(key, status="waiting", items=states, tracksDone=count(),
                                             note="Torrent demandé, en attente de Lidarr",
                                             lidarr=dict(started, since=time.time(), nextCheck=time.time() + self.lidarr_poll))
        if resumed and self.lidarr:
            folders += self.album_from_lidarr(job, items, states)
            self.store.update(key, items=states, tracksDone=count(), note=None)
        # Piste par piste : Soulseek, puis YouTube Music
        failed = 0
        for it, st in zip(items, states):
            if st["status"] in ("done", "present"):
                continue
            folder = os.path.join(artist_dir, safe(it["album"]))
            name = self.track_name(it)
            if self.existing(os.path.join(folder, name)):
                st["status"] = "present"
            else:
                try:
                    path, _, source = self.obtain(it)
                    self.store_file(path, folder, name, it, artist, images, source)
                except Exception as e:
                    failed += 1
                    log("  échec", it["title"], "|", str(e)[-200:])
                    st["status"] = "failed"
                    if BLOCKED.search(str(e)):
                        if count():
                            self.refresh_all(folders)
                        return self.store.update(key, status="failed", tracksDone=count(), items=states,
                                                 error="YouTube refuse les téléchargements pour l'instant, réessayez plus tard")
                    self.store.update(key, items=states)
                    continue
                st.update(status="done", source=source)
                time.sleep(self.pause)
            if folder not in folders:
                folders.append(folder)
            self.store.update(key, tracksDone=count(), items=states)
        done = count()
        if done == 0:
            return self.store.update(key, status="failed", items=states, error="Aucun titre n'a pu être téléchargé")
        self.refresh_all(folders)
        log("fini :", key, f"{done}/{len(items)}", artist_dir)
        return self.store.update(key, status="done", phase=None, lidarr=None, items=states,
                                 error=f"{failed} titre(s) introuvable(s) pour l'instant, réessayez plus tard" if failed else None)

    def existing(self, base):
        """Piste déjà rangée (en MP3 ou en FLAC) : chemin sans extension."""
        return any(os.path.exists(f"{base}.{e}") for e in AUDIO)

    def refresh_all(self, folders):
        # Un seul passage de Plex sur le dossier de l'artiste quand plusieurs albums ont reçu des titres
        parents = {os.path.dirname(f) for f in folders}
        for f in (parents if len(folders) > 1 and len(parents) == 1 else folders):
            self.refresh(f)

    def worker(self):
        while True:
            job = self.store.next_queued()
            if not job:
                try:
                    if self.lidarr and self.check_waiting():
                        continue
                except Exception as e:
                    log("Lidarr : suivi impossible :", e)
                self.wake.wait(60)
                self.wake.clear()
                continue
            try:
                self.run_job(job)
            except Exception as e:  # jamais d'arrêt du service pour une demande
                log("erreur :", job["key"], e)
                self.store.update(job["key"], status="failed", error="Erreur inattendue")


def fetch_cover(url):
    if not url:
        return None
    try:
        with urllib.request.urlopen(url, timeout=30) as r:
            return r.read()
    except Exception as e:
        log("  pochette impossible :", e)
        return None


def tag(path, *, title, artists, album_artist, album, number, total, year, image, source):
    """Étiquettes d'un MP3 (ID3) ou d'un FLAC (Vorbis), anciennes effacées ; `source` : identifiant
    YouTube (lien gardé en commentaire) ou nom de la source (« FLAC · Soulseek »)."""
    comment = f"https://music.youtube.com/watch?v={source}" if VIDEO_ID.match(source or "") else (source or "")
    if path.lower().endswith(".flac"):
        from mutagen.flac import FLAC, Picture

        f = FLAC(path)
        f.delete()
        f.clear_pictures()
        f["title"] = title or ""
        f["artist"] = artists or album_artist
        f["albumartist"] = album_artist
        f["album"] = album or "Singles"
        if number:
            f["tracknumber"] = str(number)
            if total:
                f["tracktotal"] = str(total)
        if year:
            f["date"] = str(year)
        if comment:
            f["comment"] = comment
        if image:
            pic = Picture()
            pic.type, pic.mime, pic.desc, pic.data = 3, "image/jpeg", "Cover", image
            f.add_picture(pic)
        f.save()
        return
    from mutagen.id3 import APIC, COMM, ID3, ID3NoHeaderError, TALB, TDRC, TIT2, TPE1, TPE2, TRCK

    try:
        ID3(path).delete()
    except ID3NoHeaderError:
        pass
    t = ID3()
    t.add(TIT2(encoding=3, text=title or ""))
    t.add(TPE1(encoding=3, text=artists or album_artist))
    t.add(TPE2(encoding=3, text=album_artist))
    t.add(TALB(encoding=3, text=album or "Singles"))
    if number:
        t.add(TRCK(encoding=3, text=f"{number}/{total}" if total else str(number)))
    if year:
        t.add(TDRC(encoding=3, text=str(year)))
    if comment:
        t.add(COMM(encoding=3, lang="fra", desc="source", text=comment))
    if image:
        t.add(APIC(encoding=3, mime="image/jpeg", type=3, desc="Cover", data=image))
    t.save(path, v2_version=3)


# --- branchements réels (LXC 103) ---

def make_download(ytdlp, work):
    def download(video_id, base):
        os.makedirs(work, exist_ok=True)
        out = os.path.join(work, base)
        for f in os.listdir(work):
            if f.startswith(base):
                os.remove(os.path.join(work, f))
        cmd = ["nice", "-n", "10", "ionice", "-c", "3", ytdlp, "-q", "--no-warnings", "--no-playlist",
               "-f", "bestaudio/best", "-x", "--audio-format", "mp3", "--audio-quality", "320K",
               "-o", f"{out}.%(ext)s", f"https://music.youtube.com/watch?v={video_id}"]
        r = subprocess.run(cmd, capture_output=True, text=True, timeout=600)
        if r.returncode != 0 or not os.path.exists(f"{out}.mp3"):
            raise RuntimeError((r.stderr or "yt-dlp a échoué").strip())
        return f"{out}.mp3"
    return download


def make_write(uid):
    """Copie vers le NAS sous l'utilisateur `uid` (le NFS écrase root)."""
    as_uid = ["setpriv", f"--reuid={uid}", f"--regid={uid}", "--clear-groups"] if uid and os.geteuid() == 0 else []

    def write(src, dest):
        os.chmod(src, 0o644)
        subprocess.run(as_uid + ["mkdir", "-p", os.path.dirname(dest)], check=True, timeout=60)
        subprocess.run(as_uid + ["cp", src, dest], check=True, timeout=300)
    return write


def make_discard(uid):
    """Efface un fichier reçu de Soulseek (et son dossier, s'il est vide) sous l'utilisateur `uid`."""
    as_uid = ["setpriv", f"--reuid={uid}", f"--regid={uid}", "--clear-groups"] if uid and os.geteuid() == 0 else []

    def discard(path):
        subprocess.run(as_uid + ["rm", "-f", path], check=True, timeout=60)
        subprocess.run(as_uid + ["rmdir", "--ignore-fail-on-non-empty", os.path.dirname(path)], timeout=60)
    return discard


def make_refresh(plex_url, plex_token, section="5"):
    def refresh(folder):
        if not (plex_url and plex_token):
            return
        url = (f"{plex_url.rstrip('/')}/library/sections/{section}/refresh?path={urllib.parse.quote(folder)}"
               f"&X-Plex-Token={plex_token}")
        try:
            urllib.request.urlopen(url, timeout=30)
        except Exception as e:
            log("Plex : analyse impossible :", e)
    return refresh


def make_handler(service, token):
    class Handler(BaseHTTPRequestHandler):
        server_version = "nomad-music-request"

        def log_message(self, *a):  # journal : seulement les demandes (log())
            pass

        def send(self, status, data):
            body = json.dumps(data, ensure_ascii=False).encode()
            self.send_response(status)
            self.send_header("Content-Type", "application/json; charset=utf-8")
            self.send_header("Content-Length", str(len(body)))
            self.end_headers()
            self.wfile.write(body)

        def authorized(self):
            given = self.headers.get("X-Nomad-Token") or ""
            if token and hmac.compare_digest(given.encode(), token.encode()):
                return True
            self.send(401, {"error": "Jeton invalide"})
            return False

        def do_GET(self):
            url = urllib.parse.urlparse(self.path)
            if url.path == "/health":
                return self.send(200, {"ok": True})
            if not self.authorized():
                return
            if url.path == "/search":
                q = (urllib.parse.parse_qs(url.query).get("q") or [""])[0].strip()[:100]
                if not q:
                    return self.send(200, {"results": []})
                try:
                    return self.send(200, {"results": service.search(q)})
                except Exception as e:
                    log("recherche impossible :", e)
                    return self.send(502, {"error": "YouTube Music ne répond pas"})
            if url.path == "/requests":
                return self.send(200, {"requests": service.listing()})
            one = re.match(r"^/requests/([a-z]+)/([A-Za-z0-9_-]{1,64})$", url.path)
            if one:
                job = service.one(one.group(1), one.group(2))
                return self.send(200, job) if job else self.send(404, {"error": "Demande inconnue"})
            self.send(404, {"error": "Introuvable"})

        def do_POST(self):
            if not self.authorized():
                return
            if urllib.parse.urlparse(self.path).path != "/requests":
                return self.send(404, {"error": "Introuvable"})
            try:
                length = min(int(self.headers.get("Content-Length") or 0), 200_000)
                body = json.loads(self.rfile.read(length) or b"{}")
                job, created = service.request(str(body.get("kind") or ""), str(body.get("id") or ""),
                                               tracks=body.get("tracks"), title=body.get("title"))
            except (ValueError, AttributeError) as e:
                return self.send(400, {"error": str(e) or "Demande invalide"})
            self.send(201 if created else 200, job)

    return Handler


def main():
    token = os.environ.get("MUSIC_REQUEST_TOKEN", "")
    if len(token) < 24:
        raise SystemExit("MUSIC_REQUEST_TOKEN manquant ou trop court (24 caractères au moins)")
    from ytmusicapi import YTMusic

    host, _, port = os.environ.get("MUSIC_REQUEST_LISTEN", "0.0.0.0:5057").rpartition(":")
    work = os.environ.get("MUSIC_REQUEST_WORK", "/var/tmp/music-request")
    uid = int(os.environ.get("WRITE_UID", "1000"))
    # Soulseek : clé de slskd lue dans son fichier (seule cette ligne : il contient aussi le mot de passe)
    slsk_key = os.environ.get("SLSKD_API_KEY") or read_key(os.environ.get("SLSKD_API_KEY_FILE", "/opt/media/slskd.env"), "SLSKD_API_KEY")
    slsk = Soulseek(os.environ.get("SLSKD_URL", "http://localhost:5030"), slsk_key,
                    os.environ.get("SLSKD_DOWNLOADS", "/nas2/downloads/soulseek/complete")) if slsk_key else None
    if slsk and not slsk.ready():
        log("attention : slskd injoignable ou pas connecté à Soulseek (essayé quand même à chaque titre)")
    # Torrents : Lidarr (LIDARR_KEY de /opt/media/secrets.env) ; LIDARR_ENABLED=0 le coupe
    lidarr_key = os.environ.get("LIDARR_KEY")
    lidarr = Lidarr(os.environ.get("LIDARR_URL", "http://localhost:8686"), lidarr_key, os.environ.get("MUSIC_ROOT", "/nas2/Music")) \
        if lidarr_key and os.environ.get("LIDARR_ENABLED", "1") != "0" else None
    service = MusicService(
        ytm=YTMusic(),
        store=Store(os.environ.get("MUSIC_REQUEST_STATE", "/opt/media/jobs/state/music-requests.json")),
        root=os.environ.get("MUSIC_ROOT", "/nas2/Music"),
        download=make_download(os.environ.get("YTDLP", "/opt/media/venv-spotdl/bin/yt-dlp"), work),
        write=make_write(uid),
        discard=make_discard(uid),
        work=work,
        slsk=slsk,
        lidarr=lidarr,
        refresh=make_refresh(os.environ.get("PLEX_URL"), os.environ.get("PLEX_TOKEN")),
        library=PlexLibrary(os.environ["PLEX_URL"], os.environ["PLEX_TOKEN"])
        if os.environ.get("PLEX_URL") and os.environ.get("PLEX_TOKEN") else None,
    )
    try:
        if shutil.disk_usage(service.root).free < 20e9:
            log("attention : moins de 20 Go libres sur", service.root)
    except OSError as e:
        log("attention :", service.root, "inaccessible :", e)
    threading.Thread(target=service.worker, daemon=True).start()
    log(f"demandes de musique sur {host or '0.0.0.0'}:{port}, rangées dans {service.root} ; sources :",
        ", ".join(n for n, on in (("Soulseek", slsk), ("Lidarr", lidarr), ("YouTube Music", True)) if on))
    ThreadingHTTPServer((host or "0.0.0.0", int(port)), make_handler(service, token)).serve_forever()


if __name__ == "__main__":
    main()
