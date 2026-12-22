"""Tests du service de demandes de musique, avec un faux YouTube Music et un faux yt-dlp.
Lancer : python3 -m unittest discover -s services/music-request (aucune dépendance)."""
import json
import os
import shutil
import tempfile
import threading
import unittest
import urllib.error
import urllib.request
from http.server import ThreadingHTTPServer

import music_request as mr

ALBUM = "MPREb_AAAAAAAAAAAAA"
SINGLE = "MPREb_SSSSSSSSSSSSS"
SONG = "RIOH1iIFfQc"
THUMB = [{"url": "https://lh3.googleusercontent.com/abc=w60-h60-l90-rj"}]


class FakeYTM:
    def __init__(self):
        self.albums = {
            ALBUM: {"title": "Dans ma paranoïa", "type": "Album", "year": "2014", "artists": [{"name": "JUL"}], "thumbnails": THUMB,
                    "tracks": [
                        {"videoId": SONG, "title": "J'oublie tout", "trackNumber": 1, "artists": [{"name": "JUL"}]},
                        {"videoId": "bbbbbbbbbbb", "title": "Sors / Rentre", "trackNumber": 2, "artists": [{"name": "JUL"}, {"name": "SCH"}]},
                        {"videoId": None, "title": "Indisponible", "trackNumber": 3, "isAvailable": False},
                    ]},
            SINGLE: {"title": "Ha ha ha", "type": "Single", "year": "2023", "artists": [{"name": "JUL"}], "thumbnails": THUMB,
                     "tracks": [{"videoId": "ccccccccccc", "title": "Ha ha ha", "trackNumber": 1, "artists": [{"name": "JUL"}]}]},
        }

    def search(self, q, filter, limit):
        if filter == "albums":
            return [
                {"resultType": "album", "type": "Album", "browseId": ALBUM, "title": "Dans ma paranoïa", "artists": [{"name": "JUL"}], "year": "2014", "thumbnails": THUMB},
                {"resultType": "album", "type": "Single", "browseId": SINGLE, "title": "Ha ha ha", "artists": [{"name": "JUL"}], "year": "2023", "thumbnails": THUMB},
                {"resultType": "album", "type": "Album", "browseId": "../etc", "title": "Piège"},
            ]
        return [
            {"resultType": "song", "videoId": SONG, "title": "J'oublie tout", "artists": [{"name": "JUL"}], "album": {"name": "Dans ma paranoïa"}, "thumbnails": THUMB},
            {"resultType": "video", "videoId": "vvvvvvvvvvv", "title": "Clip"},
        ]

    def get_album(self, browse_id):
        return self.albums[browse_id]

    def get_watch_playlist(self, video_id, limit):
        return {"tracks": [{"title": "J'oublie tout", "artists": [{"name": "JUL"}], "album": {"name": "Dans ma paranoïa", "id": ALBUM}, "thumbnail": THUMB}]}


class Base(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.root = os.path.join(self.tmp.name, "Music")
        self.work = os.path.join(self.tmp.name, "work")
        os.makedirs(self.work)
        self.downloaded = []
        self.refreshed = []
        self.fail = set()
        mr.tag = lambda path, **kw: self.tags.append(kw)  # pas de mutagen en test
        mr.fetch_cover = lambda url: b"JPEG"
        self.tags = []

        def download(video_id, base):
            if video_id in self.fail:
                raise RuntimeError(self.fail_message)
            self.downloaded.append(video_id)
            path = os.path.join(self.work, f"{base}.mp3")
            with open(path, "wb") as f:
                f.write(b"MP3")
            return path

        def write(src, dest):
            os.makedirs(os.path.dirname(dest), exist_ok=True)
            shutil.copyfile(src, dest)

        self.fail_message = "ERROR: video unavailable"
        self.store = mr.Store(os.path.join(self.tmp.name, "state.json"))
        self.svc = mr.MusicService(FakeYTM(), self.store, self.root, download, write, self.refreshed.append, pause=0)

    def tearDown(self):
        self.tmp.cleanup()

    def files(self):
        return sorted(os.path.relpath(os.path.join(d, f), self.root) for d, _, fs in os.walk(self.root) for f in fs)


class SearchTest(Base):
    def test_albums_singles_et_titres_seulement(self):
        res = self.svc.search("jul")
        self.assertEqual([(r["kind"], r["id"]) for r in res], [("album", ALBUM), ("single", SINGLE), ("song", SONG)])
        self.assertEqual(res[0]["cover"], "https://lh3.googleusercontent.com/abc=w544-h544-l90-rj")
        self.assertEqual(res[0]["year"], 2014)
        self.assertEqual(res[2]["album"], "Dans ma paranoïa")
        self.assertIsNone(res[0]["request"])

    def test_sorties_de_l_artiste_cherche_d_abord(self):
        ytm = self.svc.ytm
        base = ytm.search
        ytm.search = lambda q, filter, limit: (
            [{"resultType": "album", "type": "Album", "browseId": "MPREb_TRIBUTE000001", "title": "Hommage", "artists": [{"name": "Berceuses"}]}] + base(q, filter, limit)
            if filter == "albums" else base(q, filter, limit))
        self.assertEqual([r["artist"] for r in self.svc.search("Jul")][:3], ["JUL", "JUL", "Berceuses"])
        self.assertEqual([r["title"] for r in self.svc.search("hommage")][0], "Hommage", "sans artiste cherché : ordre de YouTube Music")

    def test_etat_de_la_demande_dans_la_recherche(self):
        self.svc.request("single", SINGLE)
        res = {r["id"]: r for r in self.svc.search("jul")}
        self.assertEqual(res[SINGLE]["request"]["status"], "queued")


class RequestTest(Base):
    def test_validation(self):
        for kind, id_ in [("video", SONG), ("album", "../../etc"), ("song", ALBUM), ("album", SONG), ("song", "x")]:
            with self.assertRaises(ValueError, msg=(kind, id_)):
                self.svc.request(kind, id_)

    def test_album_range_et_etiquete(self):
        job, created = self.svc.request("album", ALBUM)
        self.assertTrue(created)
        self.assertEqual(job["status"], "queued")
        again, created = self.svc.request("album", ALBUM)
        self.assertFalse(created, "pas de doublon")
        done = self.svc.run_job(self.store.next_queued())
        self.assertEqual(done["status"], "done")
        self.assertEqual((done["tracksDone"], done["tracksTotal"]), (2, 2), "titre indisponible écarté")
        self.assertEqual(self.files(), ["JUL/Dans ma paranoïa/01 - J'oublie tout.mp3", "JUL/Dans ma paranoïa/02 - Sors - Rentre.mp3"])
        self.assertEqual(self.tags[1]["artists"], "JUL & SCH")
        self.assertEqual((self.tags[1]["number"], self.tags[1]["total"], self.tags[1]["year"]), (2, 2, "2014"))
        self.assertEqual(self.refreshed, [os.path.join(self.root, "JUL", "Dans ma paranoïa")])
        self.assertIsNone(self.store.next_queued())

    def test_titre_seul_dans_le_dossier_de_son_album(self):
        self.svc.request("song", SONG)
        done = self.svc.run_job(self.store.next_queued())
        self.assertEqual(done["status"], "done")
        self.assertEqual(done["title"], "J'oublie tout")
        self.assertEqual(self.files(), ["JUL/Dans ma paranoïa/01 - J'oublie tout.mp3"])
        self.assertIsNone(self.tags[0]["total"])

    def test_reprise_titres_deja_la_sautes(self):
        self.svc.request("album", ALBUM)
        self.svc.run_job(self.store.next_queued())
        self.downloaded.clear()
        self.store.update("album:" + ALBUM, status="failed")
        self.svc.request("album", ALBUM)
        self.svc.run_job(self.store.next_queued())
        self.assertEqual(self.downloaded, [])

    def test_titre_en_echec_et_youtube_qui_bloque(self):
        self.fail = {"bbbbbbbbbbb"}
        self.svc.request("album", ALBUM)
        done = self.svc.run_job(self.store.next_queued())
        self.assertEqual((done["status"], done["tracksDone"]), ("done", 1))
        self.assertIn("1 titre", done["error"])
        self.fail = {"ccccccccccc"}
        self.fail_message = "Sign in to confirm you're not a bot"
        self.svc.request("single", SINGLE)
        failed = self.svc.run_job(self.store.next_queued())
        self.assertEqual(failed["status"], "failed")
        self.assertIn("YouTube refuse", failed["error"])
        job, created = self.svc.request("single", SINGLE)
        self.assertTrue(created, "une demande en échec peut être refaite")

    def test_etat_garde_et_repris_apres_redemarrage(self):
        self.svc.request("album", ALBUM)
        self.store.update("album:" + ALBUM, status="downloading")
        again = mr.Store(self.store.path)
        self.assertEqual(again.get("album:" + ALBUM)["status"], "queued")


class HttpTest(Base):
    TOKEN = "t" * 32

    def setUp(self):
        super().setUp()
        self.server = ThreadingHTTPServer(("127.0.0.1", 0), mr.make_handler(self.svc, self.TOKEN))
        threading.Thread(target=self.server.serve_forever, daemon=True).start()
        self.base = f"http://127.0.0.1:{self.server.server_address[1]}"

    def tearDown(self):
        self.server.shutdown()
        self.server.server_close()
        super().tearDown()

    def call(self, path, body=None, token=TOKEN):
        req = urllib.request.Request(self.base + path, data=json.dumps(body).encode() if body is not None else None,
                                     headers={"X-Nomad-Token": token, "Content-Type": "application/json"})
        try:
            with urllib.request.urlopen(req) as r:
                return r.status, json.load(r)
        except urllib.error.HTTPError as e:
            return e.code, json.load(e)

    def test_jeton_exige(self):
        self.assertEqual(self.call("/health", token="")[0], 200)
        self.assertEqual(self.call("/search?q=jul", token="mauvais")[0], 401)
        self.assertEqual(self.call("/requests", {"kind": "album", "id": ALBUM}, token="")[0], 401)

    def test_recherche_demande_et_liste(self):
        status, body = self.call("/search?q=jul")
        self.assertEqual((status, len(body["results"])), (200, 3))
        self.assertEqual(self.call("/requests", {"kind": "album", "id": ALBUM})[0], 201)
        self.assertEqual(self.call("/requests", {"kind": "album", "id": ALBUM})[0], 200)
        self.assertEqual(self.call("/requests", {"kind": "album", "id": "nope"})[0], 400)
        status, body = self.call("/requests")
        self.assertEqual([r["id"] for r in body["requests"]], [ALBUM])


if __name__ == "__main__":
    unittest.main()
