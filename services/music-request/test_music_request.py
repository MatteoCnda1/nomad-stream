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
JUL = "UC" + "j" * 22
GIMS = "UC" + "g" * 22
NAPS = "UC" + "n" * 22


def top(n):
    """Titres les plus écoutés de GIMS : 25, dont un doublon, un indisponible et un sans videoId."""
    songs = [{"videoId": f"gims{i:07d}", "title": f"Titre {i}", "artists": [{"name": "GIMS"}],
              "album": {"name": f"Album {i % 3}", "id": "MPREb_x"}, "thumbnails": THUMB} for i in range(n)]
    songs[0]["title"] = "NINAO"
    songs[1]["title"] = "Est-ce que tu m'aimes ? (Pilule bleue)"
    songs.append(dict(songs[2], videoId="gimsdoublon"))
    songs.append(dict(songs[3], videoId="gimsindispo", title="Indispo", isAvailable=False))
    songs.append({"title": "Sans vidéo"})
    return songs


class FakeLibrary:
    """Plex : GIMS s'y appelle « Maitre Gims » et a déjà NINAO et « Est-ce que tu m'aimes ? »."""

    def artist_name(self, name):
        return "Maitre Gims" if mr.norm(name) == "gims" else name

    def titles(self, name):
        return {"ninao", mr.clean("Est-ce que tu m'aimes ?")} if mr.norm(name) == "gims" else set()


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

    # Lot de titres : résultats de la recherche de titres selon le début de la requête
    lot_songs = {
        "J'oublie tout": [{"resultType": "song", "videoId": SONG, "title": "J'oublie tout", "artists": [{"name": "JUL"}],
                           "album": {"name": "Dans ma paranoïa"}, "duration_seconds": 201, "thumbnails": THUMB}],
        "Bella": [
            {"resultType": "song", "videoId": "bellacover1", "title": "Bella", "artists": [{"name": "Kids United"}], "duration_seconds": 231},
            {"resultType": "song", "videoId": "bellagims01", "title": "Bella", "artists": [{"name": "GIMS"}],
             "album": {"name": "Subliminal"}, "duration_seconds": 229, "thumbnails": THUMB},
        ],
        "Sapés comme jamais (Remix)": [{"resultType": "song", "videoId": "sapes000001", "title": "Sapés comme jamais",
                                        "artists": [{"name": "GIMS"}], "duration_seconds": 220}],
        "Titre inconnu": [{"resultType": "song", "videoId": "autre000001", "title": "Rien à voir", "artists": [{"name": "Personne"}]}],
    }

    def search(self, q, filter, limit):
        self.queries = getattr(self, "queries", []) + [(q, filter)]
        lot = [v for k, v in self.lot_songs.items() if q.startswith(k)]
        if filter == "songs" and lot:
            return lot[0]
        if filter == "artists":
            return [{"resultType": "artist", "browseId": JUL, "artist": "JUL", "thumbnails": THUMB},
                    {"resultType": "artist", "browseId": NAPS, "artist": "Naps", "thumbnails": THUMB},
                    {"resultType": "artist", "browseId": "UC../../etc", "artist": "Piège"}]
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

    def get_artist(self, browse_id):
        assert browse_id == GIMS, "jamais une recherche par nom : l'identifiant choisi"
        return {"name": "GIMS", "songs": {"browseId": "VLOLAKgims", "results": top(5)}}

    def get_playlist(self, playlist_id, limit):
        return {"tracks": top(25)}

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
        self.failing = set()
        mr.tag = lambda path, **kw: self.tags.append(kw)  # pas de mutagen en test
        mr.fetch_cover = lambda url: b"JPEG"
        self.tags = []

        def download(video_id, base):
            if video_id in self.failing:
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
        self.svc = mr.MusicService(FakeYTM(), self.store, self.root, download, write, self.refreshed.append,
                                   library=FakeLibrary(), pause=0, retry_waits=(0, 0), search_pause=0)

    def tearDown(self):
        self.tmp.cleanup()

    def files(self):
        return sorted(os.path.relpath(os.path.join(d, f), self.root) for d, _, fs in os.walk(self.root) for f in fs)


class SearchTest(Base):
    def test_albums_singles_et_titres_seulement(self):
        res = self.svc.search("jul")
        self.assertEqual([(r["kind"], r["id"]) for r in res], [("artist", JUL), ("album", ALBUM), ("single", SINGLE), ("song", SONG)],
                         "artiste proposé en premier ; Naps (ni premier ni cherché) écarté")
        self.assertEqual(res[1]["cover"], "https://lh3.googleusercontent.com/abc=w544-h544-l90-rj")
        self.assertEqual(res[1]["year"], 2014)
        self.assertEqual(res[3]["album"], "Dans ma paranoïa")
        self.assertIsNone(res[0]["request"])
        self.assertIn(("artist", NAPS), [(r["kind"], r["id"]) for r in self.svc.search("jul naps")])

    def test_sorties_de_l_artiste_cherche_d_abord(self):
        ytm = self.svc.ytm
        base = ytm.search
        ytm.search = lambda q, filter, limit: (
            [{"resultType": "album", "type": "Album", "browseId": "MPREb_TRIBUTE000001", "title": "Hommage", "artists": [{"name": "Berceuses"}]}] + base(q, filter, limit)
            if filter == "albums" else base(q, filter, limit))
        self.assertEqual([r["artist"] for r in self.svc.search("Jul") if r["kind"] != "artist"][:3], ["JUL", "JUL", "Berceuses"])
        self.assertEqual([r["title"] for r in self.svc.search("hommage") if r["kind"] != "artist"][0], "Hommage",
                         "sans artiste cherché : ordre de YouTube Music")

    def test_etat_de_la_demande_dans_la_recherche(self):
        self.svc.request("single", SINGLE)
        res = {r["id"]: r for r in self.svc.search("jul")}
        self.assertEqual(res[SINGLE]["request"]["status"], "queued")


class RequestTest(Base):
    def test_validation(self):
        for kind, id_ in [("video", SONG), ("album", "../../etc"), ("song", ALBUM), ("album", SONG), ("song", "x"),
                          ("artist", ALBUM), ("artist", "UC../../etc"), ("album", GIMS)]:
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
        self.assertEqual(self.tags[0]["album_artist"], "JUL")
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
        self.failing = {"bbbbbbbbbbb"}
        self.svc.request("album", ALBUM)
        done = self.svc.run_job(self.store.next_queued())
        self.assertEqual((done["status"], done["tracksDone"]), ("done", 1))
        self.assertIn("1 titre", done["error"])
        self.failing = {"ccccccccccc"}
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


class ArtistTest(Base):
    def test_ses_20_titres_les_plus_ecoutes_qui_manquent(self):
        job, created = self.svc.request("artist", GIMS)
        self.assertTrue(created)
        done = self.svc.run_job(self.store.next_queued())
        self.assertEqual((done["status"], done["tracksDone"], done["tracksTotal"]), ("done", 20, 20))
        self.assertEqual((done["title"], done["artist"]), ("GIMS", "Maitre Gims"))
        # NINAO et « Pilule bleue » déjà dans Plex, doublon et indisponible écartés : titres 2 à 21
        self.assertEqual(self.downloaded, [f"gims{i:07d}" for i in range(2, 22)])
        self.assertEqual(len(self.files()), 20)
        self.assertTrue(all(f.startswith("Maitre Gims/Album ") for f in self.files()), "nom de Plex, rangé par album")
        self.assertIn("Maitre Gims/Album 2/Titre 2.mp3", self.files())
        self.assertEqual({t["album_artist"] for t in self.tags}, {"Maitre Gims"})
        self.assertEqual(self.tags[0]["artists"], "GIMS")
        self.assertIsNone(self.tags[0]["number"])
        self.assertEqual(sorted(self.refreshed), [os.path.join(self.root, "Maitre Gims")], "un seul passage de Plex")

    def test_partiel_puis_reprise_des_seuls_manquants(self):
        self.failing = {"gims0000005", "gims0000006", "gims0000007"}
        self.svc.request("artist", GIMS)
        done = self.svc.run_job(self.store.next_queued())
        self.assertEqual((done["status"], done["tracksDone"], done["tracksTotal"]), ("done", 17, 20))
        self.assertIn("3 titre(s)", done["error"])
        job, created = self.svc.request("artist", GIMS)
        self.assertTrue(created, "une demande incomplète peut être refaite")
        self.failing, self.downloaded = set(), []
        again = self.svc.run_job(self.store.next_queued())
        # Les 17 déjà là (dossier) sautés ; les 3 manquants, puis les suivants du classement (22 à 24)
        self.assertEqual(self.downloaded, [f"gims{i:07d}" for i in (5, 6, 7, 22, 23, 24)])
        self.assertEqual((again["status"], again["tracksDone"], again["tracksTotal"]), ("done", 6, 6))
        self.assertEqual(len(self.files()), 23)

    def test_rien_ne_manque(self):
        self.svc.library.titles = lambda name: {mr.clean(s["title"]) for s in top(25)}
        self.svc.request("artist", GIMS)
        done = self.svc.run_job(self.store.next_queued())
        self.assertEqual((done["status"], done["tracksTotal"]), ("done", 0))
        self.assertIn("déjà tous", done["note"])
        self.assertEqual(self.downloaded, [])
        self.assertFalse(self.svc.request("artist", GIMS)[1], "complète : pas de nouvelle demande")

    def test_403_passager_retente_bloque_non(self):
        calls = []
        real = self.svc.download

        def flaky(video_id, base):
            calls.append(video_id)
            if calls.count(video_id) < 3:
                raise RuntimeError("ERROR: unable to download video data: HTTP Error 403: Forbidden")
            return real(video_id, base)

        self.svc.download = flaky
        self.svc.request("single", SINGLE)
        done = self.svc.run_job(self.store.next_queued())
        self.assertEqual((done["status"], calls), ("done", ["ccccccccccc"] * 3), "3e essai réussi")
        calls.clear()
        self.svc.download = lambda v, b: calls.append(v) or (_ for _ in ()).throw(RuntimeError("HTTP Error 429: Too Many Requests"))
        self.svc.request("song", SONG)
        failed = self.svc.run_job(self.store.next_queued())
        self.assertEqual((failed["status"], len(calls)), ("failed", 1), "429 : arrêt sans nouvel essai")


LOT_TRACKS = [
    {"ref": "sp1", "title": "J'oublie tout", "artists": ["JUL"], "durationMs": 200000},
    {"ref": "sp2", "title": "Bella - Radio Edit", "artists": ["GIMS", "Vitaa"], "durationMs": 230000},
    {"ref": "sp3", "title": "Titre inconnu", "artists": ["Quelqu'un"], "durationMs": 180000},
    {"ref": "sp4", "title": "Sapés comme jamais (Remix)", "artists": ["GIMS"], "durationMs": 221000},
]


class LotTest(Base):
    def items(self, job):
        return {i["ref"]: i["status"] for i in self.svc.one("tracks", job["id"])["items"]}

    def test_validation(self):
        for tracks in [None, [], [{"ref": "../x", "title": "a"}], [{"ref": "a", "title": ""}], [{"ref": "a", "title": "t", "artists": "JUL"}],
                       [{"ref": "a", "title": "t"}] * 0 + [{"ref": f"r{i}", "title": "t"} for i in range(301)]]:
            with self.assertRaises(ValueError, msg=tracks):
                self.svc.request("tracks", "sp_abc", tracks=tracks)
        with self.assertRaises(ValueError):
            self.svc.request("tracks", "../etc", tracks=LOT_TRACKS)

    def test_chaque_titre_cherche_puis_range(self):
        job, created = self.svc.request("tracks", "sp_PL", tracks=LOT_TRACKS + [dict(LOT_TRACKS[0])], title="Ma playlist")
        self.assertTrue(created)
        self.assertEqual((job["tracksTotal"], job["title"]), (4, "Ma playlist"), "doublon de ref écarté")
        done = self.svc.run_job(self.store.next_queued())
        self.assertEqual((done["status"], done["tracksDone"], done["tracksTotal"]), ("done", 2, 4))
        self.assertIn("2 introuvable(s)", done["error"])
        self.assertEqual(self.items(done), {"sp1": "done", "sp2": "done", "sp3": "notfound", "sp4": "notfound"},
                         "un remix ne prend pas l'original")
        # Le bon « Bella » (artiste en commun), rangé sous le nom que Plex connaît
        self.assertEqual(self.downloaded, [SONG, "bellagims01"])
        self.assertEqual(self.files(), ["JUL/Dans ma paranoïa/J'oublie tout.mp3", "Maitre Gims/Subliminal/Bella.mp3"])
        self.assertEqual(self.tags[1]["album_artist"], "Maitre Gims")
        self.assertEqual(self.tags[1]["artists"], "GIMS")
        got = {i["ref"]: i.get("got") for i in self.svc.one("tracks", "sp_PL")["items"]}
        self.assertEqual(got["sp2"], {"title": "Bella", "artist": "Maitre Gims", "album": "Subliminal"})
        self.assertEqual(sorted(self.refreshed), sorted([os.path.join(self.root, "JUL", "Dans ma paranoïa"),
                                                         os.path.join(self.root, "Maitre Gims", "Subliminal")]))
        self.assertEqual([q for q, f in self.svc.ytm.queries if f == "songs"],
                         ["J'oublie tout JUL", "Bella - Radio Edit GIMS Vitaa", "Titre inconnu Quelqu'un", "Sapés comme jamais (Remix) GIMS"])
        self.assertNotIn("items", self.svc.listing()[0], "liste sans le détail des lots")

    def test_deja_dans_le_dossier_saute(self):
        os.makedirs(os.path.join(self.root, "JUL", "Autre"))
        open(os.path.join(self.root, "JUL", "Autre", "03 - J'oublie tout.mp3"), "w").close()
        self.svc.request("tracks", "sp_PL", tracks=LOT_TRACKS[:1])
        done = self.svc.run_job(self.store.next_queued())
        self.assertEqual((done["status"], done["tracksDone"], self.downloaded), ("done", 1, []))
        self.assertEqual(self.items(done), {"sp1": "present"})

    def test_lot_recu_pendant_un_telechargement(self):
        self.svc.request("tracks", "sp_PL", tracks=LOT_TRACKS[:2])
        job = self.store.next_queued()
        self.store.update(job["key"], status="downloading")
        again, created = self.svc.request("tracks", "sp_PL", tracks=LOT_TRACKS[1:3])
        self.assertFalse(created)
        self.store.update(job["key"], status="queued")
        after = self.svc.run_job(self.store.next_queued())
        self.assertEqual(after["status"], "queued", "le lot suivant prend la suite")
        self.assertEqual(self.items(after), {"sp2": "done", "sp3": "queued"}, "déjà fait : gardé")
        self.downloaded.clear()
        final = self.svc.run_job(self.store.next_queued())
        self.assertEqual((final["status"], self.downloaded), ("done", []))
        self.assertEqual(self.items(final), {"sp2": "done", "sp3": "notfound"})

    def test_youtube_bloque_le_reste_attend(self):
        self.failing = {"bellagims01"}
        self.fail_message = "Sign in to confirm you're not a bot"
        self.svc.request("tracks", "sp_PL", tracks=LOT_TRACKS)
        failed = self.svc.run_job(self.store.next_queued())
        self.assertEqual((failed["status"], failed["tracksDone"]), ("failed", 1))
        self.assertIn("YouTube refuse", failed["error"])
        self.assertEqual(self.items(failed), {"sp1": "done", "sp2": "queued", "sp3": "queued", "sp4": "queued"})
        self.assertEqual(self.refreshed, [os.path.join(self.root, "JUL", "Dans ma paranoïa")])
        self.failing = set()
        _, created = self.svc.request("tracks", "sp_PL", tracks=LOT_TRACKS[1:])
        self.assertTrue(created)
        self.assertEqual(self.svc.run_job(self.store.next_queued())["tracksDone"], 1)


class PlexLibraryTest(unittest.TestCase):
    def test_nom_et_titres_depuis_plex(self):
        from http.server import BaseHTTPRequestHandler
        seen = []

        class Plex(BaseHTTPRequestHandler):
            def log_message(self, *a):
                pass

            def do_GET(self):
                seen.append(self.path)
                if "/library/sections/5/all?type=8" in self.path:
                    data = [{"title": "Maitre Gims", "ratingKey": "7"}, {"title": "Beyoncé", "ratingKey": "8"}]
                elif self.path.startswith("/library/metadata/7/allLeaves"):
                    data = [{"title": "NINAO (feat. X)"}, {"title": "Bella"}]
                else:
                    data = []
                body = json.dumps({"MediaContainer": {"Metadata": data}}).encode()
                self.send_response(200)
                self.send_header("Content-Type", "application/json")
                self.end_headers()
                self.wfile.write(body)

        server = ThreadingHTTPServer(("127.0.0.1", 0), Plex)
        threading.Thread(target=server.serve_forever, daemon=True).start()
        try:
            lib = mr.PlexLibrary(f"http://127.0.0.1:{server.server_address[1]}", "jeton")
            self.assertEqual(lib.artist_name("GIMS"), "Maitre Gims", "alias")
            self.assertEqual(lib.artist_name("beyonce"), "Beyoncé", "casse et accents")
            self.assertEqual(lib.artist_name("Inconnu Total"), "Inconnu Total")
            self.assertEqual(lib.titles("GIMS"), {"ninao", "bella"})
            self.assertEqual(lib.titles("Inconnu Total"), set())
            self.assertEqual(sum("type=8" in p for p in seen), 1, "liste des artistes gardée en mémoire")
            self.assertTrue(all("X-Plex-Token=jeton" in p for p in seen))
        finally:
            server.shutdown()
            server.server_close()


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
        self.assertEqual((status, len(body["results"])), (200, 4))
        self.assertEqual(self.call("/requests", {"kind": "album", "id": ALBUM})[0], 201)
        self.assertEqual(self.call("/requests", {"kind": "album", "id": ALBUM})[0], 200)
        self.assertEqual(self.call("/requests", {"kind": "album", "id": "nope"})[0], 400)
        status, body = self.call("/requests")
        self.assertEqual([r["id"] for r in body["requests"]], [ALBUM])

    def test_lot_et_son_etat(self):
        status, job = self.call("/requests", {"kind": "tracks", "id": "sp_PL", "title": "Top", "tracks": LOT_TRACKS})
        self.assertEqual((status, job["kind"], job["tracksTotal"]), (201, "tracks", 4))
        self.assertEqual(self.call("/requests", {"kind": "tracks", "id": "sp_PL", "tracks": []})[0], 400)
        status, one = self.call("/requests/tracks/sp_PL")
        self.assertEqual((status, [i["status"] for i in one["items"]]), (200, ["queued"] * 4))
        self.assertEqual(self.call("/requests/tracks/inconnu")[0], 404)


if __name__ == "__main__":
    unittest.main()
