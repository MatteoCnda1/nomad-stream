"""Sources de téléchargement en plus de YouTube Music : Soulseek (slskd) et torrents (Lidarr).

Soulseek d'abord, pour la qualité : FLAC, sinon MP3 d'au moins 256 kb/s. Un fichier n'est retenu
que s'il correspond au titre et à l'artiste (nom du fichier et des dossiers) et dure à ±3 s la
durée attendue ; live, remix, instrumental, accéléré ou ralenti, karaoké et reprise sont écartés,
sauf si c'est ce qu'on demande. Recherche bornée (~20 s), trois personnes essayées au plus,
délai maximum par téléchargement.

Lidarr (torrents, indexeurs c411 : le ratio compte) : albums seulement, par un ajout ciblé de
l'artiste (sans surveillance de ses albums) et de l'album, puis une recherche. Les réglages
généraux de Lidarr ne sont pas touchés.

Aucune dépendance : urllib seulement (comme music_request.py).
"""
import json
import os
import re
import time
import unicodedata
import urllib.error
import urllib.parse
import urllib.request

AUDIO = {"flac", "mp3"}
# Variantes qui ne remplacent jamais l'original (sauf si le titre demandé en est une)
VARIANT = re.compile(
    r"\b(?:live|remix|rmx|instrumental|inst|karaok[eé]|cover|reprise|acapella|a cappella|nightcore|8d|reverb|"
    r"sped up|speed up|speedup|slowed|ralenti|acc[eé]l[eé]r[eé]|extended|bootleg|mashup|tribute|hommage)\b",
    re.I,
)


def norm(s):
    return re.sub(r"[^a-z0-9]", "", unicodedata.normalize("NFKD", s or "").encode("ascii", "ignore").decode().lower())


def words(s):
    return re.sub(r"\s+", " ", re.sub(r"[^a-z0-9]+", " ", unicodedata.normalize("NFKD", s or "").encode("ascii", "ignore").decode().lower())).strip()


def simple_title(s):
    """« Titre (feat. X) - Radio Edit » → « Titre » : ce qu'on cherche dans un nom de fichier."""
    s = re.sub(r"\s*[(\[](?:feat|ft|with|avec)\b[^)\]]*[)\]]", "", s or "", flags=re.I)
    s = re.sub(r"\s+-\s+(?:radio edit|edit|remaster(?:ed)?(?: \d{4})?|\d{4} remaster(?:ed)?|single version|original mix)\s*$", "", s, flags=re.I)
    return re.sub(r"\s*[(\[](?:radio edit|remaster(?:ed)?[^)\]]*|single version)[)\]]", "", s, flags=re.I).strip()


def variants(s):
    return {m.group(0).lower() for m in VARIANT.finditer(s or "")}


def ext_of(path):
    return os.path.splitext(path)[1].lstrip(".").lower()


def quality_of(f):
    """« FLAC », « MP3 320 »… ou None si la qualité ne suffit pas (MP3 < 256 kb/s, autre format)."""
    ext = (f.get("extension") or ext_of(f.get("filename") or "")).lower()
    if ext == "flac":
        return "FLAC"
    if ext == "mp3" and (f.get("bitRate") or 0) >= 256:
        return f"MP3 {f['bitRate']}"
    return None


def parts(filename):
    """Chemin Soulseek (« music\\Jul\\L'ovni\\23 Tchikita.flac ») → (dossiers, nom sans extension)."""
    p = re.split(r"[\\/]", filename or "")
    return p[:-1], os.path.splitext(p[-1])[0]


def file_matches(f, title, artists, duration=None, tolerance=3):
    """Le fichier est-il ce titre ? Titre dans le nom du fichier, un artiste dans le chemin,
    durée à ±tolerance s, et aucune variante (live, remix…) que le titre demandé n'a pas."""
    dirs, stem = parts(f.get("filename"))
    want = words(simple_title(title))
    if not want or f" {want} " not in f" {words(stem)} ":
        return False
    path = words(" ".join(dirs + [stem]))
    if artists and not any(words(a) and f" {words(a)} " in f" {path} " for a in artists):
        return False
    # Variante dans le nom du fichier ou de son dossier (« Live au Vélodrome »)
    if variants(" ".join(dirs[-2:] + [stem])) - variants(title):
        return False
    length = f.get("length")
    if duration:
        return isinstance(length, (int, float)) and abs(length - duration) <= tolerance
    return True


def rank_users(responses):
    """Personnes qui répondent, les plus promptes d'abord (place libre, file courte, débit)."""
    return sorted(responses, key=lambda r: (not r.get("hasFreeUploadSlot"), r.get("queueLength") or 0, -(r.get("uploadSpeed") or 0)))


def pick_files(responses, title, artists, duration, limit=3):
    """Meilleurs fichiers pour un titre : FLAC d'abord, puis MP3 ≥ 256 ; une personne une fois."""
    found = []
    for rank, r in enumerate(rank_users(responses)):
        best = None
        for f in r.get("files") or []:
            q = quality_of(f)
            if q and not f.get("isLocked") and file_matches(f, title, artists, duration):
                score = (q != "FLAC", rank)
                if not best or score < best[0]:
                    best = (score, f, q)
        if best:
            found.append({"username": r["username"], "file": best[1], "quality": best[2], "score": best[0]})
    found.sort(key=lambda c: c["score"])
    return found[:limit]


def pick_folder(responses, tracks, artists):
    """Dossier complet d'un album : chaque titre attendu (title, duration) y a son fichier, tous
    en FLAC ou tous en MP3 ≥ 256. → {username, quality, files: [fichier par titre]} ou None."""
    best = None
    for rank, r in enumerate(rank_users(responses)):
        folders = {}
        for f in r.get("files") or []:
            if quality_of(f) and not f.get("isLocked"):
                folders.setdefault("\\".join(parts(f["filename"])[0]), []).append(f)
        for files in folders.values():
            for fmt in ("FLAC", "MP3"):
                pool = [f for f in files if quality_of(f).startswith(fmt)]
                chosen, used = [], set()
                for t in tracks:
                    m = next((f for f in pool if f["filename"] not in used and file_matches(f, t["title"], [], t.get("duration"))), None)
                    if not m:
                        break
                    used.add(m["filename"])
                    chosen.append(m)
                if len(chosen) == len(tracks):
                    # Un artiste attendu dans le chemin du dossier (ou des fichiers)
                    path = words(" ".join(f["filename"] for f in chosen))
                    if artists and not any(words(a) and f" {words(a)} " in f" {path} " for a in artists):
                        continue
                    score = (fmt != "FLAC", rank)
                    if not best or score < best["score"]:
                        quality = "FLAC" if fmt == "FLAC" else f"MP3 {min(f.get('bitRate') or 0 for f in chosen)}"
                        best = {"username": r["username"], "quality": quality, "files": chosen, "score": score}
                    break
    return best


class SourceError(Exception):
    pass


def http_json(base, key_header, key, path, method="GET", body=None, timeout=30):
    req = urllib.request.Request(
        base + path, method=method, data=json.dumps(body).encode() if body is not None else None,
        headers={key_header: key, "Content-Type": "application/json", "Accept": "application/json"},
    )
    try:
        with urllib.request.urlopen(req, timeout=timeout) as r:
            raw = r.read()
    except urllib.error.HTTPError as e:
        raise SourceError(f"{method} {path.split('?')[0]} : HTTP {e.code}") from None
    except (urllib.error.URLError, OSError) as e:
        raise SourceError(f"{method} {path.split('?')[0]} : {e}") from None
    if not raw:
        return None
    try:
        return json.loads(raw)
    except ValueError:
        return raw.decode(errors="replace")


def read_key(path, name):
    """Une seule ligne NOM=valeur d'un fichier de secrets ; les autres lignes ne sont ni gardées ni affichées."""
    try:
        with open(path) as f:
            for line in f:
                if line.startswith(name + "="):
                    return line.split("=", 1)[1].strip().strip("\"'") or None
    except OSError:
        return None
    return None


class Soulseek:
    """Client de slskd (API v0) : recherche, téléchargement, fichier reçu."""

    OK = re.compile(r"Succeeded", re.I)
    BAD = re.compile(r"Errored|Rejected|TimedOut|Cancelled|Failed|Aborted", re.I)

    def __init__(self, url, key, downloads, search_seconds=20, poll=2.0, sleep=time.sleep, clock=time.time):
        self.base = url.rstrip("/") + "/api/v0"
        self.key = key
        self.downloads = downloads  # dossier où slskd range les fichiers reçus (vu d'ici)
        self.search_seconds = search_seconds
        self.poll = poll
        self.sleep = sleep
        self.clock = clock

    def call(self, path, **kw):
        return http_json(self.base, "X-API-Key", self.key, path, **kw)

    def ready(self):
        try:
            return bool((self.call("/server") or {}).get("isLoggedIn"))
        except SourceError:
            return False

    def search(self, text):
        """Réponses d'une recherche, en search_seconds au plus, puis effacée.
        slskd ne rend les réponses qu'une fois la recherche finie, et son délai compte le
        silence, pas la durée : à l'échéance on l'arrête (PUT) avant de les lire."""
        s = self.call("/searches", method="POST", body={"searchText": text, "searchTimeout": 5000})
        sid = s["id"]
        try:
            deadline = self.clock() + self.search_seconds
            done = False
            while self.clock() < deadline:
                if (self.call(f"/searches/{sid}") or {}).get("isComplete"):
                    done = True
                    break
                self.sleep(self.poll)
            if not done:
                self.call(f"/searches/{sid}", method="PUT")
                for _ in range(5):
                    if (self.call(f"/searches/{sid}") or {}).get("isComplete"):
                        break
                    self.sleep(1)
            return self.call(f"/searches/{sid}/responses") or []
        finally:
            try:
                self.call(f"/searches/{sid}", method="DELETE")
            except SourceError:
                pass

    def download(self, username, files, timeout):
        """Télécharge des fichiers d'une personne ; → {nom distant: chemin local} pour ceux reçus.
        Ceux qui n'arrivent pas dans le délai sont annulés ; tous sont retirés de la liste."""
        user = urllib.parse.quote(username, safe="")
        self.call(f"/transfers/downloads/{user}", method="POST", body=[{"filename": f["filename"], "size": f["size"]} for f in files])
        wanted = {f["filename"]: f for f in files}
        done, failed = {}, set()
        deadline = self.clock() + timeout
        transfers = {}
        while self.clock() < deadline and len(done) + len(failed) < len(wanted):
            self.sleep(self.poll)
            try:
                state = self.call(f"/transfers/downloads/{user}") or {}
            except SourceError:
                continue
            for d in state.get("directories") or []:
                for t in d.get("files") or []:
                    name = t.get("filename")
                    if name not in wanted or name in done or name in failed:
                        continue
                    transfers[name] = t.get("id")
                    st = t.get("state") or ""
                    if self.OK.search(st):
                        local = self.locate(name, wanted[name]["size"])
                        if local:
                            done[name] = local
                        else:
                            failed.add(name)
                    elif self.BAD.search(st):
                        failed.add(name)
        for name, tid in transfers.items():  # annule les retardataires, vide la liste de slskd
            if tid:
                try:
                    self.call(f"/transfers/downloads/{user}/{tid}?remove=true", method="DELETE")
                except SourceError:
                    pass
        return done

    def locate(self, filename, size):
        """Fichier reçu : même nom, même taille, le plus récent (slskd le range dans un sous-dossier)."""
        base = re.split(r"[\\/]", filename)[-1]
        best = None
        for d, _, fs in os.walk(self.downloads):
            for f in fs:
                if f == base or (f.startswith(os.path.splitext(base)[0]) and f.endswith(os.path.splitext(base)[1])):
                    p = os.path.join(d, f)
                    try:
                        st = os.stat(p)
                    except OSError:
                        continue
                    if st.st_size == size and (not best or st.st_mtime > best[0]):
                        best = (st.st_mtime, p)
        return best[1] if best else None


class Lidarr:
    """Ajouts ciblés dans Lidarr pour un album demandé : artiste (sans surveiller ses albums) et
    album, puis recherche. État : fichiers importés, téléchargement en cours."""

    def __init__(self, url, key, root, sleep=time.sleep, clock=time.time, wait_albums=90, wait_search=180):
        self.base = url.rstrip("/") + "/api/v1"
        self.key = key
        self.root = root
        self.sleep = sleep
        self.clock = clock
        self.wait_albums = wait_albums
        self.wait_search = wait_search

    def call(self, path, **kw):
        return http_json(self.base, "X-Api-Key", self.key, path, **kw)

    def artist(self, name, path):
        """Artiste déjà dans Lidarr, sinon ajouté (dossier `path` : le nom que Plex connaît)."""
        for a in self.call("/artist") or []:
            if norm(a.get("artistName")) == norm(name):
                return a
        found = [a for a in self.call("/artist/lookup?term=" + urllib.parse.quote(name)) or [] if norm(a.get("artistName")) == norm(name)]
        if not found:
            return None
        roots = self.call("/rootfolder") or []
        root = next((r for r in roots if r.get("path") == self.root), roots[0] if roots else {})
        body = dict(found[0])
        body.update(
            qualityProfileId=root.get("defaultQualityProfileId") or 1,
            metadataProfileId=root.get("defaultMetadataProfileId") or 1,
            rootFolderPath=root.get("path") or self.root,
            path=path,
            monitored=True,
            monitorNewItems="none",
            addOptions={"monitor": "none", "searchForMissingAlbums": False},
        )
        return self.call("/artist", method="POST", body=body)

    def find_album(self, artist_id, title):
        want = norm(re.sub(r"\s*[(\[].*?[)\]]", "", title)) or norm(title)
        deadline = self.clock() + self.wait_albums
        while True:
            albums = self.call(f"/album?artistId={artist_id}") or []
            exact = [a for a in albums if norm(re.sub(r"\s*[(\[].*?[)\]]", "", a.get("title") or "")) == want]
            if exact:
                return sorted(exact, key=lambda a: a.get("albumType") != "Album")[0]
            if albums or self.clock() >= deadline:  # albums lus : celui-ci n'y est pas
                return None
            self.sleep(5)  # artiste tout juste ajouté : ses albums arrivent

    def start(self, artist_name, artist_path, album_title):
        """Album demandé à Lidarr ; → {albumId, artistId} si un téléchargement est parti (ou si
        l'album est déjà là), None sinon (l'album est alors à nouveau non surveillé)."""
        a = self.artist(artist_name, artist_path)
        if not a or not a.get("id"):
            return None
        album = self.find_album(a["id"], album_title)
        if not album:
            return None
        aid = album["id"]
        self.call("/album/monitor", method="PUT", body={"albumIds": [aid], "monitored": True})
        cmd = self.call("/command", method="POST", body={"name": "AlbumSearch", "albumIds": [aid]})
        deadline = self.clock() + self.wait_search
        while cmd and cmd.get("id") and self.clock() < deadline:
            cmd = self.call(f"/command/{cmd['id']}") or {}
            if cmd.get("status") in ("completed", "failed", "aborted", "cancelled"):
                break
            self.sleep(5)
        state = self.state(aid)
        if state["queued"] or state["tracks"]:
            return {"albumId": aid, "artistId": a["id"]}
        self.call("/album/monitor", method="PUT", body={"albumIds": [aid], "monitored": False})
        return None

    def state(self, album_id):
        """{complete, queued, tracks: [{title, path, quality}]} pour les titres déjà importés."""
        album = self.call(f"/album/{album_id}") or {}
        stats = album.get("statistics") or {}
        queue = self.call(f"/queue/details?albumIds={album_id}") or []
        files = {f["id"]: f for f in self.call(f"/trackfile?albumId={album_id}") or []}
        tracks = []
        for t in self.call(f"/track?albumId={album_id}") or []:
            f = files.get(t.get("trackFileId"))
            if t.get("hasFile") and f:
                q = ((f.get("quality") or {}).get("quality") or {}).get("name") or ext_of(f.get("path") or "").upper()
                tracks.append({"title": t.get("title"), "path": f.get("path"), "quality": q.replace("-", " ")})
        total = stats.get("trackCount") or 0
        return {"complete": bool(total) and (stats.get("trackFileCount") or 0) >= total, "queued": bool(queue), "tracks": tracks}

    def give_up(self, album_id):
        try:
            self.call("/album/monitor", method="PUT", body={"albumIds": [album_id], "monitored": False})
        except SourceError:
            pass
