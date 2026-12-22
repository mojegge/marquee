"""Watch together: rooms that keep several Marquee windows on the same moment.

The room holds one timeline: "at server time `at`, the video is at `pos`", plus
whether it's playing. Every window knows the server's clock (GET /together/time)
and works out where it should be by itself, so nothing has to arrive "on time".
Play is always set a fraction of a second ahead, so every window can start on
the same instant however far away it is.

After a skip or a new episode the room waits (`wait`) until everyone who was in
it has buffered, then starts. Someone joining late never holds the others up:
their window catches up by itself.

Windows long-poll for changes. Everything is in memory; after a restart the
first window to come back brings its room with it (`revive`).
"""
import math, random, re, threading, time

import remote

ALIVE = 40            # a window not heard from for this long has gone
WAIT = 20             # long-poll hold, seconds
HOLD = 10             # longest a room waits for a slow window
STALL_EVERY = 45      # one window can hold the room for buffering this often
IDLE = 300            # a room on pause this long stops inviting people
MAX_ROOMS, MAX_PEOPLE = 40, 20
LETTERS = "ABCDEFGHJKMNPQRSTUVWXYZ23456789"
EMOJI = {"😂", "😱", "❤️", "🔥", "😭", "👏", "💀", "🍿"}

_cv = threading.Condition()
_rooms = {}
_sweeping = False


class Gone(Exception):
    """The room (or this window's place in it) doesn't exist any more."""


def _num(v, default=0.0):
    try:
        v = float(v)
    except (TypeError, ValueError):
        return default
    return min(max(v, 0.0), 360000.0) if math.isfinite(v) else default


def _item(d):
    """What's on: just enough to show a card. Each viewer opens it with their own login."""
    d = d if isinstance(d, dict) else {}
    vid = str(d.get("id") or "")
    if not re.fullmatch(r"[\w-]{1,64}", vid):
        raise ValueError("bad item")
    return {"id": vid, "title": str(d.get("title") or "Video")[:120], "sub": str(d.get("sub") or "")[:120],
            "dur": _num(d.get("dur"))}


def _expected(r, now):
    s = r["st"]
    return s["pos"] + (max(0.0, now - s["at"]) if s["playing"] and not s["wait"] else 0.0)


def _lead(r):
    """How far ahead to set a start: long enough for the slowest window to hear about it."""
    slow = max([m["rtt"] for m in r["people"].values()] or [0.0])
    return min(1.2, max(0.2, 1.3 * slow + 0.1))


def _set(r, now, playing, pos, wait=False, by=""):
    r["seq"] += 1
    r["ver"] += 1
    r["st"] = {"playing": playing, "pos": pos, "at": now + (_lead(r) if playing and not wait else 0.0),
               "wait": bool(wait), "seq": r["seq"], "by": by}
    r["ready"] = set()
    r["await"] = set(r["people"]) if wait else set()
    r["until"] = now + HOLD
    _cv.notify_all()


def _check_wait(r, now):
    if not r["st"]["wait"]:
        return
    left = (r["await"] & set(r["people"])) - r["ready"]
    if left and not (now > r["until"] and r["ready"]):
        return
    s = r["st"]
    s.update(wait=False, at=now + (_lead(r) if s["playing"] else 0.0))
    r["ver"] += 1
    _cv.notify_all()


def _idle(r, now):
    """Nobody is really watching: left on pause, or the film has run out. It can still be joined."""
    s, dur = r["st"], r["item"]["dur"]
    if not s["playing"] or s["wait"]:
        return now - s["at"] > IDLE
    return bool(dur) and _expected(r, now) >= dur


def _announce():
    now = time.time()
    remote.announce([{"code": r["code"], "item": r["item"], "idle": _idle(r, now), "people": [m["name"] for m in r["people"].values()]}
                     for r in _rooms.values() if r["people"]])


def _prune(now):
    changed = False
    for code, r in list(_rooms.items()):
        for dev in [d for d, m in r["people"].items() if now - m["seen"] > ALIVE]:
            del r["people"][dev]
            r["ver"] += 1
            changed = True
        if not r["people"]:
            del _rooms[code]
            changed = True
    if changed:
        _cv.notify_all()
    _announce()         # only wakes anyone if the list is different


def _sweep():
    """While rooms are open, clear out windows that vanished. Their own polls can't: they've stopped."""
    global _sweeping
    with _cv:
        while _rooms:
            _cv.wait(5)
            _prune(time.time())
        _sweeping = False


def _view(r, dev, now):
    people = [{"id": d, "name": m["name"], "me": d == dev, "gap": m["gap"],
               "waiting": r["st"]["wait"] and d in r["await"] and d not in r["ready"]}
              for d, m in r["people"].items()]
    return {"ver": r["ver"], "code": r["code"], "item": r["item"], "st": dict(r["st"]), "people": people,
            "fun": [f for f in r["fun"] if now - f["at"] < 15], "now": now}


def _get(code, dev):
    r = _rooms.get(str(code or "").upper())
    if not r or dev not in r["people"]:
        raise Gone()
    r["people"][dev]["seen"] = time.time()
    return r


def _enter(r, user, dev, rtt, now):
    if dev not in r["people"] and len(r["people"]) >= MAX_PEOPLE:
        raise ValueError("This room is full")
    r["people"][dev] = {"uid": user["Id"], "name": str(user.get("Name") or "Someone")[:40], "seen": now,
                        "rtt": min(_num(rtt), 3.0), "gap": None, "held": 0.0}
    r["ver"] += 1
    _cv.notify_all()


def _open(code, item, pos, playing, user, dev, rtt, now):
    global _sweeping
    if len(_rooms) >= MAX_ROOMS:
        raise ValueError("Too many rooms are open")
    r = _rooms[code] = {"code": code, "item": item, "people": {}, "seq": 0, "ver": 0, "fun": [], "n": 0}
    _enter(r, user, dev, rtt, now)
    _set(r, now, playing, pos, wait=True, by=r["people"][dev]["name"])
    _announce()
    if not _sweeping:
        _sweeping = True
        threading.Thread(target=_sweep, daemon=True).start()
    return r


def create(user, dev, body):
    item = _item(body.get("item"))
    now = time.time()
    with _cv:
        _prune(now)
        code = next(c for c in iter(lambda: "".join(random.choices(LETTERS, k=4)), None) if c not in _rooms)
        r = _open(code, item, _num(body.get("pos")), body.get("playing") is not False, user, dev, body.get("rtt"), now)
        return _view(r, dev, now)


def join(user, dev, body):
    code = str(body.get("code") or "").upper()
    now = time.time()
    with _cv:
        _prune(now)
        r = _rooms.get(code)
        old = body.get("revive")
        if not r and isinstance(old, dict) and re.fullmatch("[%s]{4}" % LETTERS, code):
            r = _open(code, _item(old.get("item")), _num(old.get("pos")), bool(old.get("playing")), user, dev, body.get("rtt"), now)
        elif not r:
            raise Gone()
        else:
            _enter(r, user, dev, body.get("rtt"), now)
            _announce()
        return _view(r, dev, now)


def leave(dev, body):
    with _cv:
        r = _rooms.get(str(body.get("code") or "").upper())
        if r and r["people"].pop(dev, None):
            r["ver"] += 1
            _check_wait(r, time.time())
            _cv.notify_all()
            _prune(time.time())
            _announce()


def act(dev, body):
    now = time.time()
    do = body.get("do")
    with _cv:
        r = _get(body.get("code"), dev)
        me, s = r["people"][dev], r["st"]
        by = me["name"]
        if do == "play":
            if not s["playing"]:
                _set(r, now, True, s["pos"], wait=s["wait"], by=by)
        elif do == "pause":
            if s["playing"]:
                # stop on the frame the person saw when they pressed, if it's believable
                exp = _expected(r, now)
                pos = _num(body.get("pos"), exp)
                _set(r, now, False, pos if abs(pos - exp) < 5 and not s["wait"] else exp, by=by)
        elif do == "seek":
            _set(r, now, s["playing"], _num(body.get("pos")), wait=s["playing"], by=by)
        elif do == "item":
            # everyone's player reaches the end together: only the first one moves the room on
            if body.get("from") in (None, r["item"]["id"]):
                item = _item(body.get("item"))
                if item["id"] != r["item"]["id"]:
                    r["item"] = item
                    _set(r, now, True, _num(body.get("pos")), wait=True, by=by)
                    _announce()
        elif do == "stall":
            exp = _expected(r, now)
            pos = _num(body.get("pos"), exp)
            if s["playing"] and not s["wait"] and len(r["people"]) > 1 and now - me["held"] > STALL_EVERY and exp - 12 < pos <= exp:
                me["held"] = now
                _set(r, now, True, pos, wait=True, by="")
        elif do == "ready":
            if body.get("seq") == s["seq"]:
                r["ready"].add(dev)
                r["ver"] += 1
                _cv.notify_all()
                _check_wait(r, now)
        elif do == "react":
            if body.get("emoji") in EMOJI:
                r["n"] += 1
                r["fun"] = [*r["fun"][-29:], {"n": r["n"], "emoji": body["emoji"], "name": by, "at": now}]
                r["ver"] += 1
                _cv.notify_all()
        elif do == "beat":
            me["rtt"] = min(_num(body.get("rtt"), me["rtt"]), 3.0)
            gap = body.get("gap")
            me["gap"] = round(float(gap), 3) if isinstance(gap, (int, float)) and math.isfinite(gap) else None
        else:
            raise ValueError("bad action")
        return _view(r, dev, now)


def poll(dev, code, ver):
    """Wait until something in the room changes."""
    end = time.time() + WAIT
    with _cv:
        while True:
            now = time.time()
            r = _get(code, dev)
            _prune(now)
            _check_wait(r, now)
            if r["ver"] != ver or now >= end:
                return _view(r, dev, now)
            _cv.wait(min(0.5 if r["st"]["wait"] else 5, end - now) + 0.001)


def handle(what, method, qs, user, body):
    """-> (json, status)"""
    try:
        if what == "time":
            return {"now": time.time()}, 200
        dev = str((qs.get("dev") or [""])[0] or body.get("dev") or "")[:80]
        if not dev:
            return {"error": "no device"}, 400
        if what == "poll" and method == "GET":
            try:
                ver = int((qs.get("ver") or ["-1"])[0])
            except ValueError:
                ver = -1
            return poll(dev, (qs.get("code") or [""])[0], ver), 200
        if method != "POST":
            return {"error": "not found"}, 404
        if what == "create":
            return create(user, dev, body), 200
        if what == "join":
            return join(user, dev, body), 200
        if what == "leave":
            leave(dev, body)
            return {"ok": True}, 200
        if what == "act":
            return act(dev, body), 200
        return {"error": "not found"}, 404
    except Gone:
        return {"error": "That room has closed"}, 410
    except ValueError as e:
        return {"error": str(e)[:100]}, 400
