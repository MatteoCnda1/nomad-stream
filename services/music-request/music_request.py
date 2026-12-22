#!/opt/media/venv-spotdl/bin/python3
"""Demandes de musique de Nomad (page « Demander », onglet Musique). Tourne dans le LXC 103.

Recherche sur YouTube Music (albums, singles, EP et titres) et téléchargement à la demande : MP3
320k par yt-dlp, tags et pochette posés avec mutagen, comme goofy_grab.py et ytm_artist_top.py.
Rangement : <MUSIC_ROOT>/<Artiste>/<Album>/<NN> - <Titre>.mp3 (MUSIC_ROOT = /nas2/Music, qui fait
partie de la bibliothèque Musique de Plex), puis analyse Plex du seul dossier ajouté.

Pourquoi pas Spotify ni spotDL : l'API de Spotify répond 403 (« Active premium subscription
required for the owner of the app ») depuis début décembre 2026. Pourquoi pas Lidarr : en pause,
peu de singles en torrent, et l'import échoue sur les sorties françaises.

Une seule demande téléchargée à la fois, dans l'ordre d'arrivée ; une relance reprend là où elle
s'était arrêtée (titres déjà présents sautés). État des demandes : MUSIC_REQUEST_STATE (JSON).

API (en-tête X-Nomad-Token obligatoire, même jeton que MUSIC_REQUEST_TOKEN de Nomad) :
  GET  /health
  GET  /search?q=…           {"results": [{kind, id, title, artist, year, album, cover, request}]}
  GET  /requests             {"requests": [...]} (les 100 plus récentes)
  POST /requests {kind, id}  kind : album | single | ep | song ; 201 (nouvelle) ou 200 (déjà là)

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

ALBUM_ID = re.compile(r"^MPREb_[A-Za-z0-9_-]{5,40}$")
VIDEO_ID = re.compile(r"^[A-Za-z0-9_-]{11}$")
KINDS = {"album", "single", "ep", "song"}
MAX_LISTED = 100
BLOCKED = re.compile(r"not a bot|confirm you|cookies|HTTP Error 429|rate.?limit", re.I)


def log(*a):
    print(time.strftime("%F %T"), *a, flush=True)


def norm(s):
    return re.sub(r"[^a-z0-9]", "", unicodedata.normalize("NFKD", s or "").encode("ascii", "ignore").decode().lower())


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


def request_key(kind, id_):
    return f"{'song' if kind == 'song' else 'album'}:{id_}"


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
        # Arrêt pendant un téléchargement : la demande repart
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

    def recent(self):
        with self.lock:
            return sorted((dict(j) for j in self.jobs.values()), key=lambda j: -j["created"])[:MAX_LISTED]


def public(job):
    """Ce que Nomad voit d'une demande."""
    if not job:
        return None
    keep = ("kind", "id", "title", "artist", "status", "error", "tracksDone", "tracksTotal", "created", "updated")
    return {k: job.get(k) for k in keep}


class MusicService:
    def __init__(self, ytm, store, root, download, write, refresh, pause=2.0):
        self.ytm = ytm  # ytmusicapi.YTMusic (ou un faux, en test)
        self.store = store
        self.root = root
        self.download = download  # (videoId, base) -> chemin du MP3, ou exception
        self.write = write  # (source, destination) : copie avec le bon propriétaire
        self.refresh = refresh  # (dossier) : analyse Plex
        self.pause = pause
        self.wake = threading.Event()

    # --- recherche ---
    def search(self, q):
        results = []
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
        # Les sorties de l'artiste cherché d'abord (YouTube Music mêle hommages, reprises et
        # berceuses à la discographie), chacune dans l'ordre de YouTube Music, titres à la fin
        nq = norm(q)
        own = lambda r: bool(norm(r["artist"].split(" & ")[0])) and norm(r["artist"].split(" & ")[0]) in nq
        results.sort(key=lambda r: (r["kind"] == "song", not own(r)))
        for r in results:
            r["request"] = public(self.store.get(request_key(r["kind"], r["id"])))
        return results

    # --- demandes ---
    def request(self, kind, id_):
        if kind not in KINDS:
            raise ValueError("kind invalide (album, single, ep ou song)")
        if not (VIDEO_ID if kind == "song" else ALBUM_ID).match(id_ or ""):
            raise ValueError("identifiant invalide")
        key = request_key(kind, id_)
        existing = self.store.get(key)
        if existing and existing["status"] != "failed":
            return public(existing), False
        now = time.time()
        job = self.store.add(key, {
            "key": key, "kind": kind, "id": id_, "title": None, "artist": None, "status": "queued",
            "error": None, "tracksDone": 0, "tracksTotal": None, "created": now, "updated": now,
        })
        log("demande :", key)
        self.wake.set()
        return public(job), True

    def listing(self):
        return [public(j) for j in self.store.recent()]

    # --- téléchargement ---
    def plan(self, job):
        """(artiste de l'album, album, année, pochette, [(numéro, videoId, titre, artistes)])."""
        if job["kind"] == "song":
            w = self.ytm.get_watch_playlist(job["id"], limit=1)["tracks"][0]
            album = w.get("album") or {}
            if album.get("id") and ALBUM_ID.match(album["id"]):
                a = self.ytm.get_album(album["id"])
                for n, t in enumerate(a.get("tracks") or [], 1):
                    if t.get("videoId") == job["id"] or norm(t.get("title")) == norm(w.get("title")):
                        return (artists_of(a)[0] if artists_of(a) else "Inconnu", a.get("title") or album.get("name"),
                                a.get("year"), cover_url(a.get("thumbnails")),
                                [(t.get("trackNumber") or n, job["id"], t.get("title") or w.get("title"), artists_of(t) or artists_of(a))])
            arts = artists_of(w) or ["Inconnu"]
            return arts[0], album.get("name") or "Singles", w.get("year"), cover_url(w.get("thumbnail")), [(None, job["id"], w.get("title"), arts)]
        a = self.ytm.get_album(job["id"])
        arts = artists_of(a) or ["Inconnu"]
        tracks = [
            (t.get("trackNumber") or n, t["videoId"], t.get("title"), artists_of(t) or arts)
            for n, t in enumerate(a.get("tracks") or [], 1)
            if t.get("videoId") and t.get("isAvailable", True) is not False
        ]
        return arts[0], a.get("title"), a.get("year"), cover_url(a.get("thumbnails")), tracks

    def run_job(self, job):
        key = job["key"]
        try:
            album_artist, album, year, cover, tracks = self.plan(job)
        except Exception as e:
            log("introuvable :", key, e)
            return self.store.update(key, status="failed", error="Introuvable sur YouTube Music")
        if not tracks:
            return self.store.update(key, status="failed", error="Aucun titre disponible")
        folder = os.path.join(self.root, safe(album_artist), safe(album or "Singles"))
        self.store.update(key, status="downloading", title=album if job["kind"] != "song" else tracks[0][2],
                          artist=album_artist, tracksTotal=len(tracks), tracksDone=0, error=None)
        image = fetch_cover(cover)
        done, failed = 0, 0
        for number, video_id, title, track_artists in tracks:
            name = f"{int(number):02d} - {safe(title)}.mp3" if number else f"{safe(title)}.mp3"
            dest = os.path.join(folder, name)
            if not os.path.exists(dest):
                try:
                    mp3 = self.download(video_id, video_id)
                    tag(mp3, title=title, artists=" & ".join(track_artists[:3]), album_artist=album_artist, album=album,
                        number=number, total=len(tracks) if job["kind"] != "song" else None, year=year, image=image,
                        source=video_id)
                    self.write(mp3, dest)
                    os.remove(mp3)
                except Exception as e:
                    failed += 1
                    log("  échec", title, "|", str(e)[-200:])
                    if BLOCKED.search(str(e)):
                        return self.store.update(key, status="failed", tracksDone=done,
                                                 error="YouTube refuse les téléchargements pour l'instant, réessayez plus tard")
                    continue
                time.sleep(self.pause)
            done += 1
            self.store.update(key, tracksDone=done)
        if done == 0:
            return self.store.update(key, status="failed", error="Aucun titre n'a pu être téléchargé")
        self.refresh(folder)
        log("fini :", key, f"{done}/{len(tracks)}", folder)
        return self.store.update(key, status="done", error=f"{failed} titre(s) introuvable(s)" if failed else None)

    def worker(self):
        while True:
            job = self.store.next_queued()
            if not job:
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
    t.add(COMM(encoding=3, lang="fra", desc="source", text=f"https://music.youtube.com/watch?v={source}"))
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
            self.send(404, {"error": "Introuvable"})

        def do_POST(self):
            if not self.authorized():
                return
            if urllib.parse.urlparse(self.path).path != "/requests":
                return self.send(404, {"error": "Introuvable"})
            try:
                length = min(int(self.headers.get("Content-Length") or 0), 10_000)
                body = json.loads(self.rfile.read(length) or b"{}")
                job, created = service.request(str(body.get("kind") or ""), str(body.get("id") or ""))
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
    service = MusicService(
        ytm=YTMusic(),
        store=Store(os.environ.get("MUSIC_REQUEST_STATE", "/opt/media/jobs/state/music-requests.json")),
        root=os.environ.get("MUSIC_ROOT", "/nas2/Music"),
        download=make_download(os.environ.get("YTDLP", "/opt/media/venv-spotdl/bin/yt-dlp"), work),
        write=make_write(int(os.environ.get("WRITE_UID", "1000"))),
        refresh=make_refresh(os.environ.get("PLEX_URL"), os.environ.get("PLEX_TOKEN")),
    )
    try:
        if shutil.disk_usage(service.root).free < 20e9:
            log("attention : moins de 20 Go libres sur", service.root)
    except OSError as e:
        log("attention :", service.root, "inaccessible :", e)
    threading.Thread(target=service.worker, daemon=True).start()
    log(f"demandes de musique sur {host or '0.0.0.0'}:{port}, rangées dans {service.root}")
    ThreadingHTTPServer((host or "0.0.0.0", int(port)), make_handler(service, token)).serve_forever()


if __name__ == "__main__":
    main()
