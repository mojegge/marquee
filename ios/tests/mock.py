"""A pretend Jellyfin and Marquee service with made-up titles, for checking the app in the simulator."""
import json, os, re, sys, threading, time, urllib.parse
import socketserver
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
sys.dont_write_bytecode = True
sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "..", "server"))
import remote, together  # the real rooms, so the app is checked against what the website uses
D = os.path.join(os.path.dirname(os.path.abspath(__file__)), "media")
LOG = open(os.path.expanduser("~/mock.log"), "w", buffering=1)
def ud(**k): return {"PlayedPercentage": None, "PlaybackPositionTicks": 0, "Played": False, "IsFavorite": False, **k}
items = {}
def add(i, name, typ, **k):
    items[i] = {"Id": i, "Name": name, "Type": typ, "ServerId": "x", "ImageTags": {"Primary": "t"}, "BackdropImageTags": ["b"] if typ in ("Movie", "Series") else [], "UserData": ud(), **k}
for n, t in enumerate(["Harbour Lights", "The Paper Planet", "Midnight Bakery", "Northbound", "Tin Rocket", "The Quiet Orchard", "Seven Umbrellas", "Copper Sky"]):
    add(f"m{n}", t, "Movie", ProductionYear=2015+n, OfficialRating=["PG", "U", "GB-12A"][n % 3], CommunityRating=6.5+n/5, CriticRating=70+n, RunTimeTicks=3000000000 if os.environ.get("LONG") else 1500000000, Genres=["Animation", "Family"] if n % 2 else ["Drama"],
        Overview="A made-up film used to test the app. " * 3, People=[{"Name": "Ann Example", "Id": "p1"}], Taglines=["A test tagline"],
        MediaSources=[{"Id": f"m{n}", "Bitrate": 900000, "DefaultAudioStreamIndex": 1, "MediaStreams": [
            {"Index": 0, "Type": "Video", "Codec": "h264", "CodecTag": "avc1"}, {"Index": 1, "Type": "Audio", "Codec": "aac", "Language": "jpn", "DisplayTitle": "Japanese - AAC", "IsDefault": True},
            {"Index": 2, "Type": "Subtitle", "Codec": "subrip", "Language": "eng", "DisplayTitle": "English - SRT", "IsTextSubtitleStream": True, "IsExternal": False}]}])
# The made-up films stand in for real ones here, so that there are collections to show.
for n, i in enumerate("tt0145487 tt0316654 tt0413300 tt0948470 tt1872181 tt2911666 tt4425200 tt6146586".split()): items[f"m{n}"]["ProviderIds"] = {"Imdb": i}
items["m0"]["UserData"] = ud(PlayedPercentage=40.0, PlaybackPositionTicks=80000000)
for n, t in enumerate(["Lighthouse Keepers", "Pocket Robots", "Station Nine"]):
    add(f"s{n}", t, "Series", ProductionYear=2018+n, OfficialRating="TV-Y", Genres=["Animation", "Kids"], CommunityRating=8.1, Overview="A made-up show. " * 4)
    items[f"s{n}"]["UserData"] = ud(UnplayedItemCount=5)
for s in (1, 2):
    add(f"se{s}", f"Season {s}", "Season", SeriesId="s0", SeriesName="Lighthouse Keepers", IndexNumber=s, UserData=ud(UnplayedItemCount=3))
    for e in range(1, 4):
        add(f"e{s}{e}", f"Chapter {e}", "Episode", SeriesId="s0", SeriesName="Lighthouse Keepers", SeasonId=f"se{s}", ParentIndexNumber=s, IndexNumber=e, RunTimeTicks=200000000, Overview="Something happens in this one.",
            MediaSources=items["m1"]["MediaSources"])
for a in range(4):
    add(f"al{a}", ["Slow Weather", "Glass Garden", "Neon Postcards", "Low Tide"][a], "MusicAlbum", AlbumArtist="The Examples", AlbumArtists=[{"Name": "The Examples", "Id": "ar0"}], ProductionYear=2020+a)
    for n in range(5):
        add(f"au{a}{n}", ["Morning Static", "Paper Boats", "Undertow", "Long Way Round", "Afterglow"][n], "Audio", Artists=["The Examples"], ArtistItems=[{"Name": "The Examples", "Id": "ar0"}], AlbumArtist="The Examples", Album=items[f"al{a}"]["Name"], AlbumId=f"al{a}", AlbumPrimaryImageTag="t",
            IndexNumber=n+1, RunTimeTicks=80000000, Tags=["Explicit"] if n == 1 else [], ImageTags={})
add("almix", "Two Songs", "MusicAlbum", AlbumArtist="The Testers", ProductionYear=2026)
for n, (i, t, s) in enumerate([("mixa", "Leaving", 76), ("mixb", "Arriving", 70)]):
    add(i, t, "Audio", Artists=["The Testers"], AlbumArtist="The Testers", Album="Two Songs", AlbumId="almix", AlbumPrimaryImageTag="t", IndexNumber=n+1, RunTimeTicks=s*10000000, ImageTags={})
add("ar0", "The Examples", "MusicArtist")
add("pl0", "Road trip", "Playlist", ChildCount=5)
VIEWS = [{"Id": "v1", "Name": "Movies", "Type": "CollectionFolder", "CollectionType": "movies", "ImageTags": {"Primary": "t"}}, {"Id": "v2", "Name": "Shows", "Type": "CollectionFolder", "CollectionType": "tvshows", "ImageTags": {"Primary": "t"}},
         {"Id": "v3", "Name": "Music", "Type": "CollectionFolder", "CollectionType": "music", "ImageTags": {"Primary": "t"}}]
class H(BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"
    def log_message(self, *a): pass
    def out(self, b, t="application/json", code=200, extra={}):
        if not isinstance(b, bytes): b = json.dumps(b).encode()
        self.send_response(code); self.send_header("Content-Type", t); self.send_header("Content-Length", str(len(b)))
        for k, v in extra.items(): self.send_header(k, v)
        self.end_headers()
        if self.command != "HEAD": self.wfile.write(b)
    def file(self, name, t):
        b = open(os.path.join(D, name), "rb").read(); m = re.match(r"bytes=(\d+)-(\d*)", self.headers.get("Range", ""))
        if m:
            a = int(m[1]); z = min(int(m[2] or len(b)-1), len(b)-1)
            return self.out(b[a:z+1], t, 206, {"Accept-Ranges": "bytes", "Content-Range": f"bytes {a}-{z}/{len(b)}"})
        self.out(b, t, 200, {"Accept-Ranges": "bytes"})
    def go(self):
        u = urllib.parse.urlparse(self.path); p = u.path; q = {k: v[0] for k, v in urllib.parse.parse_qs(u.query).items()}
        body = self.rfile.read(int(self.headers.get("Content-Length") or 0))
        if "/Images/" not in p: LOG.write(f"{self.command} {p} {u.query[:160]} {body[:140].decode('utf8', 'replace') if 'Authenticate' not in p else ''}\n")
        L = lambda x: self.out({"Items": x, "TotalRecordCount": len(x)})
        of = lambda *t: [i for i in items.values() if i["Type"] in t]
        if p == "/System/Info/Public": return self.out({"ServerName": "Pretend"})
        if p == "/Users/AuthenticateByName": return self.out({"AccessToken": "pretend", "User": {"Id": "u1", "Name": "Tester"}})
        if "/hls/" not in p and 'pretend' not in self.headers.get("Authorization", "") + self.headers.get("X-Emby-Token", "") + u.query and "/Images/" not in p: return self.out({}, code=401)
        if p.startswith("/api/together/"): return self.out(*(lambda j, code: (j, "application/json", code))(*together.handle(p[14:], self.command, urllib.parse.parse_qs(u.query), {"Id": "u1", "Name": "Tester"}, json.loads(body or b"{}"))))
        if p == "/api/remote/poll": return self.out(remote.poll("u1", q["dev"], int(q["ver"]), int(q["rooms"])))
        if p == "/api/match" and self.command == "GET": return self.out({"rooms": [{"code": "ABCDE", "host": "Robin", "kids": True, "count": 8}]})
        if p.startswith("/api/match"): return self.out({"code": "ABCDE", "items": [f"m{n}" for n in range(8)], "kids": True, "people": [{"name": "Tester", "done": 1, "me": True}, {"name": "Robin", "done": 3, "me": False}], "mine": {"m0": True}, "matches": ["m0"]})
        if p == "/api/theme": return self.out({"theme": os.environ.get("THEME", ""), "home": os.environ.get("HOMEPAGE", ""), "pals": ["one", "two", "three", "four"] if os.environ.get("THEME") == "baby" else []})
        if re.match(r"/api/theme/(pal/\w+|logo|hero|loader)$", p): return self.file("pal.png", "image/png")
        if p == "/api/imports": return self.out({"imports": []})
        if p == "/api/import/spotify":
            return self.out({"id": "0123456789012345678901", "name": "Weekend favourites", "kind": "playlist",
                             "tracks": [{"title": "Morning Static", "lib": "au00"},
                                        {"title": "Online Tune", "yt": {"videoId": "abc", "title": "Online Tune", "artists": ["Web Band"]}},
                                        {"title": "Paper Boats", "lib": "au01"},
                                        {"title": "Unreleased", "artists": ["The Examples"]}]})
        if p == "/api/music-filter": return self.out({"enabled": True})
        if p == "/api/search": return self.out({"results": [{"videoId": "abc", "title": "Online Tune", "artists": ["Web Band"], "album": "", "duration": 8, "thumb": "", "explicit": False}, {"videoId": "abd", "title": "Rude Tune", "artists": ["Web Band"], "duration": 8, "explicit": True}]})
        if p == "/api/catalog":
            card = lambda kind, n, title, **k: {"id": f"{kind}{n}", "title": title, "kind": kind, "thumb": "", "artist": "", "year": None, **k}
            found = {"artists": [card("artist", n, t) for n, t in enumerate(["Web Band", "Web Band Tribute"])],
                     "albums": [card("album", n, f"Web Album {n + 1}", artist="Web Band", year="2024", explicit=n == 1) for n in range(3)]}
            if q["kind"] in found: return self.out({"results": found[q["kind"]]})
            return self.out({"title": "Web Band", "thumb": "", "artist": "", "partial": False, "albums": found["albums"], "singles": [card("album", 9, "Web Single", year="2025")],
                             "tracks": [{"videoId": f"web{n}", "title": f"Web Song {n + 1}", "artists": ["Web Band"], "album": "Web Album 1", "duration": 8, "thumb": "", "explicit": n == 2, "artistId": "artist0", "albumId": "album0"} for n in range(30)]})
        # A real transition between the two test songs, made by server/render.py.
        if p == "/api/mixlive":
            if (q.get("from"), q.get("to")) != ("mixa", "mixb"): return self.out({"error": "no mix"}, code=500)
            return self.out(open(os.path.join(D, "mix.flac"), "rb").read(), "audio/flac", 200, {"X-Mix": json.dumps({"aFrom": 65.522, "bAt": 6.0, "bEnd": 24.0, "dur": 30.0})})
        if p == "/api/subtitles":
            self.send_response(200); self.send_header("Content-Type", "text/event-stream"); self.send_header("Connection", "close"); self.end_headers(); self.close_connection = True
            self.wfile.write(b"event: ready\ndata: {}\n\n")
            for s in range(0, 200, 4): self.wfile.write(f'data: {json.dumps({"s": s, "e": s+3.8, "t": f"Test subtitle at {s} seconds"})}\n\n'.encode())
            return self.wfile.write(b'event: end\ndata: {"to": 300}\n\n')
        m = re.match(r"/Items/(\w+)/Images/(\w+)", p)
        if m: return self.file(("w" if m[2] in ("Backdrop", "Thumb") or m[1][0] == "e" else "q" if m[1][:2] in ("al", "ar", "pl", "au") else "p") + str(sum(map(ord, m[1])) % 4) + ".jpg", "image/jpeg")
        if p == "/api/stream/abc": # away for a few seconds, like the real service when it restarts
            H.back = getattr(H, "back", None) or time.time() + 6
            return self.out({"error": "restarting"}, code=502) if time.time() < H.back else self.file("song.m4a", "audio/mp4")
        if p == "/api/stream/abd": return self.file("song.m4a", "audio/mp4")
        if p.startswith("/Audio/mix") and "/Lyrics" not in p: return self.file("mixa.m4a", "audio/mp4") if "mixa" in p else self.file("mixb.mp3", "audio/mpeg")
        if p.startswith("/Audio/") and p.endswith("/universal"): return self.file("song.m4a", "audio/mp4")
        if p.endswith("/Lyrics"): return self.out({"Lyrics": [{"Text": f"Made-up line number {n}", "Start": n*15000000+1000000} for n in range(60)]})
        m = re.match(r"/Videos/\w+/hls/([\w.]+)$", p)
        if m: return self.file("hls/" + m[1], "application/vnd.apple.mpegurl" if m[1].endswith("m3u8") else "video/mp4")
        if re.match(r"/Videos/\w+/stream", p): return self.file("tv.mp4" if os.environ.get("LONG") else "film.mp4", "video/mp4")
        m = re.match(r"/Items/(\w+)/PlaybackInfo", p)
        if m: return self.out({"PlaySessionId": "ps", "MediaSources": [{**items[m[1]]["MediaSources"][0], "SupportsDirectPlay": m[1] != "m1", "SupportsDirectStream": m[1] != "m1", "ETag": "e", **({"TranscodingUrl": "/Videos/m1/hls/master.m3u8?api_key=pretend"} if m[1] == "m1" else {})}]})
        if self.command in ("POST", "DELETE"): return self.out(b"", code=204)
        if p == "/UserViews": return L(VIEWS)
        if p == "/UserItems/Resume": return L([items["m0"]])
        if p == "/Shows/NextUp": return L([items["e11"]])
        if p.endswith("/Seasons"): return L([items["se1"], items["se2"]])
        if p.endswith("/Episodes"):
            e = [i for i in of("Episode") if q.get("SeasonId") in (None, i["SeasonId"])]
            if "StartItemId" in q: k = [x["Id"] for x in e].index(q["StartItemId"]); e = e[k:k+2]
            return L(e)
        if p == "/Genres": return L([{"Id": "g1", "Name": "Drama", "Type": "Genre"}, {"Id": "g2", "Name": "Animation", "Type": "Genre"}])
        if p == "/Items/Latest": return self.out({"v1": of("Movie"), "v2": of("Series"), "v3": of("MusicAlbum")}.get(q.get("ParentId"), []))
        if p.endswith("/Similar"): return L(of("Movie")[2:])
        if p == "/Artists/AlbumArtists": return L(of("MusicArtist") if q.get("StartIndex") == "0" else [])
        if p == "/Artists": return L([i for i in of("MusicArtist") if q.get("searchTerm", "").lower() in i["Name"].lower()])
        if p.startswith("/Playlists/"): return L(of("Audio")[:5])
        if p == "/Items":
            if q.get("Ids"): return L([items[i] for i in q["Ids"].split(",") if i in items])
            r = of(*q.get("IncludeItemTypes", "Movie").split(","))
            if q.get("ParentId", "").startswith("al"): r = [i for i in r if i.get("AlbumId") == q["ParentId"]]
            for k in ("ArtistIds", "AlbumArtistIds"):
                if k in q: r = [i for i in r if i.get("AlbumArtist") in [items[a]["Name"] for a in q[k].split("|")]]
            if "searchTerm" in q: r = [i for i in r if q["searchTerm"].lower() in i["Name"].lower()]
            s = int(q.get("StartIndex", 0)); return L(r[s:s+int(q.get("Limit", 500))])
        m = re.match(r"/Items/(\w+)$", p)
        if m and m[1] in items: return self.out(items[m[1]])
        LOG.write(f"   404 {p}\n"); self.out({}, code=404)
    do_GET = do_POST = do_DELETE = do_HEAD = go
def friend():
    """Robin, watching along: joins the app's room and presses things, or has a room open already (FRIEND=host)."""
    me, dev = {"Id": "u2", "Name": "Robin"}, "robin"
    do = lambda what, **k: together.act(dev, {"code": code, "do": what, **k})
    host = os.environ["FRIEND"] == "host"
    if host: code = together.create(me, dev, {"item": {"id": "m3", "title": "Northbound", "sub": "2018", "dur": 90}, "pos": 0})["code"]
    else:
        while not together._rooms: time.sleep(0.2)
        time.sleep(4); code = next(iter(together._rooms)); together.join(me, dev, {"code": code})
    began, todo, said = time.time(), [] if host else [(12, "pause", {}), (17, "play", {}), (25, "seek", {"pos": 45}), (29, "react", {"emoji": "🔥"}), (90, "leave", {})], 0
    while True:
        r = do("beat", gap=0.0)
        if r["st"]["wait"]: do("ready", seq=r["st"]["seq"])
        if time.time() - said > 2:
            said = time.time(); LOG.write(f"   ROOM {[(x['name'], x['gap']) for x in r['people']]} {r['st']}\n")
        while todo and time.time() - began > todo[0][0]:
            _, what, k = todo.pop(0); LOG.write(f"   ROBIN {what} {k}\n")
            if what == "leave": return together.leave(dev, {"code": code})
            do(what, **k)
        time.sleep(0.2)
class Server(ThreadingHTTPServer):
    def server_bind(self):   # the usual one looks up this machine's name first, which can take a Mac half a minute
        socketserver.TCPServer.server_bind(self); self.server_name, self.server_port = self.server_address
server = Server(("127.0.0.1", 8123), H)
if os.environ.get("FRIEND"): threading.Thread(target=friend, daemon=True).start()
server.serve_forever()
