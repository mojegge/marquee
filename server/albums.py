"""Add an album from your own files (purchases, Bandcamp downloads, CD rips).

The app sends the files in small pieces that go straight to disk, so memory stays
flat however big the album is. Then this reads the tags, the person checks them,
and the songs are tagged and moved into MUSIC_DIR/Artist/Album.

  POST   /albums {files:[{name,size}]}     start, returns {id, chunk}
  PUT    /albums/<id>/<file>/<piece>       one piece (CHUNK bytes, the last one shorter)
  POST   /albums/<id>/check                unzip and read tags (background)
  GET    /albums/<id>                      state: uploading, checking, ready, saving, done, error
  GET/PUT /albums/<id>/cover/<n>           cover picture of album n
  POST   /albums/<id>/save {albums, merge} tag and move into the library (background)
  DELETE /albums/<id>                      throw it away

Everything waits in MUSIC_DIR/.marquee-uploads (same disk, so the final move is
instant; Jellyfin skips dot folders). Names from the browser or a zip are only ever
shown or read as hints: files on disk get names made here.
"""
import base64, json, os, re, secrets, shutil, threading, time, traceback, unicodedata, zipfile, zlib

import music_scope

MUSIC_DIR = os.environ.get("MUSIC_DIR", "/music")
UID, GID = int(os.environ.get("MUSIC_UID", "568")), int(os.environ.get("MUSIC_GID", "568"))
ROOT = os.path.join(MUSIC_DIR, ".marquee-uploads")
CHUNK = 960 * 1024              # nginx in front allows 1 MB per request
GB = 1024 ** 3
MAX_TOTAL = int(os.environ.get("ALBUM_MAX_GB", "8")) * GB
MAX_FILES = 500
MAX_IMAGE = 15 * 1024 * 1024
KEEP_FREE = 20 * GB             # never fill the disk past this
KEEP_FOR = 24 * 3600            # unfinished uploads are removed after a day
AUDIO = {".mp3", ".flac", ".m4a", ".ogg", ".opus", ".wav", ".aif", ".aiff", ".wma"}
IMAGE = {".jpg", ".jpeg", ".png", ".webp"}

_lock = threading.RLock()
_work = threading.Semaphore(1)  # one album is read or saved at a time
_running = set()

class Bad(Exception):
    def __init__(self, message, code=400, **extra):
        super().__init__(message)
        self.code, self.extra = code, extra

def busy():
    """True while songs are being tagged or moved (a restart now could cut a file short)."""
    return bool(_running)

# ---------- upload state, kept on disk so a restart doesn't lose an upload ----------
def _dir(uid):
    return os.path.join(ROOT, uid)

def load(uid):
    try:
        with open(os.path.join(_dir(uid), "state.json"), encoding="utf-8") as f:
            return json.load(f)
    except (OSError, ValueError):
        return None

def store(st):
    f = os.path.join(_dir(st["id"]), "state.json")
    with open(f + ".tmp", "w", encoding="utf-8") as fh:
        json.dump(st, fh)
    os.replace(f + ".tmp", f)

def drop(uid):
    shutil.rmtree(_dir(uid), ignore_errors=True)

def uploads():
    try:
        ids = os.listdir(ROOT)
    except OSError:
        return []
    return [(i, load(i)) for i in ids if re.fullmatch(r"[0-9a-f]{24}", i)]

def tidy():
    for uid, st in uploads():
        if uid in _running:
            continue
        if not st or time.time() - st["at"] > KEEP_FOR:
            drop(uid)

def resume():
    """After a restart: clear old leftovers and finish what was under way."""
    tidy()
    for uid, st in uploads():
        if st and st["state"] in ("checking", "saving"):
            begin(uid, st["state"])

# ---------- names ----------
def ext_of(name):
    return os.path.splitext(name)[1].lower()

def parts_of(name):
    """Folder names and file name, as hints only."""
    p = [x for x in re.split(r"[\\/]+", str(name)) if x not in ("", ".", "..")]
    return p[:-1], (p[-1] if p else "")

def hidden(name):
    dirs, base = parts_of(name)
    return base.startswith(".") or any(d.startswith(".") or d == "__MACOSX" for d in dirs)

def clean(s, limit=300):
    s = unicodedata.normalize("NFC", str(s or ""))
    s = "".join(" " if c in "\r\n\t" else c for c in s if c in "\r\n\t" or unicodedata.category(c) not in ("Cc", "Cs"))
    return re.sub(r"\s+", " ", s).strip()[:limit]

def safe_name(s, size=150):
    """A name that is safe as one file or folder on Linux, Windows and Mac."""
    s = re.sub(r'[\\/:*?"<>|]+', "", clean(s)).strip(". ")
    s = s.encode("utf-8")[:size].decode("utf-8", "ignore").strip(". ")
    if re.fullmatch(r"(?i)(con|prn|aux|nul|com\d|lpt\d)(\..*)?", s):
        s = "_" + s
    return s or "Unknown"

def norm(s):
    s = unicodedata.normalize("NFKD", str(s or "")).casefold()
    return "".join(c for c in s if c.isalnum())

DISC = re.compile(r"^(?:cd|disc|disk)[\s._-]*(\d{1,2})\b", re.I)
DISC_END = re.compile(r"\s*[\[(]?\b(?:cd|disc|disk)\s*(\d{1,2})[\])]?\s*$", re.I)

def from_folder(dirs):
    """Guess (artist, album, year) from folder names: "Artist - Album (2019)", "Artist/Album"."""
    if not dirs:
        return "", "", ""
    name, up = dirs[-1], dirs[-2] if len(dirs) > 1 else ""
    m = re.search(r"[\[(]((?:19|20)\d\d)[\])]", name)
    year = m.group(1) if m else ""
    name = re.sub(r"\s*[\[(](?:(?:19|20)\d\d|[^\])]*(?:flac|mp3|kbps|320|web|wav|alac)[^\])]*)[\])]", "", name, flags=re.I).strip()
    artist = up.split(" - ")[0].strip()
    if re.fullmatch(r"(?i)(my |new )?(music|downloads?|files|albums?|desktop|documents|bandcamp( downloads?)?|cds?|rips?|itunes( media)?|audio|songs)", artist):
        artist = ""                 # just where the folder was kept
    if " - " in name:
        left, right = name.split(" - ", 1)
        if re.fullmatch(r"(?:19|20)\d\d", left.strip()):
            year, name = left.strip(), right
        else:
            artist, name = left, right
            m = re.match(r"((?:19|20)\d\d) - (.+)", name)
            if m:
                year, name = m.groups()
    return clean(artist), clean(name), year

def from_file(base):
    """Guess (disc, number, title) from a file name: "01 - Title", "1-03 Title"."""
    stem = clean(os.path.splitext(base)[0].replace("_", " "))
    m = re.match(r"(?:(\d)[-.](?=\d))?(\d{1,3})(?:\s*[-.)]\s*|\s+)(.+)$", stem)
    if m:
        return int(m.group(1) or 0), int(m.group(2)), m.group(3)
    m = re.match(r".+ - (\d{1,3})[\s.-]+(.+)$", stem)     # Bandcamp: "Artist - Album - 01 Title"
    if m:
        return 0, int(m.group(1)), m.group(2)
    return 0, 0, stem

# ---------- tags ----------
ID3_KEYS = {"title": "TIT2", "artist": "TPE1", "albumartist": "TPE2", "album": "TALB",
            "tracknumber": "TRCK", "discnumber": "TPOS", "date": "TDRC"}
ASF_KEYS = {"title": "Title", "artist": "Author", "albumartist": "WM/AlbumArtist", "album": "WM/AlbumTitle",
            "tracknumber": "WM/TrackNumber", "discnumber": "WM/PartOfSet", "date": "WM/Year"}

def _keys(f):
    from mutagen.asf import ASF
    from mutagen.wave import WAVE
    from mutagen.aiff import AIFF
    return ASF_KEYS if isinstance(f, ASF) else ID3_KEYS if isinstance(f, (WAVE, AIFF)) else None

def read_tags(path):
    import mutagen
    f = mutagen.File(path, easy=True)
    if f is None or not getattr(f, "info", None):
        raise ValueError("not audio")
    keys, out = _keys(f), {}
    for k in ID3_KEYS:
        try:
            v = f.tags.get(keys[k] if keys else k) if f.tags is not None else None
            v = v.text if hasattr(v, "text") else v
            out[k] = clean(v[0]) if v else ""
        except (KeyError, ValueError, IndexError, TypeError):
            out[k] = ""
    out["seconds"] = round(float(getattr(f.info, "length", 0) or 0))
    return out

def write_tags(path, tags):
    import mutagen
    f = mutagen.File(path, easy=True)
    if f.tags is None:
        f.add_tags()
    keys = _keys(f)
    for k, v in tags.items():
        if keys is ID3_KEYS:
            from mutagen import id3
            f.tags.setall(ID3_KEYS[k], [getattr(id3, ID3_KEYS[k])(encoding=3, text=[v])])
        elif keys:
            f.tags[keys[k]] = [v]
        else:
            f[k] = v
    f.save()

def image_ext(head):
    if head[:3] == b"\xff\xd8\xff": return ".jpg"
    if head[:8] == b"\x89PNG\r\n\x1a\n": return ".png"
    if head[:4] == b"RIFF" and head[8:12] == b"WEBP": return ".webp"
    return ""

def embedded_cover(path):
    import mutagen
    from mutagen.flac import Picture
    try:
        f = mutagen.File(path)
        pics = [p.data for p in getattr(f, "pictures", None) or []]
        t = f.tags or {}
        if hasattr(t, "getall"):
            pics += [p.data for p in t.getall("APIC")]
        else:
            pics += [bytes(p) for p in (t.get("covr") or [])]
            pics += [Picture(base64.b64decode(p)).data for p in (t.get("metadata_block_picture") or [])]
    except Exception:
        return None
    return next((p for p in pics if image_ext(p[:16]) and len(p) <= MAX_IMAGE), None)

# ---------- reading an upload ----------
def _unzip(d, n, name, room):
    """Unpack the songs and pictures of one zip. Yields (file on disk, name inside)."""
    stem = os.path.splitext(parts_of(name)[1])[0]
    out, used = [], 0
    try:
        with zipfile.ZipFile(os.path.join(d, f"{n}.zip")) as z:
            infos = [i for i in z.infolist() if not i.is_dir() and not hidden(i.filename)
                     and ext_of(i.filename) in AUDIO | IMAGE]
            if len(infos) > MAX_FILES:
                raise Bad(f'"{name}" has more than {MAX_FILES} files in it.')
            for m, info in enumerate(infos):
                e = ext_of(info.filename)
                if e in IMAGE and info.file_size > MAX_IMAGE:
                    continue
                if info.flag_bits & 1:
                    raise Bad(f'"{name}" is locked with a password. Unzip it first.')
                f = f"{n}-{m}{e}"
                with z.open(info) as src, open(os.path.join(d, f), "wb") as dst:
                    while True:
                        b = src.read(256 * 1024)
                        if not b:
                            break
                        used += len(b)
                        if used > room:
                            raise Bad(f'"{name}" is too big once unzipped.')
                        dst.write(b)
                out.append((f, stem + "/" + info.filename))
    except (zipfile.BadZipFile, NotImplementedError, EOFError, zlib.error, RuntimeError):
        raise Bad(f'"{name}" could not be opened. Is the download complete?')
    return out, used

def read_upload(st):
    d = _dir(st["id"])
    for f in os.listdir(d):         # leftovers of an interrupted check
        if re.match(r"\d+-\d+\.|cover-", f):
            os.remove(os.path.join(d, f))
    found, used = [], 0
    for n, f in enumerate(st["files"]):
        e = ext_of(f["name"])
        if e == ".zip":
            more, size = _unzip(d, n, f["name"], MAX_TOTAL - used)
            found += more
            used += size
        else:
            found.append((f"{n}{e}", f["name"]))
    songs, pics, skipped = [], [], []
    for f, name in found:
        dirs, base = parts_of(name)
        disc = 0
        if dirs and DISC.match(dirs[-1]):
            disc = int(DISC.match(dirs[-1]).group(1))
            dirs = dirs[:-1]
        if ext_of(f) in IMAGE:
            pics.append((f, dirs, base))
            continue
        try:
            t = read_tags(os.path.join(d, f))
        except Exception:
            skipped.append(clean(base, 120))
            continue
        fd, fn, ft = from_file(base)
        first = lambda s: int((re.match(r"\d{1,3}", s) or [0])[0])
        m = DISC_END.search(t["album"])
        if m and m.start() > 0:
            disc, t["album"] = int(m.group(1)), t["album"][:m.start()].rstrip(" -,:")
        songs.append({"file": f, "dirs": dirs, "base": base, "title": t["title"] or ft, "artist": t["artist"],
                      "albumartist": t["albumartist"], "album": t["album"], "year": (re.match(r"\d{4}", t["date"]) or [""])[0],
                      "num": first(t["tracknumber"]) or fn, "disc": disc or first(t["discnumber"]) or fd or 1,
                      "seconds": t["seconds"]})
    if not songs:
        raise Bad("No songs could be read from those files.")
    if len(songs) > MAX_FILES:
        raise Bad(f"That's more than {MAX_FILES} songs. Add it in smaller parts.")
    groups = {}
    for s in songs:
        groups.setdefault((tuple(s["dirs"]), norm(s["album"])), []).append(s)
    for key in [k for k in groups if not k[1]]:     # songs without an album name join the only album beside them
        same = [k for k in groups if k[0] == key[0] and k[1]]
        if len(same) == 1:
            groups[same[0]] += groups.pop(key)
    albums = []
    for (dirs, _), g in groups.items():
        a = len(albums)
        most = lambda k: max((x for x in (s[k] for s in g) if x), key=[s[k] for s in g].count, default="")
        fa, fb, fy = from_folder(dirs)
        artists = {norm(s["artist"]) for s in g if s["artist"]}
        artist = most("albumartist") or (most("artist") if len(artists) == 1 else "Various Artists" if artists else fa)
        g.sort(key=lambda s: (s["disc"], s["num"] or 999, s["base"].casefold()))
        near = [p for p in pics if p[1] == list(dirs) or p[1][:len(dirs)] == list(dirs) and (dirs or len(groups) == 1)]
        near.sort(key=lambda p: (not re.match(r"(?i)(cover|folder|front|album)", p[2]), -os.path.getsize(os.path.join(d, p[0]))))
        cover = False
        for f, _, _ in near:
            with open(os.path.join(d, f), "rb") as fh:
                ok = image_ext(fh.read(16))
            if ok:
                shutil.copyfile(os.path.join(d, f), os.path.join(d, f"cover-{a}"))
                cover = True
                break
        if not cover:
            art = next(filter(None, (embedded_cover(os.path.join(d, s["file"])) for s in g[:3])), None)
            if art:
                with open(os.path.join(d, f"cover-{a}"), "wb") as fh:
                    fh.write(art)
                cover = True
        albums.append({"id": a, "artist": artist, "album": most("album") or fb, "year": most("year") or fy, "cover": cover,
                       "tracks": [{k: s[k] for k in ("file", "title", "artist", "num", "disc", "seconds")} for s in g]})
    st.update(state="ready", albums=albums, skipped=skipped)
    for n, f in enumerate(st["files"]):     # the zip has been unpacked, free its space
        if ext_of(f["name"]) == ".zip":
            os.remove(os.path.join(d, f"{n}.zip"))

# ---------- saving ----------
def _same(folder, name):
    """Reuse a folder that's already there in different capitals."""
    try:
        return next((x for x in os.listdir(folder) if x.casefold() == name.casefold()), name)
    except OSError:
        return name

def _songs_in(folder):
    try:
        return [f for f in os.listdir(folder) if ext_of(f) in AUDIO]
    except OSError:
        return []

def plan(st, body):
    """Turn the checked form into a list of moves. Raises Bad if something isn't right."""
    destination = music_scope.destination(MUSIC_DIR, st["user"])
    known = {t["file"]: (t, a) for a in st["albums"] for t in a["tracks"]}
    covers = {a["id"] for a in st["albums"] if a["cover"]}
    moves, exists, seen, targets = [], [], set(), set()
    if not isinstance(body.get("albums"), list) or not body["albums"]:
        raise Bad("Nothing to save.")
    for al in body["albums"]:
        artist, album = clean(al.get("artist"), 200), clean(al.get("album"), 200)
        year = str(al.get("year") or "").strip()
        if not artist or not album:
            raise Bad("Every album needs an artist and a name.")
        if year and not re.fullmatch(r"\d{4}", year):
            raise Bad("The year should be four digits, like 2019.")
        ad = _same(destination, safe_name(artist))
        rel = os.path.join(ad, _same(os.path.join(destination, ad), safe_name(album)))
        if rel.casefold() in targets:
            raise Bad(f'Two albums here are both called "{album}". Rename one, or put them together.')
        targets.add(rel.casefold())
        there = _songs_in(os.path.join(destination, rel))
        if there and not body.get("merge"):
            exists.append({"artist": artist, "album": album, "songs": len(there)})
        have = {norm(from_file(f)[2]) for f in there}
        names = {f.casefold() for f in there}
        rows = []
        for t in al.get("tracks") or []:
            f = t.get("file")
            if f not in known or f in seen:
                raise Bad("Those songs don't match the upload. Start again.")
            seen.add(f)
            old, was = known[f]
            num = lambda v: min(max(int(v), 0), 999) if re.fullmatch(r"\d{1,4}", str(v)) else 0
            rows.append({"file": f, "title": clean(t.get("title")) or old["title"] or "Untitled",
                         "num": num(t.get("num")), "disc": num(t.get("disc")) or 1,
                         "artist": artist if not old["artist"] or norm(old["artist"]) == norm(was["artist"]) else old["artist"]})
        if not rows:
            raise Bad(f'"{album}" has no songs left in it.')
        discs = sorted({r["disc"] for r in rows})
        for disc in discs:
            part = [r for r in rows if r["disc"] == disc]
            if len({r["num"] for r in part}) < len(part) or any(not r["num"] for r in part):
                for i, r in enumerate(part, 1):
                    r["num"] = i
        for r in rows:
            if norm(r["title"]) and norm(r["title"]) in have:
                continue
            lead = (f"{r['disc']}-" if len(discs) > 1 or discs[0] > 1 else "") + f"{r['num']:02d} - "
            name, i = safe_name(lead + r["title"]), 2
            while (name + ext_of(r["file"])).casefold() in names:
                name, i = safe_name(lead + r["title"], 140) + f" ({i})", i + 1
            name += ext_of(r["file"])
            names.add(name.casefold())
            tags = {"title": r["title"], "artist": r["artist"], "albumartist": artist, "album": album,
                    "tracknumber": str(r["num"]), "discnumber": str(r["disc"])}
            if year and year != was_year(st, r["file"]):
                tags["date"] = year
            moves.append({"src": r["file"], "dst": os.path.join(rel, name), "tags": tags})
        if al.get("cover") in covers:
            moves.append({"cover": al["cover"], "dst": rel})
    if exists:
        raise Bad("Already on your NAS", 409, exists=exists)
    if not any("src" in m for m in moves):
        raise Bad("All of those songs are already on your NAS.")
    return moves

def was_year(st, file):
    return next((a["year"] for a in st["albums"] for t in a["tracks"] if t["file"] == file), "")

def _own(path):
    try:
        os.chown(path, UID, GID)
    except OSError:
        pass

def save(st):
    destination = music_scope.destination(MUSIC_DIR, st["user"])
    d = _dir(st["id"])
    todo = [m for m in st["moves"] if "src" in m]
    for m in todo:                  # tag everything first: nothing half-done ever shows up in the library
        src = os.path.join(d, m["src"])
        if os.path.exists(src):
            write_tags(src, m["tags"])
            _own(src)
            os.chmod(src, 0o664)
    for m in st["moves"]:
        folder = os.path.join(destination, m["dst"] if "cover" in m else os.path.dirname(m["dst"]))
        for p in (os.path.dirname(folder), folder):
            if not os.path.isdir(p):
                os.mkdir(p, 0o775)
                _own(p)
        if "cover" in m:
            src = os.path.join(d, f"cover-{m['cover']}")
            if not os.path.exists(src) or any(f.lower().startswith(("cover.", "folder.")) for f in os.listdir(folder)):
                continue
            with open(src, "rb") as fh:
                dst = os.path.join(folder, "cover" + image_ext(fh.read(16)))
            _own(src)
            os.chmod(src, 0o664)
        else:
            src, dst = os.path.join(d, m["src"]), os.path.join(destination, m["dst"])
            if not os.path.exists(src):
                continue            # moved before a restart
        os.rename(src, dst)
    st.update(state="done", saved=len(todo))
    st.pop("moves", None)
    for f in os.listdir(d):
        if not f.startswith("state.json"):
            os.remove(os.path.join(d, f))

def begin(uid, what, after=None):
    with _lock:
        if uid in _running:
            return
        _running.add(uid)
    def run():
        try:
            with _work:
                st = load(uid)
                if not st or st["state"] != what:
                    return
                try:
                    (read_upload if what == "checking" else save)(st)
                except Bad as e:
                    st.update(state="error", error=str(e))
                except Exception as e:
                    traceback.print_exc()
                    st.update(state="error", error="Something went wrong on the NAS: " + str(e)[:200])
                store(st)
                if st["state"] == "done" and after:
                    after()
        finally:
            _running.discard(uid)
    threading.Thread(target=run, daemon=True).start()

# ---------- requests ----------
def start(user, body):
    files = body.get("files")
    if not isinstance(files, list) or not files:
        raise Bad("Pick some songs first.")
    if len(files) > MAX_FILES:
        raise Bad(f"That's more than {MAX_FILES} files. Add them in smaller parts.")
    out, total = [], 0
    for f in files:
        name, size = clean(f.get("name"), 1000), f.get("size")
        e = ext_of(name)
        if e not in AUDIO | IMAGE | {".zip"} or hidden(name):
            raise Bad(f'"{parts_of(name)[1]}" is not a song, a picture or a zip.', 415)
        if type(size) is not int or size <= 0:
            raise Bad(f'"{parts_of(name)[1]}" is empty.')
        if e in IMAGE and size > MAX_IMAGE:
            raise Bad(f'"{parts_of(name)[1]}" is too big for a cover.', 413)
        total += size
        out.append({"name": name, "size": size})
    if total > MAX_TOTAL:
        raise Bad(f"That's more than {MAX_TOTAL // GB} GB. Add it in smaller parts.", 413)
    os.makedirs(ROOT, exist_ok=True)
    tidy()
    if shutil.disk_usage(MUSIC_DIR).free < total * 2 + KEEP_FREE:
        raise Bad("There isn't enough free space on the NAS.", 507)
    mine = sorted((st["at"], i) for i, st in uploads() if st and st["user"] == user["Id"] and i not in _running)
    for _, i in mine[:-2]:          # three at a time per person, the oldest makes room
        drop(i)
    uid = secrets.token_hex(12)
    os.mkdir(_dir(uid), 0o700)
    for n, f in enumerate(out):
        with open(os.path.join(_dir(uid), f"{n}{ext_of(f['name'])}"), "wb") as fh:
            fh.truncate(f["size"])
        with open(os.path.join(_dir(uid), f"{n}.map"), "wb") as fh:    # one byte per piece: has it arrived?
            fh.truncate(-(-f["size"] // CHUNK))
    store({"id": uid, "user": user["Id"], "state": "uploading", "files": out, "at": time.time()})
    return {"id": uid, "chunk": CHUNK}

def piece(h, st, n, k):
    if st["state"] != "uploading" or n >= len(st["files"]):
        raise Bad("This upload isn't taking files.", 409)
    f = st["files"][n]
    want = min(CHUNK, f["size"] - k * CHUNK)
    if want <= 0 or int(h.headers.get("Content-Length") or 0) != want:
        raise Bad("Wrong piece size.")
    h.connection.settimeout(60)
    with open(os.path.join(_dir(st["id"]), f"{n}{ext_of(f['name'])}"), "r+b") as fh:
        fh.seek(k * CHUNK)
        while want:
            b = h.rfile.read(min(want, 64 * 1024))
            if not b:
                raise Bad("The connection dropped.", 503)
            fh.write(b)
            want -= len(b)
    with open(os.path.join(_dir(st["id"]), f"{n}.map"), "r+b") as fh:
        fh.seek(k)
        fh.write(b"1")
    return {"ok": True}

def check(st):
    if st["state"] == "uploading":
        for n in range(len(st["files"])):
            with open(os.path.join(_dir(st["id"]), f"{n}.map"), "rb") as fh:
                if b"\0" in fh.read():
                    raise Bad("Some of the files haven't arrived yet.", 409)
        st["state"] = "checking"
        store(st)
    if st["state"] == "checking":
        begin(st["id"], "checking")
    return public(st)

def public(st):
    return {k: st[k] for k in ("id", "state", "error", "albums", "skipped", "saved") if k in st}

def cover(h, method, st, a):
    f = os.path.join(_dir(st["id"]), f"cover-{a}")
    al = next((x for x in st.get("albums") or [] if x["id"] == a), None)
    if not al or st["state"] != "ready":
        raise Bad("No such album.", 404)
    if method == "GET":
        return h.send_picture(f)
    n = int(h.headers.get("Content-Length") or 0)
    if not 0 < n <= CHUNK:
        raise Bad("That picture is too big.", 413)
    data = h.rfile.read(n)
    if not image_ext(data[:16]):
        raise Bad("That isn't a picture.", 415)
    with open(f + ".tmp", "wb") as fh:
        fh.write(data)
    os.replace(f + ".tmp", f)
    with _lock:
        st = load(st["id"])
        next(x for x in st["albums"] if x["id"] == a)["cover"] = True
        store(st)
    h.send_json({"ok": True})

def _body(h):
    n = int(h.headers.get("Content-Length") or 0)
    if n > CHUNK:
        raise Bad("Too big.", 413)
    try:
        b = json.loads(h.rfile.read(n) or b"{}")
    except ValueError:
        b = None
    if not isinstance(b, dict):
        raise Bad("Bad request.")
    return b

def handle(h, method, path, user, after):
    try:
        if path == "/albums" and method == "POST":
            return h.send_json(start(user, _body(h)))
        m = re.fullmatch(r"/albums/([0-9a-f]{24})(/.*)?", path)
        st = load(m.group(1)) if m else None
        if not st or st["user"] != user.get("Id"):
            raise Bad("That upload is gone. Start again.", 404)
        sub = m.group(2) or ""
        m = re.fullmatch(r"/(\d{1,4})/(\d{1,6})", sub)
        if m and method == "PUT":
            return h.send_json(piece(h, st, int(m.group(1)), int(m.group(2))))
        m = re.fullmatch(r"/cover/(\d{1,4})", sub)
        if m and method in ("GET", "PUT"):
            return cover(h, method, st, int(m.group(1)))
        if sub == "/check" and method == "POST":
            with _lock:
                return h.send_json(check(load(st["id"]) or st))
        if sub == "/save" and method == "POST":
            body = _body(h)
            with _lock:
                st = load(st["id"]) or st
                if st["state"] == "ready":
                    st["moves"] = plan(st, body)
                    st["state"] = "saving"
                    store(st)
                    begin(st["id"], "saving", after)
            return h.send_json(public(st))
        if not sub and method == "GET":
            return h.send_json(public(st))
        if not sub and method == "DELETE":
            if st["id"] not in _running:
                drop(st["id"])
            return h.send_json({"ok": True})
        raise Bad("not found", 404)
    except Bad as e:
        h.close_connection = True       # part of the body may still be unread
        return h.send_json({"error": str(e), **e.extra}, e.code)
