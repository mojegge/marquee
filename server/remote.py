"""Remote control between a user's own Marquee windows (phone <-> laptop).

Each open Marquee window is a "device". It reports what it is playing, and
long-polls for commands sent to it. Everything lives in memory: a restart
just means each window reports itself again within a few seconds.
"""
import threading, time

ALIVE = 45          # a window that hasn't reported for this long is gone
WAIT = 20           # long-poll hold, seconds
_cv = threading.Condition()
_users = {}         # user id -> {"ver": int, "devs": {dev: {...}}, "cmds": {dev: [..]}}


_rooms = {"ver": 1, "list": []}      # open watch-together rooms, shown to everyone signed in


def announce(rooms):
    with _cv:
        if rooms != _rooms["list"]:
            _rooms["list"] = rooms
            _rooms["ver"] += 1
            _cv.notify_all()


def _u(uid):
    return _users.setdefault(uid, {"ver": 0, "devs": {}, "cmds": {}})


def _prune(u, now):
    gone = [d for d, x in u["devs"].items() if now - x["seen"] > ALIVE]
    for d in gone:
        u["devs"].pop(d, None)
        u["cmds"].pop(d, None)
    if gone:
        u["ver"] += 1


def _list(u, me):
    return [{"id": d, "name": x["name"], "state": x["state"], "at": x["at"], "me": d == me}
            for d, x in sorted(u["devs"].items(), key=lambda kv: -kv[1]["at"])]


def report(uid, dev, name, state, bump=True):
    """A window says what it's playing. bump=False for a plain heartbeat."""
    now = time.time()
    with _cv:
        u = _u(uid)
        old = u["devs"].get(dev)
        u["devs"][dev] = {"name": str(name or "Browser")[:40], "seen": now,
                          "state": state if state is not None else (old or {}).get("state"),
                          "at": now if (bump or not old) else old["at"]}
        if bump or not old:
            u["ver"] += 1
            _cv.notify_all()
        return u["ver"]


def leave(uid, dev):
    with _cv:
        u = _u(uid)
        if u["devs"].pop(dev, None):
            u["ver"] += 1
            _cv.notify_all()


def command(uid, to, cmd):
    with _cv:
        u = _u(uid)
        if to not in u["devs"]:
            return False
        q = u["cmds"].setdefault(to, [])
        q.append(cmd)
        del q[:-20]
        _cv.notify_all()
        return True


def poll(uid, dev, ver, rooms=None):
    """Wait until there's a command for this window, or the devices or open rooms changed."""
    end = time.time() + WAIT
    with _cv:
        while True:
            u = _u(uid)
            now = time.time()
            _prune(u, now)
            if dev in u["devs"]:
                u["devs"][dev]["seen"] = now
            cmds = u["cmds"].pop(dev, [])
            if cmds or u["ver"] != ver or rooms not in (None, _rooms["ver"]) or now >= end:
                return {"ver": u["ver"], "cmds": cmds, "devices": _list(u, dev), "now": now,
                        "rooms": _rooms["list"], "roomsVer": _rooms["ver"]}
            _cv.wait(min(5, end - now))
