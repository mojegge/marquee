"""Movie match: two or more people swipe the same films, each on their own screen.

Rooms live in memory and expire by themselves; a restart just ends the game.
GET  /match          open rooms somebody else started
POST /match          {items:[ids], kids} -> a new room
GET  /match/<code>   ?dev=  join it, or see how it's going
POST /match/<code>   {dev, id, yes}
"""
import json, re, secrets, threading, time

LIFE = 45 * 60      # seconds since the last move
OPEN = 15 * 60      # how long a room is offered to others
ABC = "ABCDEFGHJKMNPQRSTUVWXYZ23456789"
_lock = threading.Lock()
_rooms = {}


def _prune(now):
    for c in [c for c, r in _rooms.items() if now - r["seen"] > LIFE]:
        del _rooms[c]
    while len(_rooms) > 50:
        del _rooms[min(_rooms, key=lambda c: _rooms[c]["seen"])]


def _view(code, r, me):
    people = list(r["people"].values())
    full = len(people) > 1
    return {"code": code, "items": r["items"], "kids": r["kids"],
            "people": [{"name": p["name"], "done": len(p["votes"]), "me": k == me} for k, p in r["people"].items()],
            "mine": r["people"].get(me, {}).get("votes", {}),
            "matches": [i for i in r["items"] if full and all(p["votes"].get(i) for p in people)]}


def request(method, code, body, dev, user):
    """Returns (json, status)."""
    now, name = time.time(), str(user.get("Name") or "Someone")[:40]
    me = "%s:%s" % (user["Id"], dev)
    if not dev:
        return {"error": "no device"}, 400
    with _lock:
        _prune(now)
        if not code:
            if method == "GET":
                return {"rooms": [{"code": c, "host": r["host"], "kids": r["kids"], "count": len(r["items"])}
                                  for c, r in sorted(_rooms.items(), key=lambda kv: -kv[1]["at"])
                                  if now - r["at"] < OPEN and me not in r["people"]]}, 200
            items = body.get("items")
            if not isinstance(items, list) or not 2 <= len(items) <= 40 or \
                    not all(isinstance(i, str) and re.fullmatch(r"[0-9a-fA-F-]{32,36}", i) for i in items):
                return {"error": "bad films"}, 400
            code = "".join(secrets.choice(ABC) for _ in range(5))
            _rooms[code] = {"at": now, "seen": now, "host": name, "kids": bool(body.get("kids")),
                            "items": list(dict.fromkeys(items)), "people": {me: {"name": name, "votes": {}}}}
            return _view(code, _rooms[code], me), 200
        r = _rooms.get(code)
        if not r:
            return {"error": "That game has finished"}, 404
        if me not in r["people"]:
            if len(r["people"]) >= 8:
                return {"error": "That game is full"}, 409
            r["people"][me] = {"name": name, "votes": {}}
        r["seen"] = now
        if method == "POST":
            if body.get("id") not in r["items"]:
                return {"error": "bad film"}, 400
            r["people"][me]["votes"][body["id"]] = bool(body.get("yes"))
        return _view(code, r, me), 200


def handle(h, method, code, qs, user):
    body = {}
    if method == "POST":
        n = int(h.headers.get("Content-Length") or 0)
        body = json.loads(h.rfile.read(min(n, 20000)) or b"{}")
        if not isinstance(body, dict):
            body = {}
    dev = str(body.get("dev") or (qs.get("dev") or [""])[0])[:80]
    h.send_json(*request(method, code, body, dev, user))
