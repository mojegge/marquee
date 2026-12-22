import sys, unittest
from pathlib import Path
sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "server"))
import moviematch as m

A, B = {"Id": "a", "Name": "Ann"}, {"Id": "b", "Name": "Bo"}
F = ["%032x" % i for i in range(3)]


class Match(unittest.TestCase):
    def setUp(self):
        m._rooms.clear()

    def test_two_people_match_only_on_shared_yes(self):
        room, st = m.request("POST", None, {"items": F}, "d1", A)
        self.assertEqual(st, 200)
        code = room["code"]
        self.assertEqual(m.request("POST", code, {"id": F[0], "yes": True}, "d1", A)[0]["matches"], [])
        self.assertEqual(m.request("GET", None, {}, "d2", B)[0]["rooms"][0]["host"], "Ann")
        self.assertEqual(m.request("GET", None, {}, "d1", A)[0]["rooms"], [])
        m.request("POST", code, {"id": F[1], "yes": True}, "d2", B)
        got = m.request("POST", code, {"id": F[0], "yes": True}, "d2", B)[0]
        self.assertEqual(got["matches"], [F[0]])
        self.assertEqual(sorted(p["done"] for p in got["people"]), [1, 2])

    def test_same_login_on_two_devices_counts_as_two(self):
        code = m.request("POST", None, {"items": F}, "d1", A)[0]["code"]
        self.assertEqual(len(m.request("GET", code, {}, "d2", A)[0]["people"]), 2)

    def test_bad_input(self):
        self.assertEqual(m.request("POST", None, {"items": ["../x", "y"]}, "d", A)[1], 400)
        self.assertEqual(m.request("GET", "ZZZZZ", {}, "d", A)[1], 404)
        code = m.request("POST", None, {"items": F}, "d1", A)[0]["code"]
        self.assertEqual(m.request("POST", code, {"id": "nope", "yes": True}, "d1", A)[1], 400)

    def test_rooms_expire(self):
        code = m.request("POST", None, {"items": F}, "d1", A)[0]["code"]
        m._rooms[code]["seen"] -= m.LIFE + 1
        self.assertEqual(m.request("GET", code, {}, "d1", A)[1], 404)


if __name__ == "__main__":
    unittest.main()
