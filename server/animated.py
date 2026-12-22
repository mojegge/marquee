"""The artist's own animated album covers.

Many albums have a short looping video as their cover. Apple Music's public album page (no sign-in, no key) links to it,
so the album is looked up with the iTunes Search API, its page is read and the loop is kept on the NAS. Nothing is
converted: the file is only repacked. Only the same artist and album count; otherwise the normal cover stays.
"""
import hashlib, json, os, re, subprocess, threading, time, urllib.parse, urllib.request

import covers

DIR = os.environ.get("ANIMATED_DIR", "/app/data/animated")
COUNTRY = os.environ.get("ANIMATED_COUNTRY", "gb")
KEEP = 4 * 1024 ** 3        # the oldest loops go when the folder grows past this
MAX_VIDEO = 40 * 1024 * 1024
NONE = ".none3"             # change it when the matching gets better, so albums that had none are looked up again
AGAIN = 14 * 86400          # look again for an album that had none
WAIT = 120                  # after an error, leave that album alone for a while
SIDE = (480, 800)           # sharp enough for a phone, small enough to load quickly
GAP = 4                     # seconds between searches: Apple turns away about a dozen a minute
_one = threading.Lock()     # one lookup at a time, the NAS is short on memory
_last = 0.0
_failed = {}

def album_name(s):
    """Without what doesn't change the cover: "- Single", a year added by a tagger, or bonus songs. Deluxe editions stay apart."""
    s = re.sub(r"\s+-\s+(?:Single|EP)\s*$", "", s or "", flags=re.I)
    return covers.norm(re.sub(r"\s*[(\[](?:(?:19|20)\d\d|bonus(?: tracks?)?(?: version| edition)?)[)\]]\s*$", "", s, flags=re.I))

def base_name(s):
    """The album whatever its edition: "Fighting Demons" for the Deluxe and the Complete Edition. Never drops "(Live)" or "(Taylor's Version)"."""
    words = r"deluxe|complete|expanded|anniversary|special edition|collector|platinum|bonus|remaster"
    old = None
    while s != old:
        old, s = s, re.sub(r"\s*(?:\((?:19|20)\d\d\)|[(\[](?:explicit|clean)[)\]]|[(\[](?![^)\]]*\b(?:live|remix|acoustic|instrumental)\b)[^()\[\]]*\b(?:%s)[^()\[\]]*[)\]])\s*$" % words, "", s or "", flags=re.I)
    return album_name(s)

def credited(name):
    """Everyone in "Young Stoner Life, Young Thug & Gunna", and the whole name for a band that has a comma or & in it."""
    return {covers.norm(x) for x in [name or "", *re.split(r",|&", name or "")]} - {""}

def key(artist, album):
    return hashlib.sha256((covers.norm(artist) + "\n" + album_name(album)).encode()).hexdigest()[:24]

def get(url, host, limit):
    u = urllib.parse.urlsplit(url)
    if u.scheme != "https" or u.hostname != host:
        raise ValueError("unexpected address")
    with urllib.request.urlopen(urllib.request.Request(url, headers={"User-Agent": "Mozilla/5.0"}), timeout=20) as r:
        if urllib.parse.urlsplit(r.url).hostname != host:
            raise ValueError("sent elsewhere")
        data = r.read(limit + 1)
    if len(data) > limit:
        raise ValueError("too big")
    return data

def itunes(what, **q):
    global _last
    time.sleep(max(0, min(GAP, _last + GAP - time.time())))
    _last = time.time()
    url = f"https://itunes.apple.com/{what}?" + urllib.parse.urlencode({**q, "entity": "album", "country": COUNTRY})
    return json.loads(get(url, "itunes.apple.com", 4 * 2 ** 20)).get("results") or []

def albums_of(artist, album):
    """What to look through. Search often leaves out an artist's biggest albums, so it is mostly used to find the artist,
    whose whole list is then fetched and kept: their next album needs no search."""
    kept = os.path.join(DIR, key(artist, "") + ".albums.json")
    try:
        if time.time() - os.stat(kept).st_mtime < AGAIN:
            with open(kept) as f:
                rows = json.load(f)
            if matches(rows, artist, album):
                return rows
    except (OSError, ValueError):
        pass
    found = itunes("search", term=f"{artist} {album}", limit=50)
    ids = list(dict.fromkeys(r.get("artistId") for r in found if covers.norm(r.get("artistName")) == covers.norm(artist)))
    rows = [r for i in ids[:2] if i for r in itunes("lookup", id=i, limit=200)]
    rows = [{k: r.get(k) for k in ("artistName", "collectionName", "collectionViewUrl")} for r in rows + found if r.get("collectionName")]
    with open(kept + ".part", "w") as f:
        json.dump(rows, f)
    os.replace(kept + ".part", kept)
    return rows

def matches(rows, artist, album):
    mine = [r for r in rows if covers.norm(artist) in credited(r.get("artistName"))]
    out = [r.get("collectionViewUrl") or "" for same in (album_name, base_name)     # this very edition first, then another one
           for r in mine if same(r.get("collectionName")) == same(album)]
    return list(dict.fromkeys(x.split("?")[0] for x in out if x))[:6]

def pages(artist, album):
    """Pages of this album: explicit, clean, and other editions, as often only one of them has the animation."""
    return matches(albums_of(artist, album), artist, album)

def loop_link(html):
    """The square loop on an album page, or ""."""
    m = re.search(r'id="serialized-server-data"[^>]*>(.*?)</script>', html, re.S)
    if not m:
        return ""
    # Only the page's own album (its first section). Other albums are shown further down.
    try:
        top = json.loads(m.group(1))["data"][0]["data"]["sections"][0]["items"][0]
        return top["videoArtwork"]["dictionary"]["motionDetailSquare"]["video"]
    except (KeyError, IndexError, TypeError):
        return ""

def pick(playlist, base):
    """The best H.264 version within SIDE (every phone and browser plays it)."""
    best = None
    for info, link in re.findall(r"^#EXT-X-STREAM-INF:(.*)\n([^#\s]\S*)", playlist, re.M):
        size, rate = re.search(r"RESOLUTION=(\d+)x(\d+)", info), re.search(r"(?<![-A-Z])BANDWIDTH=(\d+)", info)
        if not size or not rate or "avc1" not in info:
            continue
        w, h = int(size[1]), int(size[2])
        if w == h and SIDE[0] <= w <= SIDE[1] and (not best or (w, int(rate[1])) > best[0]):
            best = (w, int(rate[1])), urllib.parse.urljoin(base, link)
    return best[1] if best else ""

def save(link, dst):
    host = "mvod.itunes.apple.com"
    version = pick(get(link, host, 2 ** 20).decode(), link)
    if not version:
        return False
    text = get(version, host, 2 ** 20).decode()
    files = set(re.findall(r"^[^#\s]\S*", text, re.M))
    if "#EXT-X-KEY" in text or len(files) != 1:     # protected, or not one plain file: leave it
        return False
    data = get(urllib.parse.urljoin(version, files.pop()), host, MAX_VIDEO)
    raw, tmp = dst + ".raw", dst + ".part"
    try:
        with open(raw, "wb") as f:
            f.write(data)
        subprocess.run(["ffmpeg", "-v", "error", "-y", "-protocol_whitelist", "file", "-f", "mp4", "-i", raw, "-map", "0:v:0", "-c", "copy",
                        "-an", "-movflags", "+faststart", "-f", "mp4", tmp], check=True, timeout=60, capture_output=True)
        os.replace(tmp, dst)
    finally:
        for f in (raw, tmp):
            if os.path.exists(f):
                os.unlink(f)
    return True

def tidy():
    files = sorted((os.stat(p).st_mtime, os.path.getsize(p), p) for p in (os.path.join(DIR, n) for n in os.listdir(DIR)) if p.endswith(".mp4"))
    total = sum(f[1] for f in files)
    for _, n, p in files[:-1]:
        if total <= KEEP:
            return
        os.unlink(p)
        total -= n

def known(k):
    """True: have it. False: there is none. None: not looked yet."""
    if os.path.exists(os.path.join(DIR, k + ".mp4")):
        return True
    try:
        if time.time() - os.stat(os.path.join(DIR, k + NONE)).st_mtime < AGAIN:
            return False
    except OSError:
        pass
    if time.time() - _failed.get(k, 0) < WAIT:
        raise OSError("failed a moment ago")        # not "there is none": the app asks again later
    return None

def find(artist, album):
    """Name of the loop for this album, or ""."""
    if not covers.norm(artist) or album_name(album) in covers.LOOSE:
        return ""
    k = key(artist, album)
    have = known(k)
    if have is None:
        if not _one.acquire(timeout=30):
            raise TimeoutError("busy")
        try:
            have = known(k)         # another screen may have asked for the same album
            if have is None:
                os.makedirs(DIR, exist_ok=True)
                try:
                    have = False
                    for page in pages(artist, album):
                        link = loop_link(get(page, "music.apple.com", 4 * 2 ** 20).decode("utf-8", "replace"))
                        if link and save(link, os.path.join(DIR, k + ".mp4")):
                            have = True
                            tidy()
                            break
                    if not have:
                        open(os.path.join(DIR, k + NONE), "w").close()
                except Exception:
                    _failed[k] = time.time()
                    raise
        finally:
            _one.release()
    return k if have else ""

def send(handler, name, method):
    """The loop itself. iPhones only play a video that can be asked for in parts."""
    try:
        f = open(os.path.join(DIR, name + ".mp4"), "rb")
    except OSError:
        return handler.send_json({"error": "no animation"}, 404)
    with f:
        size = os.fstat(f.fileno()).st_size
        start, end, code = 0, size - 1, 200
        m = re.fullmatch(r"bytes=(\d*)-(\d*)", handler.headers.get("Range") or "")
        if m and (m[1] or m[2]):
            if m[1]:
                start, end = int(m[1]), min(int(m[2] or end), end)
            else:
                start = max(0, size - int(m[2]))
            code = 206 if start <= end else 416
        handler.send_response(code)
        handler.send_header("Accept-Ranges", "bytes")
        if code == 416:
            handler.send_header("Content-Range", f"bytes */{size}")
            start, end = 0, -1
        elif code == 206:
            handler.send_header("Content-Range", f"bytes {start}-{end}/{size}")
        handler.send_header("Content-Type", "video/mp4")
        handler.send_header("Content-Length", str(end - start + 1))
        handler.send_header("Cache-Control", "private, max-age=2592000")
        handler.cors()
        handler.end_headers()
        if method == "HEAD":
            return
        f.seek(start)
        left = end - start + 1
        try:
            while left > 0 and (part := f.read(min(left, 65536))):
                handler.wfile.write(part)
                left -= len(part)
        except (BrokenPipeError, ConnectionResetError):
            handler.close_connection = True
