"""Real album covers for songs saved from YouTube.

yt-dlp can only attach the video's still picture, so the square cover is looked up on
YouTube Music and used instead. A cover is only taken when artist and album (or, for a
song without an album, artist and title) are the same; otherwise the song is left alone.

Repair songs saved before this existed (run in the music container):
  python covers.py            report only
  python covers.py --apply    swap the pictures, keeping the old ones in BACKUP
"""
import base64, json, os, re, shutil, subprocess, sys, time, urllib.parse, urllib.request
from pathlib import Path

import albums
import stems

BACKUP = os.environ.get("COVER_BACKUP", "/app/data/cover-backup")
MAX = 5 * 1024 * 1024
LOOSE = {"", "singles"}         # not real album names

def norm(s):
    s = re.sub(r"[(\[](?:explicit|clean)(?: version)?[)\]]", "", s or "", flags=re.I)
    return "".join(c for c in s.casefold() if c.isalnum())

def _names(item):
    return {norm(a.get("name")) for a in item.get("artists") or []} - {""}

def _link(item):
    """The square cover of a search result. Video stills live on another host and are refused."""
    for t in reversed(item.get("thumbnails") or []):
        u = urllib.parse.urlsplit(t.get("url") or "")
        if u.scheme == "https" and (u.hostname or "").endswith((".googleusercontent.com", ".ggpht.com")):
            return re.sub(r"=w\d+-h\d+", "=w1000-h1000", t["url"])
    return ""

def find(ytm, artist, album, title):
    """Link to the cover, or "" when nothing matches for certain."""
    who, name, song = norm(artist), norm(album), norm(title)
    if not who:
        return ""
    if name not in LOOSE:
        for r in ytm.search(f"{artist} {album}", filter="albums", limit=20):
            if norm(r.get("title")) == name and who in _names(r) and _link(r):
                return _link(r)
    if song:
        for r in ytm.search(f"{artist} {title}", filter="songs", limit=20):
            on = r.get("album")
            on = norm(on.get("name") if isinstance(on, dict) else on)
            if norm(r.get("title")) == song and who in _names(r) and (name in LOOSE or on == name) and _link(r):
                return _link(r)
    return ""

def size(data):
    """(width, height) of a picture, (0, 0) if it can't be read."""
    try:
        out = subprocess.run(["ffprobe", "-v", "error", "-select_streams", "v:0", "-show_entries", "stream=width,height",
                              "-of", "csv=p=0", "-"], input=data, capture_output=True, timeout=20, check=True).stdout
        w, h = out.decode().strip().split(",")[:2]
        return int(w), int(h)
    except (subprocess.SubprocessError, OSError, ValueError):
        return 0, 0

def square(data):
    w, h = size(data)
    return min(w, h) > 0 and abs(w - h) <= .03 * max(w, h)

def fetch(link):
    with urllib.request.urlopen(link, timeout=20) as r:
        data = r.read(MAX + 1)
    if len(data) > MAX or not albums.image_ext(data[:16]) or not square(data):
        raise ValueError("not a square picture")
    return data

def embed(path, data):
    """Swap the picture inside an .opus file. The sound isn't touched, and the song appears changed in one step."""
    from mutagen.flac import Picture
    from mutagen.oggopus import OggOpus
    p = Picture()
    p.type, p.data = 3, data
    p.mime = {".jpg": "image/jpeg", ".png": "image/png", ".webp": "image/webp"}[albums.image_ext(data[:16])]
    p.width, p.height = size(data)
    p.depth = 24
    tmp = os.path.join(os.path.dirname(path), ".cover-" + str(os.getpid()) + ".part")
    try:
        shutil.copyfile(path, tmp)
        f = OggOpus(tmp)
        f["metadata_block_picture"] = [base64.b64encode(p.write()).decode()]
        f.save()
        st = os.stat(path)
        os.chmod(tmp, st.st_mode & 0o777)
        os.chown(tmp, st.st_uid, st.st_gid)
        os.replace(tmp, path)
    finally:
        if os.path.exists(tmp):
            os.unlink(tmp)

def folder_cover(folder, data):
    """cover.jpg next to the songs is what Jellyfin shows for the album. An existing one is never replaced."""
    if any(f.lower().startswith(("cover.", "folder.")) for f in os.listdir(folder)):
        return False
    dst = os.path.join(folder, "cover" + albums.image_ext(data[:16]))
    with open(dst, "xb") as f:
        f.write(data)
    os.chmod(dst, 0o664)
    albums._own(dst)
    return True

def new_song(ytm, path, job):
    """Called right after a song is saved. True when it got its real cover."""
    link = find(ytm, job.get("artist"), job.get("album"), job.get("title"))
    if not link:
        return False
    data = fetch(link)
    embed(path, data)
    if norm(job.get("album")) not in LOOSE:
        folder_cover(os.path.dirname(path), data)
    return True

# ---------- repair ----------
def wrong(root):
    """Songs from YouTube whose picture isn't square: {folder: [(path, artist, album, title, picture)]}."""
    from mutagen.oggopus import OggOpus
    out = {}
    for folder, dirs, files in os.walk(root):
        dirs[:] = [d for d in dirs if d == ".marquee-users" or not d.startswith(".")]
        for n in sorted(files):
            if not n.endswith(".opus") or n.startswith("."):
                continue
            path = os.path.join(folder, n)
            old = albums.embedded_cover(path)
            if not old or square(old):
                continue
            t = OggOpus(path)
            tag = lambda k: (t.get(k) or [""])[0]
            out.setdefault(folder, []).append((path, tag("albumartist") or tag("artist"), tag("album"), tag("title"), albums.image_ext(old[:16])))
    return out

def swap(root, path, data):
    """Back up the old picture, put the new one in, and keep the song's stems (named after its size and date)."""
    root = Path(root)
    rel = Path(path).relative_to(root)
    old = albums.embedded_cover(path)
    keep = Path(BACKUP) / (str(rel) + albums.image_ext(old[:16]))
    keep.parent.mkdir(parents=True, exist_ok=True)
    if not keep.exists():
        keep.write_bytes(old)
    before = stems.location(root, rel)
    embed(path, data)
    if before.exists():
        os.rename(before, stems.location(root, rel))

def repair(ytm, root, apply=False, pause=1.0):
    done = skipped = 0
    for folder, songs in wrong(root).items():
        got = {}
        for path, artist, album, title, _ in songs:
            rel = os.path.relpath(path, root)
            key = (norm(artist), norm(album)) if norm(album) not in LOOSE else (norm(artist), "", norm(title))
            try:
                if key not in got:
                    time.sleep(pause)
                    link = find(ytm, artist, album, title)
                    got[key] = fetch(link) if link else None
                data = got[key]
                if not data:
                    del got[key]        # the next song may still find the album
                    skipped += 1
                    print("SKIP ", rel, "| no certain match", flush=True)
                    continue
                if apply:
                    swap(root, path, data)
                    if norm(album) not in LOOSE and len({norm(s[2]) for s in songs}) == 1:
                        folder_cover(folder, data)
                done += 1
                print("FIXED" if apply else "WOULD", rel, "|", artist, "|", album, "|", len(data) // 1024, "KB", flush=True)
            except Exception as e:
                skipped += 1
                print("SKIP ", rel, "|", type(e).__name__, str(e)[:120], flush=True)
    print(json.dumps({"fixed" if apply else "would_fix": done, "skipped": skipped}), flush=True)

if __name__ == "__main__":
    from ytmusicapi import YTMusic
    repair(YTMusic(), albums.MUSIC_DIR, "--apply" in sys.argv[1:])
