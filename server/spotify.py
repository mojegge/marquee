"""Import a Spotify playlist or album into Marquee, no Spotify login needed.

The track list comes from Spotify's public embed page (the same one websites embed),
which carries the playlist's name, cover and up to ~100 songs. Each song is then
matched to the Jellyfin library first, and to YouTube Music for anything missing.
"""
import json, re, time, unicodedata, urllib.request
from concurrent.futures import ThreadPoolExecutor

UA = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Safari/605.1.15"


class ImportError_(Exception):
    pass


def _get(url, timeout=15):
    req = urllib.request.Request(url, headers={"User-Agent": UA, "Accept-Language": "en-GB,en;q=0.9"})
    with urllib.request.urlopen(req, timeout=timeout) as r:
        return r.geturl(), r.read().decode("utf-8", "ignore")


def parse_link(url):
    """Return (kind, id) for open.spotify.com links, spotify: URIs and spotify.link short links."""
    url = (url or "").strip()
    m = re.search(r"(playlist|album)[/:]([A-Za-z0-9]{22})", url)
    if m:
        return m.group(1), m.group(2)
    if re.match(r"https://(spotify\.link|spotify\.app\.link)/\w+", url):
        final, body = _get(url)
        m = re.search(r"(playlist|album)[/:]([A-Za-z0-9]{22})", final) or \
            re.search(r"open\.spotify\.com/(playlist|album)/([A-Za-z0-9]{22})", body)
        if m:
            return m.group(1), m.group(2)
    raise ImportError_("That doesn't look like a Spotify playlist or album link")


def _find(o, key):
    """First dict anywhere in o that has key."""
    if isinstance(o, dict):
        if key in o:
            return o
        for v in o.values():
            r = _find(v, key)
            if r is not None:
                return r
    elif isinstance(o, list):
        for v in o:
            r = _find(v, key)
            if r is not None:
                return r
    return None


def fetch(kind, sid):
    _, html = _get(f"https://open.spotify.com/embed/{kind}/{sid}")
    m = re.search(r'<script id="__NEXT_DATA__"[^>]*>(.*?)</script>', html, re.S)
    if not m:
        raise ImportError_("Spotify didn't share that list (is the playlist public?)")
    data = json.loads(m.group(1))
    ent = _find(data, "trackList")
    if not ent:
        raise ImportError_("Spotify didn't share that list (is the playlist public?)")
    image = ""
    for key in ("coverArt", "visualIdentity"):
        srcs = (_find(ent.get(key) or {}, "sources") or {}).get("sources") or []
        if not srcs:
            img = (ent.get(key) or {}).get("image") or []
            srcs = img if isinstance(img, list) else []
        if srcs:
            best = max(srcs, key=lambda s: s.get("maxWidth") or s.get("width") or 0)
            image = best.get("url") or ""
            break
    tracks = []
    for t in ent["trackList"]:
        title = (t.get("title") or "").strip()
        if not title:
            continue
        artists = [a.strip() for a in re.split(r",\s*", (t.get("subtitle") or "").replace(" ", " ")) if a.strip()]
        dur = t.get("duration") or 0
        tracks.append({"title": title, "artists": artists, "duration": round(dur / 1000) if dur > 1000 else dur})
    return {"kind": kind, "id": sid, "name": ent.get("name") or ent.get("title") or "Spotify playlist",
            "owner": ent.get("subtitle") if kind == "album" else "", "image": image, "tracks": tracks,
            "maybeMore": len(tracks) >= 100}


# ---------- matching ----------
def norm(s):
    s = unicodedata.normalize("NFKD", (s or "").lower())
    s = re.sub(r"\(.*?\)|\[.*?\]", "", s)
    s = re.sub(r"\s+-\s+.*(remaster|version|edit|mix|live|mono|stereo).*$", "", s)
    s = re.sub(r"\b(feat|ft|with)\b.*$", "", s)
    return re.sub(r"[^a-z0-9]", "", s)


def _artist_ok(want, have):
    w = [norm(a) for a in want if norm(a)]
    h = [norm(a) for a in have if norm(a)]
    return any(a and b and (a in b or b in a) for a in w for b in h)


_lib_cache = {}


def library_index(jf, token, user_id):
    hit = _lib_cache.get(user_id)
    if hit and hit[0] > time.time():
        return hit[1]
    url = f"{jf}/Users/{user_id}/Items?IncludeItemTypes=Audio&Recursive=true&Fields=Artists,AlbumArtist&EnableImages=false"
    req = urllib.request.Request(url, headers={"X-Emby-Token": token})
    with urllib.request.urlopen(req, timeout=60) as r:
        items = json.load(r).get("Items") or []
    idx = {}
    for it in items:
        idx.setdefault(norm(it.get("Name")), []).append({
            "id": it["Id"], "artists": (it.get("Artists") or []) + [it.get("AlbumArtist") or ""],
            "duration": (it.get("RunTimeTicks") or 0) / 1e7})
    _lib_cache[user_id] = (time.time() + 300, idx)
    return idx


def match_library(t, idx):
    best = None
    for c in idx.get(norm(t["title"]), []):
        art = _artist_ok(t["artists"], c["artists"])
        close = t["duration"] and c["duration"] and abs(t["duration"] - c["duration"]) <= 4
        if art or close:
            score = (2 if art else 0) + (1 if close else 0)
            if best is None or score > best[0]:
                best = (score, c["id"])
    return best[1] if best else None


def match_youtube(t, search):
    q = f'{t["title"]} {t["artists"][0] if t["artists"] else ""}'.strip()
    try:
        res = search(q)
    except Exception:
        return None
    if not res:
        return None
    def score(r):
        s = 0
        if _artist_ok(t["artists"], r.get("artists") or []):
            s += 2
        if norm(r.get("title")) == norm(t["title"]):
            s += 1.5
        elif norm(t["title"]) and norm(t["title"]) in norm(r.get("title")):
            s += 0.5
        if r.get("explicit"):
            s += 0.3  # prefer the explicit version over the clean edit
        if t["duration"] and r.get("duration"):
            d = abs(t["duration"] - r["duration"])
            s += 1 if d <= 3 else 0.5 if d <= 8 else -1 if d > 30 else 0
        return s
    ranked = sorted(res[:8], key=score, reverse=True)
    return ranked[0] if score(ranked[0]) >= 1.5 else None


def import_list(url, jf, token, user_id, search):
    kind, sid = parse_link(url)
    pl = fetch(kind, sid)
    try:
        idx = library_index(jf, token, user_id)
    except Exception:
        idx = {}
    for t in pl["tracks"]:
        t["lib"] = match_library(t, idx)
    missing = [t for t in pl["tracks"] if not t["lib"]]
    with ThreadPoolExecutor(6) as ex:
        for t, r in zip(missing, ex.map(lambda t: match_youtube(t, search), missing)):
            t["yt"] = r
    pl["counts"] = {"total": len(pl["tracks"]), "library": sum(1 for t in pl["tracks"] if t["lib"]),
                    "youtube": sum(1 for t in pl["tracks"] if t.get("yt")),
                    "notFound": sum(1 for t in pl["tracks"] if not t["lib"] and not t.get("yt"))}
    return pl
