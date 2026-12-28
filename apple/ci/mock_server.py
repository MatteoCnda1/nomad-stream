#!/usr/bin/env python3
"""Faux serveur Nomad pour les captures d'écran de la CI (simulateur iOS, sans Tailscale).

Données inventées et déterministes : artistes, albums, pistes, playlists, films, séries.
Images : dégradés générés à la volée (PNG). Audio : silence (WAV).
Usage : python3 mock_server.py 8765
"""
import functools
import hashlib
import io
import json
import re
import struct
import sys
import wave
import zlib
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from urllib.parse import parse_qs, quote, unquote, urlparse

PID = "p_000000000001"

ARTISTS = [
    ("Les Néons", ["Électro", "Pop"]), ("Clara Vent", ["Pop"]), ("Orage Bleu", ["Rock"]),
    ("Midi Minuit", ["Rap"]), ("Sable Rouge", ["Rock"]), ("Nova Lune", ["Électro"]),
    ("Kilomètre Zéro", ["Rap"]), ("Pluie d'Été", ["Jazz"]), ("Les Phares", ["Pop"]),
    ("Ana Sol", ["Jazz", "Soul"]), ("Bruit Blanc", ["Électro"]), ("Vagues", ["Soul"]),
]
ALBUM_NAMES = ["Lumières", "Nuit blanche", "Horizons", "Sous la pluie", "Rivages", "Après minuit",
               "Lignes droites", "Satellites", "Grand large", "Écho", "Fréquences", "Été indien"]
TRACK_NAMES = ["Intro", "Plus haut", "La route", "Néon", "Respire", "Encore une fois", "Dernier métro",
               "Cœur battant", "Soleil froid", "Sans retour", "Les quais", "Outro", "Vertige", "Minuit pile",
               "Électrique", "Ce soir", "Lune rousse", "Dérive", "Brouillard", "Rêve éveillé"]


def thumb(kind, rid, w=300, h=300):
    return f"/api/image?path={quote(f'/library/metadata/{rid}/{kind}/1700000000', safe='')}&width={w}&height={h}"


def artist_item(i):
    name, genres = ARTISTS[i]
    rid = 1001 + i
    return {"id": str(rid), "key": f"/library/metadata/{rid}/children", "type": "artist", "title": name,
            "summary": f"{name} mélange {', '.join(genres).lower()} et mélodies lumineuses depuis 2012. "
                       "Trois albums, des centaines de concerts et un public fidèle.",
            "genres": genres, "thumb": thumb("thumb", rid), "art": thumb("art", rid, 960, 540)}


def album_item(a, j):
    rid = 2001 + a * 10 + j
    artist = 1001 + a
    return {"id": str(rid), "key": f"/library/metadata/{rid}/children", "type": "album",
            "title": ALBUM_NAMES[(a * 3 + j) % len(ALBUM_NAMES)], "parentTitle": ARTISTS[a][0],
            "year": 2024 - j * 3 - a % 3, "thumb": thumb("thumb", rid), "parentThumb": thumb("thumb", artist),
            "genres": ARTISTS[a][1], "addedAt": 1765000000 - rid}


def track_item(a, j, k):
    album = album_item(a, j)
    rid = 30001 + a * 1000 + j * 50 + k
    part = f"/library/parts/{rid}/file.flac"
    return {"id": str(rid), "key": f"/library/metadata/{rid}", "type": "track",
            "title": TRACK_NAMES[(a * 7 + j * 5 + k) % len(TRACK_NAMES)], "parentTitle": album["title"],
            "grandparentTitle": ARTISTS[a][0], "trackNumber": k + 1, "duration": 150000 + (rid * 7919) % 120000,
            "thumb": album["thumb"], "parentThumb": album["thumb"], "grandparentThumb": thumb("thumb", 1001 + a),
            "partKey": part, "partId": str(rid), "streamUrl": f"/api/stream/audio?key={quote(part, safe='')}"}


def albums_of(a):
    return [album_item(a, j) for j in range(3)]


def tracks_of(a, j):
    return [track_item(a, j, k) for k in range(10)]


def all_tracks():
    return [t for a in range(len(ARTISTS)) for j in range(3) for t in tracks_of(a, j)]


def video(i, kind):
    rid = 5001 + i if kind == "movie" else 6001 + i
    titles = ["Le Dernier Train", "Ciel d'acier", "Les Oubliés", "Marée haute", "Opération Lumière",
              "Nuit polaire", "La Frontière", "Héritage", "Vent du nord", "Point zéro"]
    item = {"id": str(rid), "key": f"/library/metadata/{rid}", "type": kind, "title": titles[i % len(titles)],
            "year": 2015 + i, "duration": 6600000, "summary": "Un film inventé pour les captures d'écran.",
            "thumb": thumb("thumb", rid, 300, 450), "art": thumb("art", rid, 960, 540)}
    if kind == "movie" and i < 3:
        item.update(viewOffset=2400000, progressPercent=36)
    return item


ANIME = ["L'Archipel", "Lames d'ombre", "Cité céleste", "Esprit renard", "Mecha Zéro", "Pluie de pétales",
         "Le Onzième Sceau", "Kaze no Michi"]
# Animé rangé par arcs (comme One Piece sur le vrai serveur) : début de chaque arc et titre
ARCS = [(1, "Le départ"), (13, "La tempête"), (31, "L'île céleste")]


def show_item(i, anime):
    if not anime:
        item = video(i, "show")
        item.update(anime=False, genres=["Drame"])
        return item
    rid = 6101 + i
    return {"id": str(rid), "key": f"/library/metadata/{rid}", "type": "show", "title": ANIME[i % len(ANIME)],
            "year": 2010 + i, "summary": "Un animé inventé pour les captures d'écran.", "anime": True,
            "genres": ["Animation", "Anime"], "thumb": thumb("thumb", rid, 300, 450), "art": thumb("art", rid, 960, 540)}


def episode(show, season, n, arc=None):
    rid = 100000 + int(show["id"]) % 1000 * 10000 + season * 100 + n
    ep = {"id": str(rid), "key": f"/library/metadata/{rid}", "type": "episode", "title": f"Épisode {n}",
          "seasonNumber": season, "episodeNumber": n, "durationMinutes": 24, "duration": 1440000,
          "thumb": thumb("thumb", rid, 320, 180), "grandparentTitle": show["title"], "showId": show["id"],
          "grandparentThumb": show["thumb"], "anime": show.get("anime", False),
          "summary": "L'équipage reprend la mer et croise une vieille connaissance. Résumé inventé pour les captures."}
    if n <= 6 and season == 1:
        ep.update(watched=True, lastViewedAt=1_700_000_000_000 + n * 1000)
    if arc:
        ep["arc"] = {"number": arc[0], "title": arc[1]}
    return ep


def show_detail(show_id):
    rid = int(show_id)
    anime = rid >= 6101
    show = {**show_item(rid - (6101 if anime else 6001), anime), "contentRating": "12", "studio": "Studio Démo",
            "summary": "Une série inventée pour les captures d'écran. " * 5,
            "roles": ["Mayumi Tanaka", "Kazuya Nakai", "Akemi Okamura", "Kappei Yamaguchi"]}
    if not anime:
        seasons = [{"id": f"{rid}{n}", "title": f"Saison {n}", "seasonNumber": n, "episodeCount": 8} for n in (1, 2)]
        eps = [episode(show, n, k) for n in (1, 2) for k in range(1, 9)]
        eps[10].update(viewOffset=600000, progressPercent=40, lastViewedAt=1_800_000_000_000)
        return {"show": show, "seasons": seasons, "episodes": eps}
    # 40 épisodes en ordre absolu dans la saison 1, plus une « Season 14 » parasite hors arcs
    arc_of = lambda n: [a for a in ARCS if a[0] <= n][-1]
    eps = [episode(show, 1, k, (ARCS.index(arc_of(k)) + 1, arc_of(k)[1])) for k in range(1, 41)]
    eps[33].update(viewOffset=600000, progressPercent=40, lastViewedAt=1_800_000_000_000)
    eps += [episode(show, 14, k) for k in (1, 2)]
    arcs = []
    for i, (start, title) in enumerate(ARCS):
        count = sum(1 for e in eps if e.get("arc", {}).get("number") == i + 1)
        arc = {"number": i + 1, "title": title, "from": start, "episodeCount": count}
        if i + 1 < len(ARCS):
            arc["to"] = ARCS[i + 1][0] - 1
        arcs.append(arc)
    seasons = [{"id": f"{rid}1", "title": "Saison 1", "seasonNumber": 1, "episodeCount": 40},
               {"id": f"{rid}14", "title": "Season 14", "seasonNumber": 14, "episodeCount": 2}]
    return {"show": show, "seasons": seasons, "episodes": eps, "arcs": arcs}


def playlists():
    t = all_tracks()
    return [
        {"id": "pl_liked", "title": "Titres likés", "description": "", "createdAt": 1, "updatedAt": 1,
         "tracks": [t[i] for i in (3, 41, 77, 120, 155, 200, 230, 301, 12, 64)]},
        # Playlist importée de Spotify : 14 titres sur 17, 2 en téléchargement, 1 introuvable
        {"id": "pl_1", "title": "Route des vacances", "description": "Importée de Spotify", "createdAt": 1, "updatedAt": 1,
         "tracks": [dict(x, spotifyId=f"sp{i:020d}") for i, x in enumerate(t[0:40:3])],
         "spotify": {"id": "37i9dQZF1DX0000000000A", "name": "Route des vacances", "owner": "Mattéo", "syncedAt": 1766840000000,
                     "rev": 1, "truncated": False, "total": 17,
                     "tracks": [{"sid": f"sp{i:020d}", "title": x["title"], "artists": [x.get("grandparentTitle", "")],
                                 "durationMs": x.get("duration"), "status": "ok",
                                 **({"source": ["FLAC · Soulseek", "MP3 · YouTube", "FLAC · Soulseek"][i % 3]} if i >= 9 else {})}
                                for i, x in enumerate(t[0:40:3])]
                     + [{"sid": "sq00000000000000000001", "title": "Titre en route", "artists": ["Artiste"], "status": "pending"},
                        {"sid": "sq00000000000000000002", "title": "Autre en route", "artists": ["Artiste"], "status": "pending"},
                        {"sid": "sq00000000000000000003", "title": "Introuvable", "artists": ["Quelqu'un"], "status": "notfound"}]}},
        {"id": "pl_2", "title": "Soirée calme", "description": "", "createdAt": 1, "updatedAt": 1,
         "tracks": t[210:300:4]},
        {"id": "pl_3", "title": "Sport", "description": "", "createdAt": 1, "updatedAt": 1, "tracks": t[90:150:5]},
        {"id": "pl_4", "title": "Rap FR", "description": "", "createdAt": 1, "updatedAt": 1, "tracks": t[90:120]},
    ]


def wishlist():
    """« Ma liste » : un film, une série, un animé, un album et quelques titres (comme sur le web)."""
    t = all_tracks()
    items = [video(1, "movie"), show_item(2, False), show_item(0, True), album_item(4, 1)] + [t[i] for i in (5, 66, 140)]
    return [{"item": it, "savedAt": 1765000000000 - n * 3600000} for n, it in enumerate(items)]


def genres():
    names = sorted({g for _, gs in ARTISTS for g in gs})
    out = []
    for g in names:
        idx = [i for i, (_, gs) in enumerate(ARTISTS) if g in gs]
        out.append({"id": g, "name": g, "trackCount": 30 * len(idx), "artistCount": len(idx),
                    "covers": [album_item(i, 0)["thumb"] for i in idx[:4]]})
    return out


@functools.lru_cache(maxsize=512)
def png(width, height, seed):
    """Dégradé diagonal entre deux couleurs tirées du chemin de l'image (240 px au plus : l'appli agrandit)."""
    scale = min(1.0, 240 / max(width, height, 1))
    width, height = max(1, int(width * scale)), max(1, int(height * scale))
    h = hashlib.sha1(seed.encode()).digest()
    c1, c2 = h[0:3], h[3:6]
    w, ht = width, height
    cell = max(8, int(40 * scale))
    rows = bytearray()
    for y in range(ht):
        rows.append(0)
        for x in range(w):
            t = (x / w + y / ht) / 2
            band = 0.12 if ((x // cell + y // cell) % 2 == 0 and h[6] % 2) else 0
            rows += bytes(min(255, int(c1[i] * (1 - t) + c2[i] * t + band * 255)) for i in range(3))

    def chunk(tag, data):
        return struct.pack(">I", len(data)) + tag + data + struct.pack(">I", zlib.crc32(tag + data) & 0xFFFFFFFF)

    return (b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", w, ht, 8, 2, 0, 0, 0))
            + chunk(b"IDAT", zlib.compress(bytes(rows), 6)) + chunk(b"IEND", b""))


def silence(seconds=240):
    buf = io.BytesIO()
    with wave.open(buf, "wb") as wav:
        wav.setnchannels(1)
        wav.setsampwidth(1)
        wav.setframerate(8000)
        wav.writeframes(b"\x80" * 8000 * seconds)
    return buf.getvalue()


SILENCE = silence()


PROFILES = [
    {"id": PID, "name": "Démo", "color": "#e5131d", "plex": True, "plexLinked": True, "seenNews": ["demander"]},
    {"id": "p_000000000002", "name": "Léa", "color": "#3b82f6", "seenNews": []},
    {"id": "p_000000000003", "name": "Hugo", "color": "#22c55e", "seenNews": []},
]

# Demandes (Seerr) : titres inventés, affiches générées
REQUESTS = [
    ("show", 501, "Dune : la série", 2025, "available", "6001"),
    ("movie", 502, "Dune", 2021, "none", None),
    ("movie", 503, "Dune : deuxième partie", 2024, "processing", None),
    ("show", 504, "Les Dunes de sable", 2019, "partial", "6002"),
    ("movie", 505, "Dunes rouges", 1998, "pending", None),
    ("show", 506, "La Dune bleue", 2023, "none", None),
]


# Demandes de musique (service du LXC 103) : noms inventés, pochettes générées.
# (kind, id, titre, artiste, année, album, état, album Nomad, artiste Nomad, avancement, erreur)
MUSIC_REQUESTS = [
    ("artist", "UC" + "a" * 22, "Les Néons", "Les Néons", None, None, "partial", None, "3001", (17, 20),
     "3 titre(s) introuvable(s) pour l'instant, réessayez plus tard"),
    ("album", "MPREb_lumieres01", "Lumières", "Les Néons", 2013, None, "available", "2001", None, None, None),
    ("album", "MPREb_nuitblanche", "Nuit blanche", "Les Néons", 2016, None, "processing", None, None, (5, 14), None),
    ("single", "MPREb_neonbleu01", "Néon bleu", "Les Néons", 1996, None, "failed", None, None, None,
     "YouTube refuse les téléchargements pour l'instant, réessayez plus tard"),
    ("ep", "MPREb_neonsvol2", "Néons, vol. 2", "Les Néons", 2019, None, "pending", None, None, None, None),
    ("song", "dQw4w9WgXcQ", "Dernier métro (live)", "Les Néons", None, "Live à l'Olympia", "none", None, None, None, None),
]


def music_request_item(kind, mid, title, artist, year, album, status, plex_album, plex_artist, progress, error):
    return {"type": "music", "kind": kind, "id": mid, "title": title, "artist": artist, "year": year, "album": album,
            "cover": f"/api/image?path={quote(f'/music-request/{mid}', safe='')}&width=300&height=300",
            "status": status, "plexAlbumId": plex_album, "plexArtistId": plex_artist,
            "progress": {"done": progress[0], "total": progress[1]} if progress else None,
            "error": error, "note": None}


def request_item(t, tmdb, title, year, status, plex):
    return {"type": t, "tmdbId": tmdb, "title": title, "originalTitle": None, "year": year,
            "overview": f"{title} : résumé inventé pour les captures d'écran.",
            "poster": f"/api/image?path={quote(f'/request/{tmdb}', safe='')}&width=342&height=513",
            "status": status, "plexId": plex}


def route(method, path, query):
    if path == "/api/auth/check":
        return {"enabled": False, "authed": True}
    if path == "/api/profiles" and method == "POST":
        return {"id": "p_000000000009", "name": "Nouveau", "color": "#8b5cf6"}
    if path == "/api/profiles":
        return {"profiles": PROFILES}
    if method == "PATCH" and path.startswith("/api/profiles/"):
        pid = path.rsplit("/", 1)[1]
        return next((p for p in PROFILES if p["id"] == pid), None)
    m = re.fullmatch(r"/api/metadata/(50\d\d)", path)
    if m:
        i = int(m.group(1)) - 5001
        return {**video(i, "movie"), "durationMinutes": 110, "rating": 7.8, "genres": ["Thriller", "Drame"],
                "summary": "Un film inventé pour les captures d'écran. " * 6,
                "tagline": "Le dernier départ, sans retour.", "contentRating": "12", "studio": "Studio Démo",
                "directors": ["Camille Durand"], "roles": ["Inès Moreau", "Paul Lefèvre", "Sami Benali", "Léna Roux"],
                "container": "mkv", "videoCodec": "hevc", "audioCodec": "eac3", "bitrate": 8200, "videoResolution": "1080",
                "audioStreams": [{"id": 1, "index": 1, "language": "Français", "languageCode": "fra", "codec": "eac3", "channels": 6, "selected": True},
                                 {"id": 2, "index": 2, "language": "English", "languageCode": "eng", "codec": "eac3", "channels": 6}],
                "subtitleStreams": [{"id": 3, "index": 3, "language": "Français", "languageCode": "fra", "codec": "srt"}], "missing": False}
    if path == "/api/status":
        return {"status": "online", "serverName": "Nomad Démo", "plexUrl": "http://plex:32400", "version": "1.41.3"}
    if path == "/api/request/status":
        return {"enabled": True, "music": True}
    if path == "/api/request/music/search":
        return {"results": [music_request_item(*r) for r in MUSIC_REQUESTS]}
    if path == "/api/request/music" and method == "POST":
        return {"type": "music", "status": "pending", "progress": None, "error": None, "note": None}
    if path == "/api/request/search":
        return {"page": 1, "totalPages": 1, "results": [request_item(*r) for r in REQUESTS]}
    if path.startswith("/api/request/show/"):
        tmdb = int(path.rsplit("/", 1)[1])
        r = next(x for x in REQUESTS if x[1] == tmdb)
        states = ["available", "available", "processing", "none", "none"] if r[4] == "partial" else ["none"] * 3
        seasons = [{"number": i + 1, "name": f"Saison {i + 1}", "episodes": 8 + i, "year": r[3] + i, "status": st}
                   for i, st in enumerate(states)]
        return {**request_item(*r), "seasons": seasons}
    if path == "/api/request" and method == "POST":
        return {"status": "processing"}
    if path == f"/api/profiles/{PID}/data":
        # pl_liked : titres likés des premiers builds Apple, que l'appli verse dans « Ma liste »
        return {"playlists": playlists(), "wishlist": wishlist(), "repaired": 0}
    if method in ("PUT", "DELETE") and (path.startswith(f"/api/profiles/{PID}/playlists/")
                                         or path.startswith(f"/api/profiles/{PID}/wishlist/")):
        return {}
    if path == "/api/hubs":
        series = [show_item(i, False) for i in range(8)]
        anime = [show_item(i, True) for i in range(8)]
        on_deck = show_detail("6101")["episodes"][33]
        return {"onDeck": [on_deck] + [video(i, "movie") for i in range(3)],
                "recentMovies": [video(i, "movie") for i in range(8)],
                "recentShows": [x for pair in zip(series, anime) for x in pair][:12],
                "recentSeries": series, "recentAnime": anime,
                "recentMusic": [album_item(a, 0) for a in range(8)]}
    if path == "/api/movies":
        items = [video(i, "movie") for i in range(10)]
        return {"items": items, "offset": 0, "limit": 60, "totalSize": len(items)}
    if path == "/api/shows":
        kind = query.get("kind", [None])[0]
        items = ([show_item(i, False) for i in range(10)] if kind != "anime" else []) + \
                ([show_item(i, True) for i in range(len(ANIME))] if kind != "series" else [])
        return {"items": items, "offset": 0, "limit": 60, "totalSize": len(items)}
    m = re.fullmatch(r"/api/shows/(\d+)", path)
    if m and (6001 <= int(m.group(1)) < 6011 or 6101 <= int(m.group(1)) < 6101 + len(ANIME)):
        return show_detail(m.group(1))
    if path == "/api/music/artists":
        off = int(query.get("offset", ["0"])[0])
        items = [artist_item(i) for i in range(len(ARTISTS))][off:]
        return {"items": items, "offset": off, "limit": 120, "totalSize": len(ARTISTS)}
    m = re.fullmatch(r"/api/music/artists/(\d+)", path)
    if m:
        a = int(m.group(1)) - 1001
        if 0 <= a < len(ARTISTS):
            return {"artist": artist_item(a), "albums": albums_of(a)}
    m = re.fullmatch(r"/api/music/albums/(\d+)", path)
    if m:
        rid = int(m.group(1)) - 2001
        a, j = divmod(rid, 10)
        if 0 <= a < len(ARTISTS) and 0 <= j < 3:
            return {"album": album_item(a, j), "tracks": tracks_of(a, j)}
    if path == "/api/music/genres":
        return {"items": genres()}
    m = re.fullmatch(r"/api/music/genres/(.+)/mix", path)
    if m:
        g = unquote(m.group(1))
        return {"items": [t for t in all_tracks() if any(g in ARTISTS[i][1] and t["grandparentTitle"] == ARTISTS[i][0]
                                                         for i in range(len(ARTISTS)))][:60]}
    if path == "/api/music/radio":
        return {"items": all_tracks()[40:60]}
    if path == "/api/search":
        q = query.get("q", [""])[0].lower()
        match = lambda s: q in (s or "").lower()
        r = {"movies": [v for v in (video(i, "movie") for i in range(10)) if match(v["title"])],
             "shows": [], "artists": [artist_item(i) for i in range(len(ARTISTS)) if match(ARTISTS[i][0])],
             "albums": [x for a in range(len(ARTISTS)) for x in albums_of(a) if match(x["title"])],
             "tracks": [t for t in all_tracks() if match(t["title"])][:20]}
        first = next((r[k][0] for k in ("artists", "albums", "tracks", "movies") if r[k]), None)
        return {**r, "top": first}
    if path == "/api/tx/available":
        return {"available": False, "offline": True}
    if path in ("/api/timeline", "/api/playback/log"):
        return {}
    return None


class Handler(BaseHTTPRequestHandler):
    def log_message(self, *args):
        pass

    def send(self, code, body, ctype):
        self.send_response(code)
        self.send_header("Content-Type", ctype)
        self.send_header("Content-Length", str(len(body)))
        self.send_header("Cache-Control", "max-age=3600")
        self.end_headers()
        self.wfile.write(body)

    def send_range(self, body, ctype):
        """Réponse 206 si le client demande un morceau (AVPlayer lit l'audio par plages)."""
        m = re.match(r"bytes=(\d*)-(\d*)", self.headers.get("Range") or "")
        if not m:
            self.send_response(200)
            self.send_header("Accept-Ranges", "bytes")
            self.send_header("Content-Type", ctype)
            self.send_header("Content-Length", str(len(body)))
            self.end_headers()
            return self.wfile.write(body)
        start = int(m.group(1)) if m.group(1) else max(0, len(body) - int(m.group(2) or 0))
        end = min(int(m.group(2)), len(body) - 1) if m.group(1) and m.group(2) else len(body) - 1
        part = body[start:end + 1]
        self.send_response(206)
        self.send_header("Accept-Ranges", "bytes")
        self.send_header("Content-Type", ctype)
        self.send_header("Content-Range", f"bytes {start}-{end}/{len(body)}")
        self.send_header("Content-Length", str(len(part)))
        self.end_headers()
        self.wfile.write(part)

    def handle_any(self, method):
        url = urlparse(self.path)
        query = parse_qs(url.query)
        if method in ("POST", "PUT", "PATCH"):
            self.rfile.read(int(self.headers.get("Content-Length") or 0))
        if url.path == "/api/image":
            p = query.get("path", [""])[0]
            seed = re.sub(r"/(thumb|art)/\d+", "", p)
            return self.send(200, png(int(query.get("width", ["300"])[0]), int(query.get("height", ["300"])[0]), seed),
                             "image/png")
        if url.path == "/api/stream/audio":
            return self.send_range(SILENCE, "audio/wav")
        data = route(method, url.path, query)
        if data is None:
            return self.send(404, b'{"error":"Introuvable"}', "application/json")
        self.send(200, json.dumps(data).encode(), "application/json")

    def do_GET(self):
        self.handle_any("GET")

    def do_POST(self):
        self.handle_any("POST")

    def do_PUT(self):
        self.handle_any("PUT")

    def do_PATCH(self):
        self.handle_any("PATCH")

    def do_DELETE(self):
        self.send(204, b"", "application/json")


if __name__ == "__main__":
    port = int(sys.argv[1]) if len(sys.argv) > 1 else 8765
    ThreadingHTTPServer(("127.0.0.1", port), Handler).serve_forever()
