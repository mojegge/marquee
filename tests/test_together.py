import os, sys, time, unittest

sys.path.insert(0, os.path.join(os.path.dirname(__file__), "..", "server"))
import remote, together

A, B = {"Id": "a", "Name": "Ann"}, {"Id": "b", "Name": "Bob"}
FILM, NEXT = {"id": "film1", "title": "Film"}, {"id": "film2", "title": "Next"}


def post(what, dev, user=A, **body):
    return together.handle(what, "POST", {}, user, {"dev": dev, **body})


class Clock:
    now = 1000.0

    def time(self):
        return self.now


class Together(unittest.TestCase):
    def setUp(self):
        together._rooms.clear()
        self.real, self.clock = together.time, Clock()
        together.time = self.clock
        self.code = post("create", "a1", item=FILM, pos=60)[0]["code"]

    def tearDown(self):
        together.time = self.real

    def act(self, dev, **body):
        return post("act", dev, code=self.code, **body)[0]

    def start(self, *devs):
        for d in devs:
            r = self.act(d, do="ready", seq=together._rooms[self.code]["seq"])
        self.clock.now = r["st"]["at"]
        return r

    def test_waits_for_buffering_then_starts_a_moment_ahead(self):
        self.assertTrue(together._rooms[self.code]["st"]["wait"])
        r = self.act("a1", do="ready", seq=1)
        self.assertFalse(r["st"]["wait"])
        self.assertGreater(r["st"]["at"], self.clock.now)

    def test_joining_does_not_disturb_the_room(self):
        before = dict(self.start("a1")["st"])
        r, status = post("join", "b1", B, code=self.code.lower())
        self.assertEqual((status, r["st"], len(r["people"])), (200, before, 2))

    def test_pause_lands_on_the_frame_that_was_seen(self):
        self.start("a1")
        self.clock.now += 10
        self.assertEqual(self.act("a1", do="pause", pos=69.9)["st"]["pos"], 69.9)
        self.act("a1", do="play")
        self.start("a1") if together._rooms[self.code]["st"]["wait"] else None
        self.assertLess(self.act("a1", do="pause", pos=5000)["st"]["pos"], 71)   # not believable

    def test_skip_waits_for_everyone_but_not_for_ever(self):
        self.start("a1")
        post("join", "b1", B, code=self.code)
        s = self.act("a1", do="seek", pos=300)["st"]
        self.assertTrue(self.act("a1", do="ready", seq=s["seq"])["st"]["wait"])
        self.clock.now += together.HOLD + 1
        self.assertFalse(together.poll("a1", self.code, -1)["st"]["wait"])

    def test_leaving_releases_the_wait(self):
        self.start("a1")
        post("join", "b1", B, code=self.code)
        s = self.act("a1", do="seek", pos=300)["st"]
        self.act("a1", do="ready", seq=s["seq"])
        post("leave", "b1", B, code=self.code)
        self.assertFalse(together.poll("a1", self.code, -1)["st"]["wait"])

    def test_two_players_reaching_the_end_move_on_once(self):
        post("join", "b1", B, code=self.code)
        one = self.act("a1", do="item", item=NEXT, **{"from": "film1"})
        two = self.act("b1", do="item", item=NEXT, **{"from": "film1"})
        self.assertEqual(one["st"]["seq"], two["st"]["seq"])

    def test_room_survives_a_restart(self):
        together._rooms.clear()
        self.assertEqual(post("act", "a1", code=self.code, do="play")[1], 410)
        r, status = post("join", "a1", code=self.code, revive={"item": FILM, "pos": 99, "playing": True})
        self.assertEqual((status, r["code"], r["st"]["pos"]), (200, self.code, 99))
        self.assertEqual(post("join", "b1", B, code=self.code, revive={"item": NEXT, "pos": 1})[0]["item"]["id"], "film1")

    def test_only_members_can_control_and_bad_input_is_refused(self):
        self.assertEqual(post("act", "zz", B, code=self.code, do="pause")[1], 410)
        self.assertEqual(post("create", "c", item={"id": "../x"})[1], 400)
        self.assertEqual(post("act", "a1", code=self.code, do="nope")[1], 400)
        self.assertEqual(self.act("a1", do="seek", pos="NaN")["st"]["pos"], 0)

    def test_rooms_are_announced_and_removed(self):
        self.assertEqual(remote._rooms["list"][-1]["people"], ["Ann"])
        post("leave", "a1", code=self.code)
        self.assertEqual(remote._rooms["list"], [])

    def test_a_window_that_vanished_stops_inviting_people(self):
        # phone locked or laptop shut: nobody is left to poll, and it never said goodbye
        self.start("a1")
        self.clock.now += together.ALIVE + 1
        for _ in range(100):
            with together._cv:
                together._cv.notify_all()   # hurry the sweeper's next look
            if not remote._rooms["list"]:
                break
            time.sleep(0.02)
        self.assertEqual((remote._rooms["list"], together._rooms), ([], {}))

    def idle(self):
        together.poll("a1", self.code, -1)
        return remote._rooms["list"][-1]["idle"]

    def test_a_forgotten_room_goes_quiet_but_can_still_be_joined(self):
        self.start("a1")
        self.assertFalse(self.idle())
        self.act("a1", do="pause")
        self.assertFalse(self.idle())
        for _ in range(12):                 # the window is still open, on pause
            self.clock.now += 30
            quiet = self.idle()
        self.assertTrue(quiet)
        self.act("a1", do="play")
        self.assertFalse(self.idle())
        self.assertEqual(post("join", "b1", B, code=self.code)[1], 200)

    def test_a_finished_film_goes_quiet(self):
        self.code = post("create", "a1", item={**FILM, "dur": 100}, pos=60)[0]["code"]
        self.start("a1")
        self.assertFalse(self.idle())
        self.clock.now += 39
        self.assertFalse(self.idle())
        self.clock.now += 2
        self.assertTrue(self.idle())


if __name__ == "__main__":
    unittest.main()
