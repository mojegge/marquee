"""Bounded SQLite movie catalogue and per-user playback observations."""
import hashlib
import json
import os
import re
import sqlite3
import threading
import time
import urllib.parse
import urllib.request
from contextlib import contextmanager

ROOT = "https://v3-cinemeta.strem.io"
DB = os.environ.get("MOVIE_INDEX_DB", "/app/data/movie-index.sqlite3")
_init = threading.Lock()
_ready = False
_refreshing = set()
_slots = threading.BoundedSemaphore(4)


@contextmanager
def database():
    global _ready
    os.makedirs(os.path.dirname(os.path.abspath(DB)), exist_ok=True)
    db = sqlite3.connect(DB, timeout=1)
    try:
        if not _ready:
            with _init:
                if not _ready:
                    db.executescript("""
                    PRAGMA journal_mode=WAL;
                    CREATE TABLE IF NOT EXISTS films(
                      id TEXT PRIMARY KEY, title TEXT, metadata TEXT, updated INTEGER);
                    CREATE INDEX IF NOT EXISTS titles ON films(title);
                    CREATE TABLE IF NOT EXISTS searches(
                      key TEXT PRIMARY KEY, ids TEXT, updated INTEGER);
                    CREATE TABLE IF NOT EXISTS files(
                      owner TEXT, film TEXT, strict INTEGER, fingerprint TEXT,
                      state TEXT, duration REAL, audio INTEGER, height INTEGER,
                      language TEXT, updated INTEGER,
                      PRIMARY KEY(owner,film,strict,fingerprint));
                    """)
                    _ready = True
        with db:
            yield db
    finally:
        db.close()


def digest(text):
    return hashlib.sha256(text.encode()).hexdigest()


def normalize(text):
    return ''.join(c for c in text.casefold() if c.isalnum())


def fetch(path):
    request = urllib.request.Request(ROOT + path, headers={"User-Agent": "Marquee/1.0"})
    with urllib.request.urlopen(request, timeout=5) as response:
        return json.loads(response.read(4000000))


def clean(item):
    film = item.get("imdb_id") or item.get("id")
    if media_kind(film) != "movie" or not item.get("name"):
        return None
    return dict(id=film, name=str(item["name"])[:250],
                releaseInfo=str(item.get("releaseInfo") or item.get("year") or "")[:4],
                imdbRating=str(item.get("imdbRating") or "")[:5],
                description=str(item.get("description") or "")[:1500],
                poster="https://images.metahub.space/poster/small/"+film+"/img",
                runtime=str(item.get("runtime") or "")[:30])


def refresh(q, key):
    path = "/catalog/movie/top" + ("/search="+urllib.parse.quote(q, safe="") if q else "") + ".json"
    movies = [m for raw in fetch(path)["metas"][:100] if (m := clean(raw))]
    now = int(time.time())
    with database() as db:
        for m in movies:
            old = db.execute("SELECT metadata FROM films WHERE id=?", (m["id"],)).fetchone()
            if old and not m["runtime"]:
                m["runtime"] = json.loads(old[0]).get("runtime", "")
            db.execute("INSERT OR REPLACE INTO films VALUES (?,?,?,?)",
                       (m["id"], normalize(m["name"]), json.dumps(m), now))
        db.execute("INSERT OR REPLACE INTO searches VALUES (?,?,?)",
                   (key, json.dumps([m["id"] for m in movies]), now))
        db.execute("DELETE FROM searches WHERE rowid IN (SELECT rowid FROM searches ORDER BY updated DESC LIMIT -1 OFFSET 2000)")
        db.execute("DELETE FROM films WHERE rowid IN (SELECT rowid FROM films ORDER BY updated DESC LIMIT -1 OFFSET 20000)")
        db.execute("DELETE FROM files WHERE updated<?", (now-7*86400,))
    return movies


def background(q, key):
    with _init:
        if key in _refreshing or not _slots.acquire(False):
            return
        _refreshing.add(key)

    def run():
        try:
            refresh(q, key)
        except Exception:
            pass
        finally:
            with _init:
                _refreshing.discard(key)
                _slots.release()
    threading.Thread(target=run, daemon=True).start()


def search(q):
    q = ' '.join(q.split())[:120]
    key = digest(q.casefold())
    term = normalize(q)
    with database() as db:
        row = db.execute("SELECT ids,updated FROM searches WHERE key=?", (key,)).fetchone()
        if row:
            ids = json.loads(row[0])
            movies = [json.loads(m[0]) for i in ids if (m := db.execute(
                "SELECT metadata FROM films WHERE id=?", (i,)).fetchone())]
            if len(movies) == len(ids):
                if time.time()-row[1] > (21600 if ids else 600):
                    background(q, key)
                return movies
        matches = db.execute("SELECT metadata FROM films WHERE title>=? AND title<? ORDER BY length(title) LIMIT 36",
                             (term, term+chr(0x10ffff))).fetchall() if term else []
    try:
        return refresh(q, key)
    except Exception:
        if matches:
            return [json.loads(m[0]) for m in matches]
        raise


def warm():
    while True:
        try:
            search("")
        except Exception:
            time.sleep(120)
            continue
        time.sleep(3600)


def playback_owner(user):
    # Recheck cached stream indices and playback rankings after audio policy changes.
    return digest("audio-v2:" + user["Id"])


def select_audio(streams, strict):
    def lang(s):
        return (s.get("tags", {}).get("language") or "und").lower().split("-")[0]

    def flags(s):
        return s.get("disposition", {})

    normal = []
    for s in streams:
        if s.get("codec_type") != "audio":
            continue
        if any(flags(s).get(k) for k in ("visual_impaired", "visually_impaired", "descriptions", "comment")):
            continue
        label = " ".join(s.get("tags", {}).get(k, "") for k in ("title", "handler_name"))
        if re.search(r"\b(ad|dvs|audio[ -]?description[s]?|descriptive|described|visually impaired|commentary|narration)\b",
                     label.replace("_", " "), re.I):
            continue
        normal.append(s)
    english = [s for s in normal if lang(s) in ("eng", "en")]
    candidates = english or ([s for s in normal if lang(s) == "und"] if strict else normal)
    if not candidates:
        return None
    best = max(candidates, key=lambda s: (s.get("channels", 0), flags(s).get("original", 0), flags(s).get("default", 0)))
    # A generic secondary stereo mix alongside a foreign surround default
    # can be unmarked narration. In strict mode try another release.
    if (strict and english and 0 < best.get("channels", 0) <= 2
            and not flags(best).get("original")
            and best.get("tags", {}).get("title", "").strip().lower() in ("", "stereo", "2.0")
            and any(flags(s).get("default") and s.get("channels", 0) >= 6
                    and lang(s) not in ("eng", "en", "und") for s in normal)):
        return None
    return best["index"], lang(best)


def media_kind(film):
    if re.fullmatch(r"tt[0-9]{5,12}", str(film)):
        return "movie"
    if re.fullmatch(r"tt[0-9]{5,12}:[0-9]{1,4}:[1-9][0-9]{0,4}", str(film)):
        return "series"
    return None


def identity(user, film, strict, source):
    if not isinstance(user, dict) or not user.get("Id") or not media_kind(film):
        return None
    # Remove the provider and account components before fingerprinting.
    parts = urllib.parse.urlsplit(source).path.split("/", 4)
    if len(parts) != 5 or parts[1:3] != ["resolve", "realdebrid"]:
        return None
    return playback_owner(user), film, int(bool(strict)), digest(parts[4])


def observe(key, state, duration=0, audio=-1, height=0, language=""):
    if not key:
        return
    try:
        with database() as db:
            db.execute("INSERT OR REPLACE INTO files VALUES (?,?,?,?,?,?,?,?,?,?)",
                       (*key, state, duration, audio, height, language, int(time.time())))
    except (OSError, sqlite3.Error):
        pass


def cached_probe(key):
    if key:
        try:
            with database() as db:
                return db.execute("""SELECT duration,audio,height,language FROM files
                    WHERE owner=? AND film=? AND strict=? AND fingerprint=?
                    AND state='played' AND updated>?""", (*key, time.time()-21600)).fetchone()
        except (OSError, sqlite3.Error):
            pass


def details(user, film, strict):
    with database() as db:
        rows = db.execute("""SELECT fingerprint,state FROM files WHERE owner=? AND film=? AND strict=?
             AND updated > ? - CASE WHEN state='played' THEN 86400 ELSE 1800 END""",
             (playback_owner(user), film, int(strict), time.time())).fetchall()
        row = db.execute("SELECT metadata FROM films WHERE id=?", (film,)).fetchone()
    meta = json.loads(row[0]) if row else {}
    if media_kind(film) == "movie" and not meta.get("runtime"):
        try:
            meta = clean(fetch("/meta/movie/"+film+".json")["meta"]) or {}
            if meta.get("id") == film:
                with database() as db:
                    db.execute("INSERT OR REPLACE INTO films VALUES (?,?,?,?)",
                               (film, normalize(meta["name"]), json.dumps(meta), int(time.time())))
        except Exception:
            pass
    return {"meta": meta, "history": dict(rows)}


def ready():
    """Health checks expose no titles or per-user statistics."""
    try:
        with database() as db:
            return bool(db.execute("SELECT 1 FROM films LIMIT 1").fetchone())
    except (OSError, sqlite3.Error):
        return False
