"""Marquee music service: instant YouTube Music search + streaming, and
"Add to NAS" (Lidarr first, YouTube download as fallback).

Runs next to the Marquee web app; nginx proxies /api/ to it.
All settings come from environment variables (never commit real values):
  JELLYFIN_URL     e.g. http://jellyfin:8096 (used to check sign-ins)
  MUSIC_DIR        folder Jellyfin's music library scans (default /music)
  LIDARR_URL, LIDARR_API_KEY   optional; Lidarr is tried first when set
  MUSIC_UID, MUSIC_GID         owner for downloaded files (default 568)
  PORT             default 8080
"""
import json, os, re, sys, time, threading, traceback, urllib.request, urllib.parse, urllib.error
from http.server import ThreadingHTTPServer, BaseHTTPRequestHandler

import yt_dlp
from ytmusicapi import YTMusic

JF = os.environ.get("JELLYFIN_URL", "").rstrip("/")
MUSIC_DIR = os.environ.get("MUSIC_DIR", "/music")
LIDARR = os.environ.get("LIDARR_URL", "").rstrip("/")
LIDARR_KEY = os.environ.get("LIDARR_API_KEY", "")
UID, GID = int(os.environ.get("MUSIC_UID", "568")), int(os.environ.get("MUSIC_GID", "568"))
PORT = int(os.environ.get("PORT", "8080"))
CODE_MTIME = os.path.getmtime(__file__)
MIXER_FILE = os.path.join(os.path.dirname(os.path.abspath(__file__)), "mixer.py")
MIXER_MTIME = os.path.getmtime(MIXER_FILE)
_HERE = os.path.dirname(os.path.abspath(__file__))
def _code_stamp():
    """Modification times of every .py file next to this one (restart when any changes)."""
    out = {}
    for f in os.listdir(_HERE):
        if f.endswith(".py"):
            try: out[f] = os.path.getmtime(os.path.join(_HERE, f))
            except OSError: pass
    return out
CODE_STAMP = _code_stamp()
WRAPPED_DIR = os.environ.get("WRAPPED_DIR", "/app/data/wrapped")
IMPORTS_DIR = os.environ.get("IMPORTS_DIR", "/app/data/imports")
THEME_DIR = os.environ.get("THEME_DIR", "/app/data/theme")
LOOKS_FILE = os.environ.get("LOOKS_FILE", "/app/data/looks.json")

ytm = YTMusic()
_lock = threading.Lock()
_auth_cache = {}      # token -> (expires, user)
_search_cache = {}    # query -> (expires, results)
_url_cache = {}       # videoId -> (expires, url, mime, size)
jobs = {}             # (userId, videoId) -> job dict

def log(*a):
    print(time.strftime("%H:%M:%S"), *a, flush=True)

# ---------- auth: any valid Jellyfin sign-in may use this ----------
def check_token(token):
    if not token or not JF:
        return None
    now = time.time()
    hit = _auth_cache.get(token)
    if hit and hit[0] > now:
        return hit[1]
    req = urllib.request.Request(JF + "/Users/Me", headers={
        "Authorization": f'MediaBrowser Client="Marquee", Device="music-service", DeviceId="marquee-music", Version="1.0", Token="{token}"'})
    try:
        with urllib.request.urlopen(req, timeout=6) as r:
            user = json.load(r)
    except Exception:
        user = None
    _auth_cache[token] = (now + (600 if user else 30), user)
    return user

# ---------- search ----------
def thumb(t):
    th = t.get("thumbnails") or []
    if not th:
        return ""
    u = th[-1]["url"]
    return re.sub(r"=w\d+-h\d+", "=w544-h544", u)

def look_for(user):
    """Which look a user gets: LOOKS_FILE on the NAS, {"username": {"theme": "...", "home": "..."}}. Never in the repo."""
    try:
        with open(LOOKS_FILE) as f:
            looks = {k.lower(): v for k, v in json.load(f).items()}
        v = looks.get(str(user.get("Name") or "").lower()) or {}
    except Exception:
        v = {}
    theme = str(v.get("theme") or "")
    pals = []
    if re.fullmatch(r"[a-z]{1,20}", theme):
        try:
            pals = sorted(n for n in os.listdir(os.path.join(THEME_DIR, "pals-" + theme)) if re.fullmatch(r"[a-z0-9]{1,30}", n))
        except OSError:
            pass
    return {"theme": theme, "home": str(v.get("home") or ""), "pals": pals[:40]}

def image_type(b):
    if b[:8] == b"\x89PNG\r\n\x1a\n":
        return "image/png"
    if b[:3] == b"\xff\xd8\xff":
        return "image/jpeg"
    if b[:4] == b"RIFF" and b[8:12] == b"WEBP":
        return "image/webp"
    return "image/gif" if b[:6] in (b"GIF87a", b"GIF89a") else ""

def names(item):
    return [a["name"] for a in item.get("artists") or [] if a.get("name")]


def album_of(item):
    """(name, id) of a song's album. YouTube Music gives a record in most places, just the name on album pages, or nothing."""
    album = item.get("album")
    if isinstance(album, dict):
        return album.get("name") or "", album.get("id") or ""
    return album or "", ""


def page_ids(item):
    """Ids of the album and artist pages, so the player can link straight to them."""
    artist = next((a["id"] for a in item.get("artists") or [] if a.get("id")), "")
    return {"albumId": album_of(item)[1], "artistId": artist}


FILTER_DIR = os.environ.get("MUSIC_FILTER_DIR", "/app/data/music-filter")


def music_filter(uid, enabled=None):
    if not re.fullmatch(r"[a-zA-Z0-9_-]+", uid):
        raise ValueError("Invalid user")
    path = os.path.join(FILTER_DIR, uid)
    if enabled is True:
        os.makedirs(FILTER_DIR, exist_ok=True)
        with open(path, "a"):
            pass
    elif enabled is False:
        try:
            os.unlink(path)
        except FileNotFoundError:
            pass
    return os.path.isfile(path)


def rating(item):
    explicit = item.get("isExplicit") is True or item.get("explicit") is True
    title = str(item.get("title") or "").strip()
    explicit = explicit or bool(re.search(r"[(\[]explicit(?: version)?[)\]]$", title, re.I))
    clean = item.get("isClean") is True or bool(re.search(r"[(\[]clean(?: version| edit)?[)\]]$", title, re.I))
    return {"explicit": explicit, "clean": not explicit and clean}


def catalog_card(item, kind):
    return {**(rating(item) if kind == "album" else {}), "id": item["browseId"], "title": item.get("artist") or item.get("title") or "",
            "kind": kind, "thumb": thumb(item), "artist": ", ".join(names(item)),
            "year": item.get("year")}


def catalog(kind, value):
    key = (kind, value)
    hit = _search_cache.get(key)
    if hit and hit[0] > time.time():
        return hit[1]
    if kind in ("artists", "albums"):
        results = ytm.search(value, filter=kind, limit=12)
        out = {"results": [catalog_card(x, kind[:-1]) for x in results if x.get("browseId")]}
    else:
        artist = kind == "artist"
        data = ytm.get_artist(value) if artist else ytm.get_album(value)
        title = data.get("name") or data.get("title") or ""
        out = {"title": title, "thumb": thumb(data), "artist": ", ".join(names(data)),
               "albums": [], "singles": [], "tracks": [], "partial": False}
        tracks = data.get("tracks") or []
        if artist:
            shelf = data.get("songs") or {}
            tracks = shelf.get("results") or []
            if shelf.get("browseId"):
                try:
                    tracks = ytm.get_playlist(shelf["browseId"], limit=None)["tracks"] or tracks
                except Exception:
                    out["partial"] = True
            elif tracks:
                out["partial"] = True
            for section in ("albums", "singles"):
                shelf = data.get(section) or {}
                albums = shelf.get("results") or []
                if shelf.get("params") and shelf.get("browseId"):
                    try:
                        albums = ytm.get_artist_albums(shelf["browseId"], shelf["params"], limit=None)
                    except Exception:
                        out["partial"] = True
                out[section] = [catalog_card(x, "album") for x in albums if x.get("browseId")]
        for t in tracks:
            if not t.get("videoId") or t.get("isAvailable") is False:
                continue
            out["tracks"].append({**rating(t), "videoId": t["videoId"], "title": t.get("title") or "",
                "artists": names(t) or ([title] if artist else names(data)),
                "album": album_of(t)[0] if artist else title,
                "duration": t.get("duration_seconds") or 0, "thumb": thumb(t) or out["thumb"],
                **({"albumId": page_ids(t)["albumId"], "artistId": value} if artist else
                   {"albumId": value, "artistId": page_ids(t)["artistId"] or page_ids(data)["artistId"]})})
        if not artist:
            out.update(rating(data))
            if any(t["explicit"] for t in out["tracks"]):
                out.update(explicit=True, clean=False)
    if len(_search_cache) > 500:
        _search_cache.clear()
    if not out.get("partial"):
        _search_cache[key] = (time.time() + 900, out)
    return out


def search(q):
    key = q.lower().strip()
    hit = _search_cache.get(key)
    if hit and hit[0] > time.time():
        return hit[1]
    out = []
    for r in ytm.search(q, filter="songs", limit=20):
        vid = r.get("videoId")
        if not vid:
            continue
        out.append({
            "videoId": vid,
            "title": r.get("title"),
            "artists": [a["name"] for a in (r.get("artists") or []) if a.get("name")],
            "album": album_of(r)[0],
            "duration": r.get("duration_seconds") or 0,
            "thumb": thumb(r),
            **rating(r),
            **page_ids(r),
        })
    # Leaks, remixes and unreleased songs only exist as videos: add those when no song has all the words
    words = re.findall(r"\w+", re.sub(r"['\u2019]", "", key))
    def _hits(x):
        have = set(re.findall(r"\w+", re.sub(r"['\u2019]", "", " ".join([x["title"] or "", x["album"], *x["artists"]]).lower())))
        return sum(w in have for w in words)
    if words and max((_hits(x) for x in out), default=0) < len(words):
        try:
            seen = {x["videoId"] for x in out}
            vids = [{"videoId": r["videoId"], "title": r.get("title"), "artists": names(r), "album": "",
                     "duration": r.get("duration_seconds") or 0, "thumb": thumb(r), "explicit": False}
                    for r in ytm.search(q, filter="videos", limit=10)
                    if r.get("videoId") and r["videoId"] not in seen and (r.get("duration_seconds") or 0) < 1200]
            best = max((_hits(x) for x in out), default=0)
            # videos that match more of the words go above the songs, the rest below
            out = [v for v in vids if _hits(v) > best][:6] + out + [v for v in vids if _hits(v) <= best][:6]
        except Exception as e:
            log("video search failed", str(e)[:120])
    # When a song comes as both explicit and clean, the explicit one comes first
    def _k(x):
        return (re.sub(r"\W", "", (x["title"] or "").lower()), (x["artists"] or [""])[0].lower())
    groups = {}
    for x in out:
        groups.setdefault(_k(x), []).append(x)
    out = [y for g in groups.values() for y in sorted(g, key=lambda y: not y["explicit"])]
    _search_cache[key] = (time.time() + 3600, out)
    if len(_search_cache) > 2000:
        _search_cache.clear()
    return out

# ---------- streaming ----------
YDL_STREAM = {"quiet": True, "no_warnings": True, "skip_download": True,
              "format": "140/bestaudio[ext=m4a]/bestaudio"}

_inflight = {}  # videoId -> Event, so a tap waits for a warm-up already running

def resolve(vid):
    hit = _url_cache.get(vid)
    if hit and hit[0] > time.time():
        return hit
    with _lock:
        ev = _inflight.get(vid)
        mine = ev is None
        if mine:
            ev = _inflight[vid] = threading.Event()
    if not mine:
        ev.wait(30)
        hit = _url_cache.get(vid)
        if hit and hit[0] > time.time():
            return hit
    try:
        return _resolve(vid)
    finally:
        if mine:
            with _lock:
                _inflight.pop(vid, None)
            ev.set()

# Other YouTube player clients to try when the default one is refused for a video
YDL_STREAM_ALT = dict(YDL_STREAM, extractor_args={"youtube": {"player_client": ["tv", "web_safari", "mweb", "android_vr"]}})
_alt_cache = {}  # videoId -> a stand-in videoId of the same song that does stream

def resolve_hard(vid, q=""):
    """Used when a stream failed: fresh link, then other player clients, then another upload of the same song."""
    _url_cache.pop(vid, None)
    for opts in (YDL_STREAM, YDL_STREAM_ALT):
        try:
            return _resolve(vid, opts)
        except Exception as e:
            log("resolve failed", vid, "alt" if opts is YDL_STREAM_ALT else "default", str(e)[:200])
    alt = _alt_cache.get(vid)
    cands = ([alt] if alt else []) + [r["videoId"] for r in (search(q) if q else [])[:5] if r["videoId"] not in (vid, alt)]
    for c in cands[:4]:
        try:
            hit = _resolve(c, YDL_STREAM)
        except Exception as e:
            log("stand-in failed", c, str(e)[:120])
            continue
        log("streaming stand-in", c, "for", vid)
        _alt_cache[vid] = c
        _url_cache[vid] = hit
        return hit
    return None

# Each yt-dlp lookup starts its own JS solver (deno, 200-300 MB). The service has 1 GiB,
# so never run more than two at once; bursts of them got it OOM-killed mid-mix.
_yt_slots = threading.BoundedSemaphore(2)

def _resolve(vid, opts=YDL_STREAM):
    with _yt_slots:
        hit = _url_cache.get(vid)
        if opts is YDL_STREAM and hit and hit[0] > time.time():
            return hit
        with yt_dlp.YoutubeDL(opts) as ydl:
            info = ydl.extract_info("https://music.youtube.com/watch?v=" + vid, download=False)
    # Some YouTube clients hand out links that only start working at "available_at"
    # (yt-dlp's own downloader sleeps for this too).
    wait = (info.get("available_at") or 0) - time.time()
    if wait > 0:
        time.sleep(min(wait + 0.3, 15))
    url = info["url"]
    ext = info.get("ext") or "m4a"
    mime = "audio/mp4" if ext in ("m4a", "mp4") else "audio/webm"
    m = re.search(r"[?&]expire=(\d+)", url)
    exp = int(m.group(1)) - 300 if m else time.time() + 3 * 3600
    hit = (exp, url, mime, info.get("filesize") or 0)
    _url_cache[vid] = hit
    return hit

# Warm-ups run one at a time (so a real tap always finds a free lookup slot),
# and at most 4 wait; extra ones are dropped rather than piling up.
_resolving = set()
_prepare_slot = threading.Lock()
def _safe_resolve(vid):
    try:
        with _prepare_slot:
            if not (_url_cache.get(vid) and _url_cache[vid][0] > time.time()):
                resolve(vid)
    except Exception as e:
        log("prepare failed", vid, e)
    finally:
        with _lock:
            _resolving.discard(vid)

def prepare(vid):
    with _lock:
        if vid in _resolving or vid in _inflight or len(_resolving) >= 4:
            return
        _resolving.add(vid)
    threading.Thread(target=_safe_resolve, args=(vid,), daemon=True).start()

# ---------- auto mix analysis ----------
import mixer
import albums
import covers
import music_scope
import movie_index
import subtitles
_analysis_slots = threading.Semaphore(1)  # ~450 MB peak each; the music service has 1 GiB

def analyze_src(src, token):
    if src.startswith("yt:"):
        vid = src[3:]
        url_fn = lambda: resolve(vid)[1]
        headers = {"User-Agent": "Mozilla/5.0"}
    else:
        url_fn = lambda: f"{JF}/Audio/{src}/stream?static=true&api_key={urllib.parse.quote(token)}"
        headers = None
    with _analysis_slots:
        return mixer.analyze(src, url_fn, headers)

def src_url(src, token):
    if src.startswith("yt:"):
        return resolve(src[3:])[1], {"User-Agent": "Mozilla/5.0"}
    return f"{JF}/Audio/{src}/stream?static=true&api_key={urllib.parse.quote(token)}", None

DEMO_DIR = os.environ.get("DEMO_DIR", "/app/data/demos")

def lyric_hints(qs):
    """Synced-lyrics timings the app sends: when A's singing ends and B's starts (seconds)."""
    h = {}
    for k, q in (("aVoxEnd", "av"), ("bVoxStart", "bv")):
        try:
            v = float((qs.get(q) or [""])[0])
            if 0 <= v < 3600:
                h[k] = v
        except ValueError:
            pass
    return h

def stem_plan(a, tok, plan, analysis):
    from pathlib import Path
    root = Path(MUSIC_DIR)
    if not plan.get("mix") or not re.fullmatch(r"[0-9a-fA-F]{32}", a) or not (root / ".marquee-stems").is_dir():
        return plan, None, ""
    try:
        import stems
        req = urllib.request.Request(f"{JF}/Items?ids={a}&fields=Path", headers={
            "Authorization": f'MediaBrowser Client="Marquee", Device="music-service", DeviceId="marquee-music", Version="1.0", Token="{tok}"'})
        with urllib.request.urlopen(req, timeout=2) as response:
            source = Path(json.load(response)["Items"][0]["Path"])
        index = max(i for i, name in enumerate(source.parts) if name.lower() == "music" and (root.joinpath(*source.parts[i+1:])).is_file())
        relative = Path(*source.parts[index+1:])
        if ".." in relative.parts:
            return plan, None, ""
        path = stems.location(root, relative)
        variant, stem = stems.prepare(plan, analysis, path)
        return variant, stem, ("_stem_" + path.stem[:16]) if stem else ""
    except Exception:
        return plan, None, ""


def mix_demo(a, b, tok, hints=None):
    """Render the planned A -> B transition to an mp3 (cached). Returns (path, plan)."""
    import render
    A, B = analyze_src(a, tok), analyze_src(b, tok)
    plan, stem, suffix = stem_plan(a, tok, mixer.plan(A, B, hints), A)
    os.makedirs(DEMO_DIR, exist_ok=True)
    hk = "_".join(f"{v:.1f}" for v in (hints or {}).values())
    key = re.sub(r"[^\w-]", "_", f"{a}__{b}__v{mixer.VERSION}.{mixer.PLAN_VERSION}__{hk}{suffix}")
    path = os.path.join(DEMO_DIR, key + ".mp3")
    if not os.path.exists(path):
        au, ah = src_url(a, tok)
        bu, bh = src_url(b, tok)
        with _analysis_slots:
            x, *_ = render.render(plan, au, bu, ah, bh, stem=stem)
            render.to_mp3(x, path + ".tmp.mp3")
            del x
        os.replace(path + ".tmp.mp3", path)
        # keep the folder small
        files = sorted((os.path.join(DEMO_DIR, f) for f in os.listdir(DEMO_DIR)), key=os.path.getmtime)
        for f in files[:-40]:
            try: os.remove(f)
            except OSError: pass
    return path, plan

LIVE_PRE, LIVE_POST = 6.0, 12.0

def mix_live(a, b, tok, hints=None):
    """The planned A -> B transition as one gapless clip the app plays in place of both songs.
    Returns (path, meta). It starts on unchanged A audio and ends on unchanged B audio."""
    import render
    A, B = analyze_src(a, tok), analyze_src(b, tok)
    plan, stem, suffix = stem_plan(a, tok, mixer.plan(A, B, hints), A)
    os.makedirs(DEMO_DIR, exist_ok=True)
    hk = "_".join(f"{v:.1f}" for v in (hints or {}).values())
    key = re.sub(r"[^\w-]", "_", f"live__{a}__{b}__v{mixer.VERSION}.{mixer.PLAN_VERSION}__{hk}{suffix}")
    path = os.path.join(DEMO_DIR, key + ".flac")
    mpath = path + ".json"
    if not (os.path.exists(path) and os.path.exists(mpath)):
        au, ah = src_url(a, tok)
        bu, bh = src_url(b, tok)
        with _analysis_slots:
            x, _, meta = render.render(plan, au, bu, ah, bh, pre=LIVE_PRE, post=LIVE_POST, edges=False, stem=stem)
            meta["dur"] = len(x) / render.SR
            meta["type"] = "extend" if plan.get("ext") else plan.get("type", "")
            render.to_flac(x, path + ".tmp")
            del x
        os.replace(path + ".tmp", path)
        with open(mpath, "w") as f:
            json.dump(meta, f)
        files = sorted((os.path.join(DEMO_DIR, f) for f in os.listdir(DEMO_DIR)), key=os.path.getmtime)
        for f in files[:-60]:
            try: os.remove(f)
            except OSError: pass
    with open(mpath) as f:
        return path, json.load(f)

def summary(d):
    return {k: d.get(k) for k in ("bpm", "key", "duration", "beat", "took")}

# ---------- add to NAS ----------
def safe(s):
    s = re.sub(r'[\\/:*?"<>|]+', "", s or "").strip().strip(".")
    return s[:120] or "Unknown"

def lidarr(path, method="GET", body=None):
    req = urllib.request.Request(LIDARR + "/api/v1" + path, method=method,
                                 data=json.dumps(body).encode() if body is not None else None,
                                 headers={"X-Api-Key": LIDARR_KEY, "Content-Type": "application/json"})
    with urllib.request.urlopen(req, timeout=20) as r:
        t = r.read()
        return json.loads(t) if t else None

def try_lidarr(job):
    """Ask Lidarr for the album this song is on. Returns a message, or None if Lidarr can't help."""
    if not (LIDARR and LIDARR_KEY and job.get("album") and job.get("artist")):
        return None
    try:
        lidarr("/system/status")
    except Exception:
        return None  # Lidarr is off or unreachable
    term = f'{job["artist"]} {job["album"]}'
    found = lidarr("/album/lookup?term=" + urllib.parse.quote(term)) or []
    norm = lambda s: re.sub(r"\W+", "", (s or "").lower())
    album = next((a for a in found if norm(a.get("title")) == norm(job["album"])
                  and norm(job["artist"]) in norm((a.get("artist") or {}).get("artistName"))), None)
    if not album:
        return None
    if album.get("id"):  # already in Lidarr: just search for it
        lidarr("/command", "POST", {"name": "AlbumSearch", "albumIds": [album["id"]]})
        return "Lidarr is searching for the album"
    roots = lidarr("/rootfolder") or []
    qps = lidarr("/qualityprofile") or []
    mps = lidarr("/metadataprofile") or []
    if not (roots and qps and mps):
        return None
    artist = album["artist"]
    if not artist.get("id"):
        artist.update({"qualityProfileId": qps[0]["id"], "metadataProfileId": mps[0]["id"],
                       "rootFolderPath": roots[0]["path"], "monitored": True,
                       "monitorNewItems": "none", "addOptions": {"monitor": "none", "searchForMissingAlbums": False}})
    album.update({"monitored": True, "artist": artist, "addOptions": {"searchForNewAlbum": True}})
    lidarr("/album", "POST", album)
    return "Lidarr is searching for the album"

def yt_download(job, root_dir):
    artist = safe(job.get("artist") or "Unknown Artist")
    album = safe(job.get("album") or "Singles")
    folder = os.path.join(root_dir, artist, album)
    os.makedirs(folder, exist_ok=True)
    title = safe(job.get("title") or job["videoId"])
    opts = {
        "quiet": True, "no_warnings": True, "noprogress": True,
        "format": "bestaudio[acodec=opus]/bestaudio",
        "outtmpl": os.path.join(folder, title + ".%(ext)s"),
        "writethumbnail": True,
        "postprocessors": [
            {"key": "FFmpegExtractAudio", "preferredcodec": "opus"},
            {"key": "FFmpegMetadata", "add_metadata": True},
            {"key": "EmbedThumbnail"},
        ],
    }
    with yt_dlp.YoutubeDL(opts) as ydl:
        ydl.download(["https://music.youtube.com/watch?v=" + job["videoId"]])
    tag(folder, title, job)
    try:
        # yt-dlp attached the video's still picture: swap it for the real album cover
        if not covers.new_song(ytm, os.path.join(folder, title + ".opus"), job):
            log("no certain cover match for", job["videoId"])
    except Exception as e:
        log("cover lookup failed", job["videoId"], str(e)[:120])
    for root, dirs, files in os.walk(os.path.join(root_dir, artist)):
        for n in dirs + files:
            try:
                os.chown(os.path.join(root, n), UID, GID)
            except Exception:
                pass
    try:
        os.chown(os.path.join(root_dir, artist), UID, GID)
    except Exception:
        pass
    return f"Saved to {artist}/{album}"

def tag(folder, title, job):
    """Write proper title/artist/album tags (yt-dlp's own use the video's names)."""
    try:
        import mutagen
        for n in os.listdir(folder):
            if n.startswith(title + ".") and not n.endswith((".jpg", ".webp", ".png", ".part")):
                f = mutagen.File(os.path.join(folder, n), easy=True)
                if f is None:
                    continue
                f["title"] = job.get("title") or title
                if job.get("artist"):
                    f["artist"] = job["artist"]
                    f["albumartist"] = job["artist"]
                f["album"] = job.get("album") or "Singles"
                if n.endswith(".opus") and (job.get("explicit") or job.get("clean")):
                    f["ITUNESADVISORY"] = "1" if job.get("explicit") else "2"
                f.save()
    except Exception as e:
        log("tagging failed", e)

def refresh_jellyfin(token):
    if not JF:
        return
    try:
        req = urllib.request.Request(JF + "/Library/Refresh", method="POST", headers={
            "Authorization": f'MediaBrowser Client="Marquee", Device="music-service", DeviceId="marquee-music", Version="1.0", Token="{token}"'})
        urllib.request.urlopen(req, timeout=10).read()
    except Exception:
        pass  # non-admins can't trigger a scan; Jellyfin's own scan picks it up later

_add_slots = threading.Semaphore(1)  # a whole imported playlist queues up here, one at a time (memory)

def run_add(job, token, uid):
    with _add_slots:
        _run_add(job, token, uid)

def _run_add(job, token, uid, bulk=False):
    try:
        job["state"] = "working"
        root_dir = music_scope.destination(MUSIC_DIR, uid)
        msg = None
        try:
            msg = None if bulk or root_dir != MUSIC_DIR else try_lidarr(job)
        except Exception as e:
            log("lidarr failed", e)
        if msg:
            job["via"] = "lidarr"
            # Lidarr can take a while; also grab the YouTube copy so it's on the NAS right away
            job["message"] = msg + ", and saving the YouTube copy now"
        job["message"] = (job.get("message") or "Downloading from YouTube")
        out = yt_download(job, root_dir)
        if bulk:
            target = os.path.join(root_dir, safe(job["artist"]), safe(job["album"]), safe(job["title"] or job["videoId"]) + ".opus")
            if not os.path.isfile(target) or not os.path.getsize(target):
                raise RuntimeError("Missing audio output")
        else:
            refresh_jellyfin(token)
        job.update(state="done", message=(msg + ". " if msg else "") + out)
    except Exception as e:
        traceback.print_exc()
        job.update(state="error", message=str(e)[:300])

def batch_adder(tok, uid):
    hide = music_filter(uid)
    library = None

    def add(t):
        nonlocal library
        if hide and t.get("explicit"):
            return "skipped"
        import spotify
        if library is None:
            try:
                library = spotify.library_index(JF, tok, uid)
            except Exception:
                library = {}
        vid = t["videoId"]
        artist = next(iter(t["artists"]), "Unknown Artist")
        album = t.get("album") or "Singles"
        folder = os.path.join(music_scope.destination(MUSIC_DIR, uid), safe(artist), safe(album))
        target = os.path.join(folder, safe(t["title"] or vid) + ".opus")
        owned = bool(spotify.norm(t["title"])) and any(artist.casefold() in {a.casefold() for a in c["artists"]} and
                    (not t["duration"] or not c["duration"] or abs(t["duration"] - c["duration"]) <= 4)
                    for c in library.get(spotify.norm(t["title"]), []))
        if owned or (os.path.isfile(target) and os.path.getsize(target) > 0):
            return "skipped"
        if t.get('retry'):
            import nas_batch
            try:
                replacement = nas_batch.alternate(t, search(artist + " " + t["title"]))
                if replacement:
                    vid = replacement
            except Exception:
                pass
        with _add_slots:
            with _lock:
                if jobs.get((uid, vid), {}).get("state") in ("queued", "working", "done"):
                    return "skipped"
                j = jobs[uid, vid] = dict(videoId=vid, title=t["title"], artist=artist, album=album, explicit=t.get("explicit"), clean=t.get("clean"),
                                     state="queued", message="Queued", at=time.time())
            _run_add(j, tok, uid, bulk=True)
            if j["state"] == "error":
                t["error"] = j["message"]
            return "saved" if j["state"] == "done" else "failed"
    return add


# ---------- http ----------
# Movie compatibility mode. Only the loopback reader sees upstream URLs.
import math, secrets, subprocess, shutil
_movie_sessions = {}
_movie_slots = threading.BoundedSemaphore(2)
_movie_lock = threading.Lock()
_SEG = 2
_AHEAD = 32 // _SEG
_WINDOW = _AHEAD + 16 // _SEG

class MovieError(Exception):
    """Only fixed public error codes may cross the playback API."""
    pass

class ResolvedMovie(Exception):
    # Internal control flow only. Never log the signed destination.
    pass

class MovieRedirect(urllib.request.HTTPRedirectHandler):
    def redirect_request(self, req, fp, code, msg, headers, newurl):
        dest = urllib.parse.urlsplit(newurl)
        if dest.hostname == "torrentio.strem.fun" and dest.path.startswith("/videos/"):
            message = dest.path.split("/")[-1]
            for prefix, code in (("failed_access", "account"), ("blocked_access", "account"),
                                 ("limits_exceeded", "limit"), ("failed_rar", "archive"),
                                 ("downloading", "pending")):
                if message.startswith(prefix):
                    raise MovieError(code)
            raise MovieError("unavailable")
        if dest.scheme != "https" or not re.fullmatch(r"(?:[a-zA-Z0-9-]+\.)*real-debrid\.com(?::443)?", dest.netloc):
            raise MovieError("redirect")
        if req.host == "torrentio.strem.fun":
            fp.close()
            raise ResolvedMovie(newurl)
        return super().redirect_request(req, fp, code, msg, headers, newurl)

def movie_open(url, headers):
    req = urllib.request.Request(url, headers={**headers, "User-Agent": "Marquee/1.0 (movie playback)"})
    try:
        return urllib.request.build_opener(MovieRedirect()).open(req, timeout=18)
    except urllib.error.HTTPError as err:
        err.close()
        if err.code == 429:
            raise MovieError("limit") from None
        if err.code in (401, 403):
            raise MovieError("denied") from None
        raise MovieError("unavailable") from None
    except (urllib.error.URLError, TimeoutError):
        raise MovieError("connection") from None

class MovieReader(BaseHTTPRequestHandler):
    def log_message(self, *args):
        pass

    def do_GET(self):
        if self.path != self.server.secret:
            return self.send_error(404)
        try:
            headers = {"Range": self.headers.get("Range", "bytes=0-")}
            with movie_open(self.server.media, headers) as response:
                if response.status not in (200, 206):
                    return self.send_error(502)
                self.send_response(response.status)
                for name in ("Content-Length", "Content-Range", "Accept-Ranges"):
                    if response.headers.get(name):
                        self.send_header(name, response.headers[name])
                self.end_headers()
                shutil.copyfileobj(response, self.wfile, 65536)
        except Exception:
            self.close_connection = True

def movie_process(url, args, timeout, pump=None):
    # Keep private links out of process arguments, stderr and access logs.
    with ThreadingHTTPServer(("127.0.0.1", 0), MovieReader) as reader:
        reader.secret = "/" + secrets.token_hex(24)
        reader.media = url
        threading.Thread(target=reader.serve_forever, args=(0.05,), daemon=True).start()
        try:
            cmd = [args[0], "-v", "error", "-protocol_whitelist", "http,tcp",
                   "-format_whitelist", "matroska,webm,mov,mp4,m4a,3gp,3g2,mj2,mpegts"]
            local = "http://127.0.0.1:%d%s" % (reader.server_port, reader.secret)
            cmd.extend(local if arg == "INPUT" else arg for arg in args[1:])
            if pump:
                return pump(cmd)
            return subprocess.run(cmd, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL,
                                  timeout=timeout, check=True).stdout
        finally:
            reader.shutdown()

def movie_probe(source, strict, key=None):
    if not re.fullmatch(r"https://torrentio\.strem\.fun/resolve/realdebrid/[^\s#]+", source):
        raise MovieError("link")
    # Let the probe or encoder open the video once, without a throwaway range download.
    try:
        with movie_open(source, {"Range": "bytes=0-"}) as r:
            url = r.geturl()
    except ResolvedMovie as result:
        url = result.args[0]
    if url == source or not urllib.parse.urlsplit(url).hostname.endswith(".real-debrid.com"):
        raise MovieError("unavailable")
    cached = movie_index.cached_probe(key)
    if cached:
        return (url, *cached)
    probe = json.loads(movie_process(url, ["ffprobe", "-show_entries",
        "format=duration:stream=index,codec_type,height,channels:stream_tags=language,title,handler_name,stereo_mode:stream_disposition:stream_side_data=side_data_type,type", "-of", "json", "INPUT"], 18))
    for stream in probe["streams"]:
        if stream.get("codec_type") != "video":
            continue
        mode = stream.get("tags", {}).get("stereo_mode", "mono").lower()
        if mode not in ("mono", "2d", "0") or any(
            side.get("side_data_type") == "Stereo 3D" and side.get("type") != "2D"
            for side in stream.get("side_data_list", [])
        ):
            raise MovieError("stereo")
    duration = float(probe["format"]["duration"])
    if not 60 < duration < 43200:
        raise ValueError()
    selected = movie_index.select_audio(probe["streams"], strict)
    if selected is None:
        raise MovieError("audio")
    audio_index, lang = selected
    height = max((s.get("height", 0) for s in probe["streams"] if s["codec_type"] == "video"), default=0)
    return url, duration, audio_index, height, lang if re.fullmatch("[a-z]{2,3}", lang) else "und"

# One encoder per active playback. Publish complete segments atomically and
# keep a small sliding window so duplicate requests do not restart FFmpeg.
import tempfile, signal
from pathlib import Path

_encoders = threading.BoundedSemaphore(2)

class MovieWindow:
    def __init__(self, media, identity=None, quality="auto"):
        self.url, self.duration, self.audio, self.height, self.language = media
        self.identity = identity
        self.quality = quality
        self.closed = False
        self.lock = threading.Lock()
        self.worker = None
        self.chunks = {}
        self.last = 0
        self.requested = 0

    def close(self):
        with self.lock:
            self.closed = True
            if self.worker:
                self.worker.set()
            self.chunks.clear()

    def read(self, index):
        deadline = time.monotonic() + 48
        while time.monotonic() < deadline:
            with self.lock:
                if self.closed:
                    raise MovieError("closed")
                self.last = time.monotonic()
                # Late requests for cached chunks must not move the encoder backwards.
                if index not in self.chunks or index > self.requested:
                    self.requested = index
                if index in self.chunks:
                    return self.chunks[index]
                if self.worker and (index < self.first or index > self.next_index + _AHEAD):
                    self.worker.set()  # Seek outside the current window.
                elif not self.worker:
                    if not _encoders.acquire(timeout=1):
                        raise MovieError("busy")
                    self.chunks.clear()
                    self.requested = self.first = self.next_index = index
                    self.worker = threading.Event()
                    threading.Thread(target=self.run, args=(index, self.worker), daemon=True).start()
                worker = self.worker
            time.sleep(0.1)
            with self.lock:
                if worker is not self.worker and not worker.is_set() and index not in self.chunks:
                    raise MovieError("conversion")
        raise MovieError("timeout")

    def run(self, index, stop):
        width, height, rate, buffer, preset = {
            "quality": (1920, 1080, "6M", "12M", "veryfast"),
            "fast": (1280, 720, "1600k", "3200k", "veryfast"),
            "auto": (1920, 1080, "4500k", "9M", "veryfast"),
        }[self.quality]
        try:
            with tempfile.TemporaryDirectory(prefix="mq-hls-") as temp:
                args = ["ffmpeg", "-nostdin", "-threads", "3", "-ss", str(index*_SEG),
                        "-readrate", "3", "-analyzeduration", "1200000", "-probesize", "2000000", "-i", "INPUT", "-map", "0:V:0", "-map", "0:"+str(self.audio),
                        "-vf", f"scale=w='min({width},iw)':h='min({height},ih)':force_original_aspect_ratio=decrease:force_divisible_by=2",
                        "-c:v", "libx264", "-threads", "4", "-preset", preset, "-pix_fmt", "yuv420p",
                        "-profile:v", "main", "-rc-lookahead", "4", "-crf", "21", "-maxrate", rate, "-bufsize", buffer,
                        "-force_key_frames", "expr:gte(t,n_forced*%d)" % _SEG, "-flags", "+cgop",
                        "-c:a", "aac", "-ac", "2", "-ar", "48000", "-b:a", "160k",
                        "-output_ts_offset", str(index*_SEG), "-f", "hls", "-hls_time", str(_SEG),
                        "-start_number", str(index), "-hls_list_size", "4", "-hls_flags", "temp_file+independent_segments",
                        "-hls_segment_filename", temp+"/%d.ts", temp+"/out.m3u8"]
                def pump(cmd):
                    with subprocess.Popen(cmd, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL) as proc:
                        try:
                            paused = False
                            while not stop.is_set() and time.monotonic()-self.last < 50:
                                # Bound read-ahead on a paused player and avoid outrunning playback.
                                if self.next_index > self.requested + _AHEAD:
                                    if not paused:
                                        proc.send_signal(signal.SIGSTOP)
                                        paused = True
                                    stop.wait(0.1)
                                    continue
                                if paused:
                                    proc.send_signal(signal.SIGCONT)
                                    paused = False
                                part = Path(temp, str(self.next_index)+".ts")
                                done = proc.poll() is not None
                                if part.exists():
                                    data = part.read_bytes()
                                    part.unlink()
                                    if not data:
                                        break
                                    with self.lock:
                                        self.chunks[self.next_index] = data
                                        self.next_index += 1
                                        if len(self.chunks) > _WINDOW:
                                            del self.chunks[next(iter(self.chunks))]
                                        self.first = max(index, self.next_index-_WINDOW)
                                elif done:
                                    break
                                else:
                                    stop.wait(0.1)
                        finally:
                            if proc.poll() is None:
                                proc.kill()
                movie_process(self.url, args, 0, pump)
        except Exception:
            pass  # Do not log private playback URLs.
        finally:
            with self.lock:
                self.worker = None
                _encoders.release()
            # Release buffered data after playback has stopped.
            while True:
                time.sleep(30)
                with self.lock:
                    if self.worker or self.closed:
                        break
                    if time.monotonic()-self.last >= 30:
                        self.chunks.clear()
                        break

def movie_route(handler, method, path):
    now = time.monotonic()
    with _movie_lock:
        for k in list(_movie_sessions):
            if _movie_sessions[k][0] < now:
                del _movie_sessions[k]
    feedback = re.fullmatch(r"/movie/([\w-]{43})/(played|failed)", path)
    if feedback and method == "POST":
        item = _movie_sessions.get(feedback[1])
        if not item or item[1] != handler.headers.get("X-Emby-Token"):
            return handler.send_json({"error":"Expired playback"}, 403)
        window = item[2]
        movie_index.observe(window.identity, feedback[2], window.duration, window.audio,
                            window.height, window.language)
        return handler.send_json({"ok":True})
    stop = re.fullmatch(r"/movie/([\w-]{43})/stop", path)
    if stop and method == "POST":
        with _movie_lock:
            item = _movie_sessions.get(stop[1])
            if item and item[1] == handler.headers.get("X-Emby-Token"):
                del _movie_sessions[stop[1]]
                window = item[2]
                window.close()
        return handler.send_json({"ok": True})
    if path in ("/movie", "/movie/options") and method == "POST":
        token = handler.headers.get("X-Emby-Token")
        user = check_token(token)
        if not user:
            handler.close_connection = True
            return handler.send_json({"error":"Sign in again"}, 401)
        size = int(handler.headers.get("Content-Length", 0))
        if not 0 < size <= 16384:
            handler.close_connection = True
            return handler.send_json({"error":"Invalid request"}, 400)
        body = json.loads(handler.rfile.read(size))
        if path == "/movie/options":
            # Only accept a fixed provider path. No arbitrary URLs or forwarded request headers.
            config, film = body.get("config", ""), body.get("film", "")
            if not movie_index.media_kind(film) or not re.fullmatch(
                    r"[a-zA-Z0-9_=,%|.:-]{1,4096}", config) or not re.search(r"realdebrid(?:=|%3[dD])", config):
                raise MovieError("link")
            endpoint = "https://torrentio.strem.fun/" + config + "/stream/" + movie_index.media_kind(film) + "/" + film + ".json"
            try:
                with movie_open(endpoint, {"Accept":"application/json"}) as r:
                    payload = json.loads(r.read(4000000))
            except (ResolvedMovie, ValueError):
                raise MovieError("unavailable") from None
            if not isinstance(payload.get("streams"), list):
                raise MovieError("unavailable")
            return handler.send_json({"streams":payload["streams"]})
        if not _movie_slots.acquire(timeout=2):
            return handler.send_json({"error":"Server busy"}, 503)
        identity = None
        try:
            strict = body.get("strict", True)
            identity = movie_index.identity(user, body.get("film"), strict, body["source"])
            media = movie_probe(body["source"], strict, identity)
            minutes = body.get("runtime")
            if isinstance(minutes, int) and 1 <= minutes <= 720:
                if abs(media[1] - minutes*60) > max(600, minutes*12):
                    raise MovieError("runtime")
        except MovieError as exc:
            if str(exc) in ("audio", "runtime", "archive", "unavailable", "stereo"):
                movie_index.observe(identity, "failed")
            raise
        finally:
            _movie_slots.release()
        key = secrets.token_urlsafe(32)
        with _movie_lock:
            if len(_movie_sessions) >= 64:
                return handler.send_json({"error":"Server busy"}, 503)
            quality = body.get("quality", "auto")
            if quality not in ("fast", "quality", "auto"):
                quality = "auto"
            _movie_sessions[key] = (now+14400, token, MovieWindow(media, identity, quality))
        return handler.send_json({"ticket":key, "adaptive":quality == "auto"})
    match = re.fullmatch(r"/movie/([\w-]{43})/(low-)?(index\.m3u8|[0-9]{1,5}\.ts)", path)
    item = _movie_sessions.get(match[1]) if match else None
    # Opaque per-movie capability for native HLS, recheck the issuing login.
    if method not in ("GET", "HEAD") or not item or not check_token(item[1]):
        return handler.send_json({"error":"Expired playback"}, 403)
    window = item[2]
    duration = window.duration
    prefix = match[2] or ""
    if match[3] == "index.m3u8":
        mime = "application/vnd.apple.mpegurl"
        lines = ["#EXTM3U", "#EXT-X-VERSION:3", "#EXT-X-PLAYLIST-TYPE:VOD",
                 "#EXT-X-TARGETDURATION:"+str(_SEG), "#EXT-X-MEDIA-SEQUENCE:0"]
        # Let native players request the correct segment on resume, before loadedmetadata.
        start = urllib.parse.parse_qs(urllib.parse.urlsplit(handler.path).query).get("start", [""])[0]
        if re.fullmatch(r"[0-9]{1,5}", start) and 0 < int(start) < duration:
            lines.append("#EXT-X-START:TIME-OFFSET="+start+",PRECISE=YES")
        for i in range(math.ceil(duration/_SEG)):
            lines.extend(["#EXTINF:%.3f," % min(_SEG,duration-i*_SEG), prefix+"%d.ts" % i])
        data = ("\n".join(lines)+"\n#EXT-X-ENDLIST\n").encode()
    else:
        index = int(match[3][:-3])
        if index*_SEG >= duration:
            return handler.send_json({"error":"Segment unavailable"}, 404)
        # Reuse the resolved file and audio track. Only one encoder runs per ticket.
        if prefix:
            with _movie_lock:
                active = _movie_sessions.get(match[1])
                if not active:
                    return handler.send_json({"error":"Expired playback"}, 403)
                window = active[2]
                if window.quality == "auto":
                    window.close()
                    media = (window.url, duration, window.audio, window.height, window.language)
                    window = MovieWindow(media, window.identity, "fast")
                    _movie_sessions[match[1]] = (*active[:2], window)
        mime = "video/mp2t"
        try:
            data = window.read(index)
        except MovieError as exc:
            if str(exc) == "conversion":
                movie_index.observe(window.identity, "failed")
            raise
    handler.send_response(200)
    handler.send_header("Content-Type", mime)
    handler.send_header("Content-Length", str(len(data)))
    handler.send_header("Cache-Control", "private, no-store")
    handler.end_headers()
    if method == "GET":
        handler.wfile.write(data)


class H(BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"

    def log_message(self, fmt, *a):
        pass

    def send_json(self, obj, code=200):
        b = json.dumps(obj).encode()
        self.send_response(code)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(b)))
        self.send_header("Cache-Control", "no-store")
        self.cors()
        self.end_headers()
        self.wfile.write(b)

    def cors(self):
        self.send_header("Access-Control-Allow-Origin", "*")
        self.send_header("Access-Control-Allow-Headers", "Authorization, Content-Type, X-Emby-Token, Range")
        self.send_header("Access-Control-Allow-Methods", "GET, POST, PUT, DELETE, OPTIONS")
        self.send_header("Access-Control-Expose-Headers", "Content-Range, Content-Length, Accept-Ranges, X-Mix")

    def token(self, qs):
        t = self.headers.get("X-Emby-Token") or (qs.get("api_key") or [""])[0]
        if not t:
            m = re.search(r'Token="([^"]+)"', self.headers.get("Authorization", ""))
            t = m.group(1) if m else ""
        return t

    def do_OPTIONS(self):
        self.send_response(204)
        self.cors()
        self.send_header("Content-Length", "0")
        self.end_headers()

    def route(self, method):
        u = urllib.parse.urlparse(self.path)
        path = re.sub(r"^/api", "", u.path)
        qs = urllib.parse.parse_qs(u.query)
        if path == "/movie" or path.startswith("/movie/"):
            try:
                return movie_route(self, method, path)
            except MovieError as err:
                return self.send_json({"code":str(err)}, 422)
            except Exception:
                self.close_connection = True
                return self.send_json({"code":"conversion"}, 422)
        if path == "/health":
            return self.send_json({"ok": True, "movieApi": 10, "movieIndexReady": movie_index.ready(), "movieHls": bool(shutil.which("ffmpeg") and shutil.which("ffprobe")), "lidarr": bool(LIDARR and LIDARR_KEY), "yt_dlp": yt_dlp.version.__version__})
        tok = self.token(qs)
        user = check_token(tok)
        if not user:
            return self.send_json({"error": "Sign in to Marquee first"}, 401)
        try:
            if path == "/movie-index" and method == "GET":
                film = qs.get("id", [""])[0]
                if movie_index.media_kind(film):
                    return self.send_json(movie_index.details(user, film, qs.get("strict") != ["0"]))
                return self.send_json({"metas":movie_index.search(qs.get("q", [""])[0])})
            if path == "/catalog" and method == "GET":
                kind = (qs.get("kind") or [""])[0]
                value = (qs.get("q") or [""])[0].strip()
                if kind in ("artist", "album") and re.fullmatch(r"[\w-]{2,160}", value):
                    return self.send_json(catalog(kind, value))
                if kind in ("artists", "albums") and 2 <= len(value) <= 200:
                    return self.send_json(catalog(kind, value))
                return self.send_json({"error": "Invalid catalog request"}, 400)
            if path == "/subtitles" and method == "GET":
                return subtitles.serve(self, JF, tok, qs)
            if path == "/lyrics" and method == "GET":
                from lyrics import genius
                title = qs.get("title", [""])[0].strip()
                artist = qs.get("artist", [""])[0].strip()
                if not (0 < len(title) <= 200 and 0 < len(artist) <= 150):
                    return self.send_json({}, 400)
                try:
                    return self.send_json(genius(title, artist, qs.get("featured", [""])[0][:150]))
                except (OSError, ValueError, KeyError, TypeError):
                    return self.send_json({}, 503)
            if path == "/animated" and method == "GET":
                import animated
                artist, album = qs.get("artist", [""])[0].strip(), qs.get("album", [""])[0].strip()
                if not (0 < len(artist) <= 200 and 0 < len(album) <= 300):
                    return self.send_json({"id": ""})
                try:
                    return self.send_json({"id": animated.find(artist, album)})
                except Exception as e:
                    log("animated cover lookup failed", type(e).__name__, str(e)[:120])
                    return self.send_json({"id": ""}, 503)
            m = re.fullmatch(r"/animated/([0-9a-f]{24})", path)
            if m and method in ("GET", "HEAD"):
                import animated
                return animated.send(self, m.group(1), method)
            if path == "/search" and method == "GET":
                q = (qs.get("q") or [""])[0].strip()
                return self.send_json({"results": search(q) if len(q) > 1 else []})
            m = re.fullmatch(r"/analyze/((?:yt:)?[\w-]+)", path)
            if m and method == "GET":
                return self.send_json(analyze_src(m.group(1), tok))
            if path == "/clip" and method == "GET":
                return self.clip(qs, tok)
            if path == "/mixplan" and method == "GET":
                a, b = (qs.get("from") or [""])[0], (qs.get("to") or [""])[0]
                if not (re.fullmatch(r"(?:yt:)?[\w-]+", a) and re.fullmatch(r"(?:yt:)?[\w-]+", b)):
                    return self.send_json({"error": "bad ids"}, 400)
                A, B = analyze_src(a, tok), analyze_src(b, tok)
                return self.send_json({"plan": mixer.plan(A, B, lyric_hints(qs)), "a": summary(A), "b": summary(B)})
            if path == "/import/spotify" and method == "POST":
                import spotify
                n = int(self.headers.get("Content-Length") or 0)
                body = json.loads(self.rfile.read(min(n, 10000)) or b"{}")
                try:
                    return self.send_json(spotify.import_list(body.get("url", ""), JF, tok, user["Id"], search))
                except spotify.ImportError_ as e:
                    return self.send_json({"error": str(e)}, 422)
                except urllib.error.HTTPError as e:
                    return self.send_json({"error": "Spotify said no (%s). Is the playlist public?" % e.code}, 422)
            if path == "/albums" or path.startswith("/albums/"):
                return albums.handle(self, method, path, user, lambda: refresh_jellyfin(tok))
            if path == "/music-filter" and method in ("GET", "POST"):
                value = None
                if method == "POST":
                    flag = qs.get("enabled", [""])[0]
                    if flag not in ("0", "1"):
                        return self.send_json({"error": "Invalid preference"}, 400)
                    value = flag == "1"
                return self.send_json({"enabled": music_filter(user["Id"], value)})
            if path == "/theme" and method == "GET":
                return self.send_json(look_for(user))
            m = re.fullmatch(r"/theme/pal/([a-z0-9]{1,30})", path)
            if m and method == "GET":
                look = look_for(user)
                if m.group(1) not in look["pals"]:
                    return self.send_json({"error": "no picture"}, 404)
                return self.send_picture(os.path.join(THEME_DIR, "pals-" + look["theme"], m.group(1)))
            m = re.fullmatch(r"/theme/(logo|hero|loader)", path)
            if m:
                return self.theme(m.group(1), method, user)
            m = re.fullmatch(r"/imports(?:/([A-Za-z0-9]{1,40}))?", path)
            if m:
                return self.imports(m.group(1), method, user)
            if path == "/mixdemo" and method == "GET":
                a, b = (qs.get("from") or [""])[0], (qs.get("to") or [""])[0]
                if not (re.fullmatch(r"(?:yt:)?[\w-]+", a) and re.fullmatch(r"(?:yt:)?[\w-]+", b)):
                    return self.send_json({"error": "bad ids"}, 400)
                f, plan = mix_demo(a, b, tok, lyric_hints(qs))
                with open(f, "rb") as fh:
                    data = fh.read()
                self.send_response(200)
                self.send_header("Content-Type", "audio/mpeg")
                self.send_header("Content-Length", str(len(data)))
                self.send_header("Content-Disposition", 'inline; filename="marquee-mix.mp3"')
                self.send_header("X-Mix-Type", plan.get("type", ""))
                self.send_header("Cache-Control", "private, max-age=3600")
                self.cors()
                self.end_headers()
                self.wfile.write(data)
                return
            if path == "/mixlive" and method == "GET":
                a, b = (qs.get("from") or [""])[0], (qs.get("to") or [""])[0]
                if not (re.fullmatch(r"(?:yt:)?[\w-]+", a) and re.fullmatch(r"(?:yt:)?[\w-]+", b)):
                    return self.send_json({"error": "bad ids"}, 400)
                f, meta = mix_live(a, b, tok, lyric_hints(qs))
                with open(f, "rb") as fh:
                    data = fh.read()
                self.send_response(200)
                self.send_header("Content-Type", "audio/flac")
                self.send_header("Content-Length", str(len(data)))
                self.send_header("X-Mix", json.dumps(meta))
                self.send_header("Cache-Control", "private, max-age=3600")
                self.cors()
                self.end_headers()
                self.wfile.write(data)
                return
            m = re.fullmatch(r"/wrapped/(\d{4})", path)
            if m:
                return self.wrapped(m.group(1), method, user)
            m = re.fullmatch(r"/prepare/([\w-]{11})", path)
            if m:  # warm the stream link in the background so the tap plays fast
                vid = m.group(1)
                hit = _url_cache.get(vid)
                if not (hit and hit[0] > time.time()):
                    prepare(vid)
                return self.send_json({"ok": True})
            m = re.fullmatch(r"/stream/([\w-]{11})", path)
            if m and method in ("GET", "HEAD"):
                return self.stream(m.group(1), method, qs)
            if path == "/nas-batch" and method in ("GET", "POST"):
                import nas_batch
                kind, ident = qs.get("kind", [""])[0], qs.get("id", [""])[0]
                action = "status" if method == "GET" else qs.get("action", [""])[0]
                if kind not in ("album", "artist") or not re.fullmatch(r"[\w-]{2,160}", ident) or action not in ("start", "stop", "status"):
                    return self.send_json({"error": "Invalid NAS import"}, 400)
                uid = user["Id"]
                return self.send_json(*nas_batch.request((uid,kind,ident), action, catalog,
                                      batch_adder(tok, uid), lambda: refresh_jellyfin(tok)))
            if path == "/add" and method == "POST":
                n = int(self.headers.get("Content-Length") or 0)
                body = json.loads(self.rfile.read(n) or b"{}")
                vid = body.get("videoId", "")
                if not re.fullmatch(r"[\w-]{11}", vid):
                    return self.send_json({"error": "bad videoId"}, 400)
                uid = user["Id"]
                with _lock:
                    j = jobs.get((uid, vid))
                    if j and j["state"] in ("queued", "working", "done"):
                        return self.send_json(j)
                    j = jobs[uid, vid] = {"videoId": vid, "title": body.get("title"), "artist": body.get("artist"),
                                     "album": body.get("album"), **rating(body), "state": "queued", "message": "Queued", "at": time.time()}
                threading.Thread(target=run_add, args=(j, tok, uid), daemon=True).start()
                return self.send_json(j)
            m = re.fullmatch(r"/match(?:/([A-Z0-9]{5}))?", path)
            if m and method in ("GET", "POST"):
                import moviematch
                return moviematch.handle(self, method, m.group(1), qs, user)
            if path.startswith("/remote/"):
                return self.remote(path[8:], method, qs, user)
            if path.startswith("/together/"):
                import together
                n = int(self.headers.get("Content-Length") or 0)
                body = json.loads(self.rfile.read(min(n, 20000)) or b"{}") if method == "POST" else {}
                return self.send_json(*together.handle(path[10:], method, qs, user, body if isinstance(body, dict) else {}))
            if path == "/jobs":
                with _lock:
                    mine = music_scope.recent(jobs, user["Id"])
                return self.send_json({"jobs": mine})
            self.send_json({"error": "not found"}, 404)
        except Exception:
            traceback.print_exc()
            self.send_json({"error": "That didn't work just now. Please try again."}, 500)   # the details are in the log

    def remote(self, what, method, qs, user):
        """Phone <-> laptop remote control between one user's Marquee windows."""
        import remote
        uid = user["Id"]
        if what == "poll" and method == "GET":
            dev = (qs.get("dev") or [""])[0][:80]
            try:
                ver = int((qs.get("ver") or ["-1"])[0])
            except ValueError:
                ver = -1
            rooms = (qs.get("rooms") or [""])[0]
            return self.send_json(remote.poll(uid, dev, ver, int(rooms) if re.fullmatch(r"-?\d{1,9}", rooms) else None))
        if method != "POST":
            return self.send_json({"error": "not found"}, 404)
        n = int(self.headers.get("Content-Length") or 0)
        body = json.loads(self.rfile.read(min(n, 200000)) or b"{}")
        dev = str(body.get("dev") or "")[:80]
        if not dev:
            return self.send_json({"error": "no device"}, 400)
        if what == "state":
            return self.send_json({"ver": remote.report(uid, dev, body.get("name"), body.get("state"), bool(body.get("bump", True)))})
        if what == "leave":
            remote.leave(uid, dev)
            return self.send_json({"ok": True})
        if what == "cmd":
            cmd = body.get("cmd")
            if not isinstance(cmd, dict) or not cmd.get("do"):
                return self.send_json({"error": "bad command"}, 400)
            cmd["from"] = str(body.get("from") or "")[:80]
            return self.send_json({"ok": remote.command(uid, dev, cmd)})
        return self.send_json({"error": "not found"}, 404)

    def clip(self, qs, tok):
        """A short WAV cut of a song (used to loop a bar during a DJ transition)."""
        src = (qs.get("src") or [""])[0]
        try:
            start = max(0.0, float((qs.get("start") or ["0"])[0]))
            dur = min(16.0, max(0.1, float((qs.get("dur") or ["4"])[0])))
        except ValueError:
            return self.send_json({"error": "bad times"}, 400)
        if not re.fullmatch(r"(?:yt:)?[\w-]+", src):
            return self.send_json({"error": "bad src"}, 400)
        if src.startswith("yt:"):
            url = resolve(src[3:])[1]
        else:
            url = f"{JF}/Audio/{src}/stream?static=true&api_key={urllib.parse.quote(tok)}"
        import subprocess
        out = subprocess.run(["ffmpeg", "-v", "error", "-nostdin", "-ss", f"{start:.3f}", "-i", url, "-t", f"{dur:.3f}",
                              "-ac", "2", "-ar", "44100", "-f", "wav", "-"], capture_output=True, timeout=60)
        if out.returncode != 0 or not out.stdout:
            return self.send_json({"error": "clip failed"}, 502)
        self.send_response(200)
        self.send_header("Content-Type", "audio/wav")
        self.send_header("Content-Length", str(len(out.stdout)))
        self.send_header("Cache-Control", "private, max-age=3600")
        self.cors()
        self.end_headers()
        self.wfile.write(out.stdout)

    def send_picture(self, f):
        try:
            with open(f, "rb") as fh:
                data = fh.read()
        except OSError:
            return self.send_json({"error": "no picture"}, 404)
        self.send_response(200)
        self.send_header("Content-Type", image_type(data) or "application/octet-stream")
        self.send_header("Content-Length", str(len(data)))
        self.send_header("Cache-Control", "private, no-cache")
        self.send_header("X-Content-Type-Options", "nosniff")
        self.cors()
        self.end_headers()
        self.wfile.write(data)

    def theme(self, slot, method, user):
        """The owner's own theme pictures: files on the NAS, only for signed-in people, never in the repo."""
        if look_for(user)["theme"] != "kuromi":
            return self.send_json({"error": "not for this user"}, 403)
        f = os.path.join(THEME_DIR, slot)
        if method == "GET":
            return self.send_picture(f)
        if method == "PUT":
            if not (user.get("Policy") or {}).get("IsAdministrator"):
                return self.send_json({"error": "Only the owner can change the pictures"}, 403)
            n = int(self.headers.get("Content-Length") or 0)
            if not 0 < n <= 3_000_000:
                self.close_connection = True
                return self.send_json({"error": "too big"}, 413)
            data = self.rfile.read(n)
            if not image_type(data):
                return self.send_json({"error": "not a picture"}, 415)
            os.makedirs(THEME_DIR, exist_ok=True)
            with open(f + ".tmp", "wb") as fh:
                fh.write(data)
            os.replace(f + ".tmp", f)
            return self.send_json({"ok": True})
        return self.send_json({"error": "bad method"}, 405)

    def imports(self, iid, method, user):
        """Spotify imports a person saved (their own list, kept on the NAS)."""
        uid = re.sub(r"[^0-9a-fA-F]", "", user.get("Id", ""))
        if not uid:
            return self.send_json({"error": "no user"}, 400)
        d = os.path.join(IMPORTS_DIR, uid)
        os.makedirs(d, exist_ok=True)
        if not iid:
            out = []
            for f in sorted(os.listdir(d), key=lambda f: -os.path.getmtime(os.path.join(d, f))):
                try:
                    with open(os.path.join(d, f)) as fh:
                        pl = json.load(fh)
                    out.append({"id": pl.get("id"), "name": pl.get("name"), "image": pl.get("image"),
                                "count": len(pl.get("tracks") or []), "kind": pl.get("kind")})
                except Exception:
                    pass
            return self.send_json({"imports": out})
        f = os.path.join(d, iid + ".json")
        if method == "GET":
            if not os.path.exists(f):
                return self.send_json({"error": "not saved"}, 404)
            with open(f) as fh:
                return self.send_json(json.load(fh))
        if method in ("PUT", "POST"):
            n = int(self.headers.get("Content-Length") or 0)
            if n > 2_000_000:
                return self.send_json({"error": "too big"}, 413)
            pl = json.loads(self.rfile.read(n) or b"{}")
            pl["id"] = iid
            pl["savedAt"] = time.time()
            with open(f + ".tmp", "w") as fh:
                json.dump(pl, fh)
            os.replace(f + ".tmp", f)
            return self.send_json({"ok": True})
        if method == "DELETE":
            if os.path.exists(f):
                os.remove(f)
            return self.send_json({"ok": True})
        return self.send_json({"error": "bad method"}, 405)

    def wrapped(self, year, method, user):
        """A person's Wrapped is saved the first time it's made and never changes after."""
        uid = re.sub(r"[^0-9a-fA-F]", "", user.get("Id", ""))
        if not uid:
            return self.send_json({"error": "no user"}, 400)
        os.makedirs(WRAPPED_DIR, exist_ok=True)
        f = os.path.join(WRAPPED_DIR, f"{uid}-{year}.json")
        if method == "GET":
            if not os.path.exists(f):
                return self.send_json({"error": "none yet"}, 404)
            with open(f) as fh:
                return self.send_json(json.load(fh))
        if method in ("PUT", "POST"):
            if os.path.exists(f):  # first one wins
                with open(f) as fh:
                    return self.send_json(json.load(fh))
            n = int(self.headers.get("Content-Length") or 0)
            if n > 2_000_000:
                return self.send_json({"error": "too big"}, 413)
            body = json.loads(self.rfile.read(n) or b"{}")
            if not isinstance(body.get("html"), str):
                return self.send_json({"error": "bad snapshot"}, 400)
            with open(f + ".tmp", "w") as fh:
                json.dump(body, fh)
            os.replace(f + ".tmp", f)
            return self.send_json(body)
        return self.send_json({"error": "method"}, 405)

    def stream(self, vid, method, qs=None):
        qs = qs or {}
        retry = (qs.get("retry") or ["0"])[0] not in ("", "0")
        q = (qs.get("q") or [""])[0][:200]
        hit = None
        if not retry:
            try:
                hit = resolve(vid)
            except Exception as e:
                log("resolve failed", vid, str(e)[:200])
        if hit is None:
            hit = resolve_hard(vid, q)
        if hit is None:
            return self.send_json({"error": "YouTube won't stream this song right now"}, 502)
        exp, url, mime, size = hit
        headers = {"User-Agent": "Mozilla/5.0"}
        rng = self.headers.get("Range")
        if rng:
            headers["Range"] = rng
        try:
            up = urllib.request.urlopen(urllib.request.Request(url, headers=headers), timeout=20)
        except urllib.error.HTTPError as e:
            if e.code == 403:  # link expired or blocked: resolve again once
                _url_cache.pop(vid, None)
                exp, url, mime, size = resolve(vid)
                up = urllib.request.urlopen(urllib.request.Request(url, headers=headers), timeout=20)
            elif e.code == 416:
                self.send_response(416); self.cors(); self.send_header("Content-Length", "0"); self.end_headers(); return
            else:
                raise
        self.send_response(up.status)
        for h in ("Content-Length", "Content-Range", "Accept-Ranges"):
            if up.headers.get(h):
                self.send_header(h, up.headers[h])
        if not up.headers.get("Accept-Ranges"):
            self.send_header("Accept-Ranges", "bytes")
        self.send_header("Content-Type", mime)
        self.send_header("Cache-Control", "no-store")
        self.cors()
        self.end_headers()
        if method == "HEAD":
            up.close(); return
        try:
            while True:
                chunk = up.read(64 * 1024)
                if not chunk:
                    break
                self.wfile.write(chunk)
        except (BrokenPipeError, ConnectionResetError):
            pass
        finally:
            up.close()

    def do_GET(self): self.route("GET")
    def do_HEAD(self): self.route("HEAD")
    def do_POST(self): self.route("POST")
    def do_PUT(self): self.route("PUT")
    def do_DELETE(self): self.route("DELETE")

def watchdog():
    """Exit (so the container restarts) when this file changes, and once a day to pick up a fresh yt-dlp."""
    started = time.time()
    while True:
        time.sleep(30)
        try:
            if os.path.getmtime(__file__) != CODE_MTIME or os.path.getmtime(MIXER_FILE) != MIXER_MTIME or _code_stamp() != CODE_STAMP:
                if albums.busy():
                    continue  # finish tagging and moving an uploaded album first
                log("code changed, restarting"); os._exit(3)
        except FileNotFoundError:
            pass
        if time.time() - started > 86400 and time.localtime().tm_hour == 4 and not albums.busy() and not any(j["state"] == "working" for j in jobs.values()):
            log("daily restart"); os._exit(3)

if __name__ == "__main__":
    threading.Thread(target=movie_index.warm, daemon=True).start()
    threading.Thread(target=albums.resume, daemon=True).start()
    threading.Thread(target=watchdog, daemon=True).start()
    log(f"Marquee music service on :{PORT}, jellyfin={JF or 'unset'}, lidarr={'on' if LIDARR else 'off'}, yt-dlp {yt_dlp.version.__version__}")
    ThreadingHTTPServer(("0.0.0.0", PORT), H).serve_forever()
