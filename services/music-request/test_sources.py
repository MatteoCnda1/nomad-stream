"""Sources Soulseek et Lidarr : choix des fichiers, clients HTTP (faux slskd, faux Lidarr) et
replis d'une source à l'autre dans le service (faux Soulseek, faux Lidarr, faux YouTube Music).
Lancer : python3 -m unittest discover -s services/music-request (aucune dépendance)."""
import json
import os
import shutil
import tempfile
import threading
import unittest
import urllib.parse
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

import music_request as mr
import sources as src
from test_music_request import ALBUM, SONG, Base, LOT_TRACKS

f = lambda name, size=1000, bitRate=None, length=200, ext=None: {
    "filename": name, "size": size, "bitRate": bitRate, "length": length, "extension": ext if ext is not None else name.rsplit(".", 1)[-1],
    "isLocked": False}


class MatchTest(unittest.TestCase):
    def test_titre_artiste_duree(self):
        ok = f("music\\Jul\\L'ovni (2016)\\23 - Tchikita.flac", length=194)
        self.assertTrue(src.file_matches(ok, "Tchikita", ["JUL"], 195))
        self.assertFalse(src.file_matches(ok, "Tchikita", ["JUL"], 199), "durée à ±3 s")
        self.assertFalse(src.file_matches(ok, "Tchikita", ["Naps"], 194), "artiste dans le chemin")
        self.assertFalse(src.file_matches(ok, "Tchiki", ["JUL"], 194), "mot entier du titre")
        self.assertTrue(src.file_matches(f("x\\Jul - Tchikita (feat. X).mp3", length=194), "Tchikita (feat. X)", ["Jul"], 194))

    def test_variantes_ecartees_sauf_si_demandees(self):
        live = f("music\\Jul\\Live au Vélodrome (2022)\\27 - Tchikita.mp3", bitRate=320, length=194)
        self.assertFalse(src.file_matches(live, "Tchikita", ["Jul"], 194), "dossier live")
        for name in ["Tchikita (Sped Up)", "Tchikita (slowed + reverb)", "Tchikita (Karaoke)", "Tchikita (Remix)",
                     "Tchikita (Instrumental)", "Tchikita (Extended by DJ)", "Tchikita (Cover)"]:
            self.assertFalse(src.file_matches(f(f"Jul\\{name}.mp3", length=194), "Tchikita", ["Jul"], 194), name)
        self.assertTrue(src.file_matches(f("Jul\\Tchikita (Remix).mp3", length=194), "Tchikita (Remix)", ["Jul"], 194))

    def test_qualite(self):
        self.assertEqual(src.quality_of(f("a.flac")), "FLAC")
        self.assertEqual(src.quality_of(f("a.mp3", bitRate=320)), "MP3 320")
        self.assertIsNone(src.quality_of(f("a.mp3", bitRate=192)))
        self.assertIsNone(src.quality_of(f("a.m4a", bitRate=320)))
        self.assertEqual(src.simple_title("Bella (feat. Vitaa) - Radio Edit"), "Bella")

    def test_flac_d_abord_une_personne_une_fois(self):
        responses = [
            {"username": "lent", "hasFreeUploadSlot": False, "queueLength": 50, "files": [f("Jul\\Tchikita.flac", length=194)]},
            {"username": "mp3", "hasFreeUploadSlot": True, "queueLength": 0, "files": [f("Jul\\Tchikita.mp3", bitRate=320, length=194)]},
            {"username": "rapide", "hasFreeUploadSlot": True, "queueLength": 0, "uploadSpeed": 9,
             "files": [f("Jul\\Tchikita.mp3", bitRate=320, length=194), f("Jul\\Tchikita.flac", length=194)]},
            {"username": "faible", "hasFreeUploadSlot": True, "files": [f("Jul\\Tchikita.mp3", bitRate=128, length=194)]},
        ]
        got = src.pick_files(responses, "Tchikita", ["Jul"], 194)
        self.assertEqual([(c["username"], c["quality"]) for c in got], [("rapide", "FLAC"), ("lent", "FLAC"), ("mp3", "MP3 320")])

    def test_dossier_complet_seulement(self):
        tracks = [{"title": "J'oublie tout", "duration": 200}, {"title": "Sors / Rentre", "duration": 210}]
        full = [f("m\\JUL\\Dans ma paranoia\\01 J'oublie tout.flac", length=200), f("m\\JUL\\Dans ma paranoia\\02 Sors Rentre.flac", length=211),
                f("m\\JUL\\Dans ma paranoia\\cover.jpg", ext="jpg")]
        half = [f("m\\JUL\\Dans ma paranoia\\01 J'oublie tout.flac", length=200)]
        mp3 = [f("JUL - Dans ma paranoia\\01 J'oublie tout.mp3", bitRate=320, length=200), f("JUL - Dans ma paranoia\\02 Sors - Rentre.mp3", bitRate=256, length=210)]
        best = src.pick_folder([{"username": "a", "files": half}, {"username": "b", "files": mp3}, {"username": "c", "files": full}], tracks, ["JUL"])
        self.assertEqual((best["username"], best["quality"], len(best["files"])), ("c", "FLAC", 2))
        best = src.pick_folder([{"username": "b", "files": mp3}], tracks, ["JUL"])
        self.assertEqual(best["quality"], "MP3 256")
        self.assertIsNone(src.pick_folder([{"username": "a", "files": half}], tracks, ["JUL"]))
        self.assertIsNone(src.pick_folder([{"username": "b", "files": mp3}], tracks, ["Naps"]), "autre artiste")


# --- faux slskd et faux Lidarr (HTTP) ---

def serve(handler):
    server = ThreadingHTTPServer(("127.0.0.1", 0), handler)
    threading.Thread(target=server.serve_forever, daemon=True).start()
    return server, f"http://127.0.0.1:{server.server_address[1]}"


class JsonHandler(BaseHTTPRequestHandler):
    def log_message(self, *a):
        pass

    def body(self):
        n = int(self.headers.get("Content-Length") or 0)
        return json.loads(self.rfile.read(n) or b"null")

    def send(self, status, data=None):
        raw = json.dumps(data).encode() if data is not None else b""
        self.send_response(status)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(raw)))
        self.end_headers()
        self.wfile.write(raw)


class SoulseekClientTest(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        downloads = self.tmp.name
        calls = self.calls = []
        state = self.state = {"polls": 0, "fail": set()}

        class Slskd(JsonHandler):
            def handle_any(self, method):
                calls.append((method, urllib.parse.unquote(self.path)))
                if self.headers.get("X-API-Key") != "cle":
                    return self.send(401)
                p = urllib.parse.unquote(urllib.parse.urlparse(self.path).path)
                if p == "/api/v0/searches" and method == "POST":
                    state["search"] = self.body()
                    return self.send(200, {"id": "s1"})
                if p == "/api/v0/searches/s1":
                    if method == "DELETE":
                        return self.send(204)
                    if method == "PUT":
                        state["stopped"] = True
                        return self.send(200)
                    state["polls"] += 1
                    done = state.get("stopped") or state["polls"] >= state.get("until", 2)
                    return self.send(200, {"isComplete": bool(done)})
                if p == "/api/v0/searches/s1/responses":
                    if not (state.get("stopped") or state["polls"] >= state.get("until", 2)):
                        return self.send(200, [])  # comme slskd : rien avant la fin
                    return self.send(200, [{"username": "a b", "files": [f("Jul\\Tchikita.flac", size=5)]}])
                if p == "/api/v0/transfers/downloads/a b" and method == "POST":
                    state["queued"] = self.body()
                    return self.send(201, {"enqueued": [], "failed": []})
                if p == "/api/v0/transfers/downloads/a b":
                    files = []
                    for i, q in enumerate(state["queued"]):
                        name = q["filename"]
                        ok = name not in state["fail"]
                        if ok:  # slskd range le fichier sous le nom du dossier distant
                            os.makedirs(os.path.join(downloads, "Jul"), exist_ok=True)
                            with open(os.path.join(downloads, "Jul", name.split("\\")[-1]), "wb") as out:
                                out.write(b"x" * q["size"])
                        files.append({"id": f"t{i}", "filename": name, "state": "Completed, Succeeded" if ok else "Queued, Remotely"})
                    return self.send(200, {"username": "a b", "directories": [{"directory": "Jul", "files": files}]})
                if p.startswith("/api/v0/transfers/downloads/a b/") and method == "DELETE":
                    return self.send(204)
                self.send(404)

            def do_GET(self):
                self.handle_any("GET")

            def do_POST(self):
                self.handle_any("POST")

            def do_DELETE(self):
                self.handle_any("DELETE")

            def do_PUT(self):
                self.handle_any("PUT")

        self.server, url = serve(Slskd)
        clock = [0.0]
        self.client = src.Soulseek(url, "cle", downloads, search_seconds=20, poll=0,
                                   sleep=lambda s: clock.__setitem__(0, clock[0] + 1), clock=lambda: clock[0])

    def tearDown(self):
        self.server.shutdown()
        self.server.server_close()
        self.tmp.cleanup()

    def test_recherche_bornee_puis_effacee(self):
        res = self.client.search("Jul Tchikita")
        self.assertEqual(res[0]["username"], "a b")
        self.assertEqual(self.state["search"]["searchText"], "Jul Tchikita")
        self.assertIn(("DELETE", "/api/v0/searches/s1"), self.calls)
        self.assertNotIn(("PUT", "/api/v0/searches/s1"), self.calls)

    def test_recherche_arretee_a_l_echeance(self):
        self.state["until"] = 999  # des réponses arrivent sans fin : on arrête à 20 s
        res = self.client.search("Jul Tchikita")
        self.assertEqual(res[0]["username"], "a b")
        self.assertIn(("PUT", "/api/v0/searches/s1"), self.calls)
        self.assertIn(("DELETE", "/api/v0/searches/s1"), self.calls)

    def test_telechargement_recu_et_retrouve(self):
        got = self.client.download("a b", [f("music\\Jul\\Tchikita.flac", size=5)], timeout=30)
        self.assertEqual(got, {"music\\Jul\\Tchikita.flac": os.path.join(self.tmp.name, "Jul", "Tchikita.flac")})

    def test_delai_depasse_annule(self):
        self.state["fail"].add("music\\Jul\\Lent.flac")
        got = self.client.download("a b", [f("music\\Jul\\Lent.flac", size=5)], timeout=5)
        self.assertEqual(got, {})
        self.assertIn(("DELETE", "/api/v0/transfers/downloads/a b/t0?remove=true"), self.calls)


class LidarrClientTest(unittest.TestCase):
    def setUp(self):
        calls = self.calls = []
        st = self.st = {"artists": [], "albums": [], "queue": [], "monitored": None, "files": False}

        class Fake(JsonHandler):
            def handle_any(self, method):
                p = urllib.parse.urlparse(self.path)
                q = urllib.parse.parse_qs(p.query)
                body = self.body() if method in ("POST", "PUT") else None
                calls.append((method, p.path, body))
                if self.headers.get("X-Api-Key") != "cle":
                    return self.send(401)
                route = p.path.replace("/api/v1", "")
                if route == "/artist" and method == "GET":
                    return self.send(200, st["artists"])
                if route == "/artist/lookup":
                    return self.send(200, [{"artistName": "GIMS", "foreignArtistId": "mb-gims"}, {"artistName": "Gims Tribute"}])
                if route == "/rootfolder":
                    return self.send(200, [{"path": "/data/Music", "defaultQualityProfileId": 1, "defaultMetadataProfileId": 1},
                                           {"path": "/nas2/Music", "defaultQualityProfileId": 2, "defaultMetadataProfileId": 1}])
                if route == "/artist" and method == "POST":
                    st["artists"].append(dict(body, id=7))
                    st["albums"] = [{"id": 70, "title": "Subliminal (La face cachée)", "albumType": "Album"},
                                    {"id": 71, "title": "Ceinture noire", "albumType": "Album"}]
                    return self.send(201, dict(body, id=7))
                if route == "/album" and q.get("artistId") == ["7"]:
                    return self.send(200, st["albums"])
                if route == "/album/monitor":
                    st["monitored"] = body
                    return self.send(202, [])
                if route == "/command" and method == "POST":
                    return self.send(201, {"id": 5, "status": "queued"})
                if route == "/command/5":
                    return self.send(200, {"id": 5, "status": "completed"})
                if route == "/queue/details":
                    return self.send(200, st["queue"])
                if route == "/album/71":
                    return self.send(200, {"statistics": {"trackCount": 2, "trackFileCount": 2 if st["files"] else 0}})
                if route == "/trackfile":
                    return self.send(200, [{"id": 1, "path": "/nas2/Music/Maitre Gims/Ceinture noire (2015)/01 Bella.flac",
                                            "quality": {"quality": {"name": "FLAC"}}}] if st["files"] else [])
                if route == "/track":
                    return self.send(200, [{"title": "Bella", "hasFile": st["files"], "trackFileId": 1 if st["files"] else 0},
                                           {"title": "Autre", "hasFile": False, "trackFileId": 0}])
                self.send(404)

            def do_GET(self):
                self.handle_any("GET")

            def do_POST(self):
                self.handle_any("POST")

            def do_PUT(self):
                self.handle_any("PUT")

        self.server, url = serve(Fake)
        self.lidarr = src.Lidarr(url, "cle", "/nas2/Music", sleep=lambda s: None)

    def tearDown(self):
        self.server.shutdown()
        self.server.server_close()

    def test_ajout_cible_puis_recherche(self):
        self.st["queue"] = [{"id": 1}]
        started = self.lidarr.start("GIMS", "/nas2/Music/Maitre Gims", "Ceinture noire")
        self.assertEqual(started, {"albumId": 71, "artistId": 7})
        added = next(b for m, p, b in self.calls if m == "POST" and p.endswith("/artist"))
        self.assertEqual((added["path"], added["rootFolderPath"], added["qualityProfileId"]), ("/nas2/Music/Maitre Gims", "/nas2/Music", 2),
                         "dossier au nom que Plex connaît")
        self.assertEqual((added["monitorNewItems"], added["addOptions"]), ("none", {"monitor": "none", "searchForMissingAlbums": False}),
                         "aucun autre album surveillé")
        self.assertEqual(self.st["monitored"], {"albumIds": [71], "monitored": True})
        self.assertIn(("POST", "/api/v1/command", {"name": "AlbumSearch", "albumIds": [71]}), self.calls)
        self.assertFalse(any(p.startswith("/api/v1/config") or p.endswith("/indexer") for m, p, b in self.calls if m != "GET"),
                         "réglages généraux jamais touchés")

    def test_aucune_sortie_trouvee_album_plus_surveille(self):
        self.assertIsNone(self.lidarr.start("GIMS", "/nas2/Music/Maitre Gims", "Ceinture noire"))
        self.assertEqual(self.st["monitored"], {"albumIds": [71], "monitored": False})

    def test_etat_des_pistes_importees(self):
        self.st["files"] = True
        state = self.lidarr.state(71)
        self.assertEqual(state, {"complete": True, "queued": False, "tracks": [
            {"title": "Bella", "path": "/nas2/Music/Maitre Gims/Ceinture noire (2015)/01 Bella.flac", "quality": "FLAC"}]})


# --- replis dans le service ---

class FakeSoulseek:
    """Soulseek : réponses par mot-clé de recherche ; les fichiers « reçus » sont écrits dans un
    dossier de téléchargement ; `refuse` : personnes qui n'envoient rien."""

    def __init__(self, downloads):
        self.downloads = downloads
        self.responses = {}
        self.refuse = set()
        self.searches, self.downloaded = [], []

    def search(self, text):
        self.searches.append(text)
        return next((r for k, r in self.responses.items() if k.lower() in text.lower()), [])

    def download(self, username, files, timeout):
        out = {}
        for fi in files:
            self.downloaded.append((username, fi["filename"]))
            if username in self.refuse:
                continue
            path = os.path.join(self.downloads, fi["filename"].split("\\")[-1])
            with open(path, "wb") as fh:
                fh.write(b"AUDIO")
            out[fi["filename"]] = path
        return out


class FakeLidarr:
    def __init__(self):
        self.started, self.gave_up = [], []
        self.result = None
        self.st = {"complete": False, "queued": True, "tracks": []}

    def start(self, artist, path, album):
        self.started.append((artist, path, album))
        return self.result

    def state(self, album_id):
        return self.st

    def give_up(self, album_id):
        self.gave_up.append(album_id)


class FallbackTest(Base):
    def setUp(self):
        super().setUp()
        self.dl = os.path.join(self.tmp.name, "soulseek")
        os.makedirs(self.dl)
        self.slsk = FakeSoulseek(self.dl)
        self.discarded = []
        self.svc.slsk = self.slsk
        self.svc.work = self.work
        self.svc.discard = lambda p: (self.discarded.append(p), os.remove(p))
        # Durées des pistes de l'album (Soulseek les compare)
        for t, d in zip(self.svc.ytm.albums[ALBUM]["tracks"], (200, 210, 0)):
            t["duration_seconds"] = d

    def run_one(self, kind, id_):
        self.svc.request(kind, id_)
        return self.svc.run_job(self.store.next_queued())

    def test_titre_en_flac_depuis_soulseek(self):
        self.slsk.responses["oublie"] = [
            {"username": "live", "hasFreeUploadSlot": True, "files": [f("JUL\\Live\\J'oublie tout (Live).flac", length=200)]},
            {"username": "bon", "hasFreeUploadSlot": True, "files": [f("JUL\\Dans ma paranoia\\01 J'oublie tout.flac", length=201)]},
        ]
        done = self.run_one("song", SONG)
        self.assertEqual(done["status"], "done")
        self.assertEqual(self.files(), ["JUL/Dans ma paranoïa/01 - J'oublie tout.flac"])
        self.assertEqual(self.downloaded, [], "YouTube pas sollicité")
        self.assertEqual(self.slsk.downloaded, [("bon", "JUL\\Dans ma paranoia\\01 J'oublie tout.flac")])
        self.assertEqual(len(self.discarded), 1, "le fichier reçu quitte le dossier de téléchargement")
        self.assertEqual(os.listdir(self.dl), [])
        self.assertEqual(mr.public(done)["sources"], {"FLAC · Soulseek": 1})
        self.assertEqual((self.tags[0]["album_artist"], self.tags[0]["source"]), ("JUL", "FLAC · Soulseek"))

    def test_personne_suivante_puis_youtube(self):
        self.slsk.responses["oublie"] = [
            {"username": "muet", "hasFreeUploadSlot": True, "files": [f("JUL\\J'oublie tout.flac", length=200)]},
            {"username": "mp3", "hasFreeUploadSlot": False, "files": [f("JUL\\J'oublie tout.mp3", bitRate=320, length=199)]},
        ]
        self.slsk.refuse = {"muet"}
        done = self.run_one("song", SONG)
        self.assertEqual(self.files(), ["JUL/Dans ma paranoïa/01 - J'oublie tout.mp3"])
        self.assertEqual([u for u, _ in self.slsk.downloaded], ["muet", "mp3"])
        self.assertEqual(mr.public(done)["sources"], {"MP3 · Soulseek": 1})
        # Rien de bon sur Soulseek (durée fausse) : YouTube Music
        self.slsk.responses["oublie"] = [{"username": "x", "files": [f("JUL\\J'oublie tout.flac", length=240)]}]
        shutil.rmtree(self.root)
        done = self.run_one("album", ALBUM)
        self.assertEqual(self.downloaded, [SONG, "bbbbbbbbbbb"])
        self.assertEqual(mr.public(done)["sources"], {"MP3 · YouTube": 2})

    def test_album_dossier_complet(self):
        self.slsk.responses["paranoïa"] = [{"username": "c", "hasFreeUploadSlot": True, "files": [
            f("m\\JUL\\Dans ma paranoia\\01 J'oublie tout.flac", length=200), f("m\\JUL\\Dans ma paranoia\\02 Sors Rentre.flac", length=210)]}]
        done = self.run_one("album", ALBUM)
        self.assertEqual((done["status"], done["tracksDone"]), ("done", 2))
        self.assertEqual(self.files(), ["JUL/Dans ma paranoïa/01 - J'oublie tout.flac", "JUL/Dans ma paranoïa/02 - Sors - Rentre.flac"])
        self.assertEqual(self.downloaded, [])
        self.assertEqual([t["number"] for t in self.tags], [1, 2])
        self.assertEqual(self.refreshed, [os.path.join(self.root, "JUL", "Dans ma paranoïa")])

    def test_album_incomplet_complete_piste_par_piste(self):
        # Dossier à moitié : pas pris en bloc ; la 1re piste vient de Soulseek, la 2e de YouTube
        self.slsk.responses["paranoïa"] = [{"username": "c", "files": [f("m\\JUL\\Dans ma paranoia\\01 J'oublie tout.flac", length=200)]}]
        self.slsk.responses["oublie"] = self.slsk.responses["paranoïa"]
        done = self.run_one("album", ALBUM)
        self.assertEqual(self.files(), ["JUL/Dans ma paranoïa/01 - J'oublie tout.flac", "JUL/Dans ma paranoïa/02 - Sors - Rentre.mp3"])
        self.assertEqual(mr.public(done)["sources"], {"FLAC · Soulseek": 1, "MP3 · YouTube": 1})
        self.assertEqual([i["source"] for i in self.svc.one("album", ALBUM)["items"]], ["FLAC · Soulseek", "MP3 · YouTube"])

    def test_album_par_lidarr_puis_complete(self):
        lidarr = self.svc.lidarr = FakeLidarr()
        lidarr.result = {"albumId": 71, "artistId": 7}
        waiting = self.run_one("album", ALBUM)
        self.assertEqual(waiting["status"], "waiting")
        self.assertEqual(lidarr.started, [("JUL", os.path.join(self.root, "JUL"), "Dans ma paranoïa")])
        self.assertIsNone(self.store.next_queued(), "le service passe à autre chose pendant le torrent")
        self.assertFalse(self.svc.check_waiting(now=waiting["lidarr"]["nextCheck"] + 1), "toujours en téléchargement")
        # Lidarr a importé la 1re piste puis plus rien ne se télécharge : la 2e vient de YouTube
        lidarr.st = {"complete": False, "queued": False, "tracks": [
            {"title": "J'oublie tout", "path": "/nas2/Music/JUL/Dans ma paranoia (2014)/01 J'oublie tout.flac", "quality": "FLAC"}]}
        self.assertTrue(self.svc.check_waiting(now=10**12))
        done = self.svc.run_job(self.store.next_queued())
        self.assertEqual((done["status"], done["tracksDone"]), ("done", 2))
        self.assertEqual(self.downloaded, ["bbbbbbbbbbb"])
        self.assertEqual(mr.public(done)["sources"], {"FLAC · Torrent": 1, "MP3 · YouTube": 1})
        self.assertIn("/nas2/Music/JUL/Dans ma paranoia (2014)", self.refreshed)
        self.assertEqual(lidarr.gave_up, [71], "album incomplet : plus surveillé")

    def test_lidarr_sans_sortie_youtube_tout_de_suite(self):
        self.svc.lidarr = FakeLidarr()
        done = self.run_one("album", ALBUM)
        self.assertEqual((done["status"], self.downloaded), ("done", [SONG, "bbbbbbbbbbb"]))

    def test_single_jamais_par_lidarr(self):
        lidarr = self.svc.lidarr = FakeLidarr()
        lidarr.result = {"albumId": 1, "artistId": 1}
        self.run_one("single", "MPREb_SSSSSSSSSSSSS")
        self.assertEqual(lidarr.started, [], "torrents : albums seulement (ratio)")

    def test_lot_depuis_soulseek(self):
        self.slsk.responses["Bella"] = [{"username": "b", "hasFreeUploadSlot": True, "files": [f("GIMS\\Subliminal\\05 Bella.flac", length=229)]}]
        self.svc.request("tracks", "sp_PL", tracks=LOT_TRACKS[1:2])
        done = self.svc.run_job(self.store.next_queued())
        self.assertEqual(self.files(), ["Maitre Gims/Subliminal/Bella.flac"], "album et artiste Plex tirés de YouTube Music")
        self.assertEqual(self.svc.one("tracks", "sp_PL")["items"][0]["source"], "FLAC · Soulseek")
        self.assertEqual(done["tracksDone"], 1)


class YouTubeVersionTest(Base):
    def test_variantes_et_duree(self):
        ytm = self.svc.ytm
        ytm.lot_songs["Tchikita"] = [
            {"resultType": "song", "videoId": "spedup00001", "title": "Tchikita (Sped Up)", "artists": [{"name": "JUL"}], "duration_seconds": 150},
            {"resultType": "song", "videoId": "loin0000001", "title": "Tchikita", "artists": [{"name": "JUL"}], "duration_seconds": 230},
            {"resultType": "song", "videoId": "bon00000001", "title": "Tchikita", "artists": [{"name": "JUL"}], "duration_seconds": 195},
        ]
        found = self.svc.find_song({"title": "Tchikita", "artists": ["JUL"], "durationMs": 194000})
        self.assertEqual(found["videoId"], "bon00000001")
        self.assertIsNone(self.svc.find_song({"title": "Tchikita", "artists": ["JUL"], "durationMs": 100000}), "plus de 15 s d'écart")

    def test_repost_d_un_autre_compte_ecarte(self):
        # Vu en vrai : « BANDE ORGANISÉE » de « SCMUSIC », même titre, même durée
        self.svc.ytm.lot_songs["Bande organisée"] = [
            {"resultType": "song", "videoId": "repost00001", "title": "BANDE ORGANISÉE", "artists": [{"name": "SCMUSIC"}], "duration_seconds": 257}]
        self.assertIsNone(self.svc.find_song({"title": "Bande organisée", "artists": ["13 Organisé", "JUL"], "durationMs": 258000}))

    def test_clip_remplace_par_le_titre_officiel(self):
        self.svc.ytm.lot_songs["Clip"] = [{"resultType": "song", "videoId": "officiel001", "title": "Clip", "artists": [{"name": "JUL"}],
                                          "duration_seconds": 180}]
        path, ext, source = self.svc.obtain({"title": "Clip", "artists": ["JUL"], "duration": 181, "video_id": "clipomv0001",
                                             "video_type": "MUSIC_VIDEO_TYPE_OMV"})
        self.assertEqual((self.downloaded, ext, source), (["officiel001"], "mp3", "MP3 · YouTube"))


if __name__ == "__main__":
    unittest.main()
