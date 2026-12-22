import io, json, os, sys, tempfile, time, unittest
from pathlib import Path
from unittest import mock

sys.path.insert(0, str(Path(__file__).resolve().parent.parent / "server"))
import animated

M3U = """#EXTM3U
#EXT-X-I-FRAME-STREAM-INF:BANDWIDTH=9,CODECS="avc1.64001f",RESOLUTION=768x768,URI="trick.m3u8"
#EXT-X-STREAM-INF:AVERAGE-BANDWIDTH=9999,BANDWIDTH=100,CODECS="avc1.64001f",RESOLUTION=486x486
small.m3u8
#EXT-X-STREAM-INF:AVERAGE-BANDWIDTH=1,BANDWIDTH=200,CODECS="avc1.64001f",RESOLUTION=768x768
right.m3u8
#EXT-X-STREAM-INF:BANDWIDTH=300,CODECS="hvc1.2",RESOLUTION=768x768
hevc.m3u8
#EXT-X-STREAM-INF:BANDWIDTH=900,CODECS="avc1.640020",RESOLUTION=1080x1080
large.m3u8
"""


def page(art):
    d = {"data": [{"data": {"sections": [{"items": [{"videoArtwork": art}]}, {"items": [{"videoArtwork": {"dictionary": {"motionDetailSquare": {"video": "other"}}}}]}]}}]}
    return '<script type="application/json" id="serialized-server-data">' + json.dumps(d) + "</script>"


class Animated(unittest.TestCase):
    def setUp(self):
        t = tempfile.TemporaryDirectory()
        self.addCleanup(t.cleanup)
        for p in (mock.patch.object(animated, "DIR", t.name), mock.patch.object(animated, "GAP", 0), mock.patch.object(animated, "_failed", {})):
            p.start()
            self.addCleanup(p.stop)

    def test_only_the_same_album(self):
        rows = [{"artistName": "Ana", "collectionName": n, "collectionViewUrl": f"https://music.apple.com/gb/album/{i}?uo=4"}
                for i, n in enumerate(["Blue", "Blue (Deluxe)", "Blue - EP", "BLUE [Explicit]"])]
        rows.append({"artistName": "Ana Tribute", "collectionName": "Blue", "collectionViewUrl": "https://music.apple.com/gb/album/9"})
        self.assertEqual([p[-1] for p in animated.matches(rows, "Ana", "Blue")], ["0", "2", "3", "1"])      # the deluxe one last
        self.assertEqual([p[-1] for p in animated.matches(rows, "Ana", "Blue (Deluxe)")], ["1", "0", "2", "3"])

    def test_album_missing_from_search(self):
        row = lambda who, name, n, i=7: {"artistName": who, "artistId": i, "collectionName": name, "collectionViewUrl": f"https://music.apple.com/gb/album/{n}"}
        asked = []
        def itunes(what, **q):
            asked.append(what)
            return [row("Ana", "Red - Single", 1), row("Ana Tribute", "Blue", 2, 8)] if what == "search" else [{"artistName": "Ana"}, row("Ana", "Blue", 3), row("Ana", "Green", 4)]
        with mock.patch.object(animated, "itunes", itunes):
            self.assertEqual(animated.pages("Ana", "Blue"), ["https://music.apple.com/gb/album/3"])
            self.assertEqual(animated.pages("Ana", "Green"), ["https://music.apple.com/gb/album/4"])
            self.assertEqual(asked, ["search", "lookup"])       # the second album came from the kept list

    def test_names(self):
        same = animated.album_name
        self.assertEqual({same("TEC"), same("TEC (2023)"), same("TEC (Bonus)"), same("TEC (Bonus Track Version)"), same("TEC - EP")}, {"tec"})
        self.assertNotEqual(same("TEC"), same("TEC (Deluxe)"))
        self.assertEqual(same("1989"), "1989")
        base = animated.base_name
        self.assertEqual({base("Demons"), base("Demons (Digital Deluxe)"), base("Demons (Complete Edition) (2022)"), base("Demons [Deluxe] [Explicit]")}, {"demons"})
        self.assertEqual(base("1989 (Taylor's Version) [Deluxe]"), base("1989 (Taylor's Version)"))
        self.assertNotEqual(base("1989 (Taylor's Version)"), base("1989"))
        self.assertNotEqual(base("Demons (Deluxe Live)"), base("Demons"))
        self.assertIn("gunna", animated.credited("Young Stoner Life, Young Thug & Gunna"))
        self.assertIn("tylerthecreator", animated.credited("Tyler, The Creator"))

    def test_page(self):
        self.assertEqual(animated.loop_link(page({"dictionary": {"motionDetailSquare": {"video": "mine"}}})), "mine")
        self.assertEqual(animated.loop_link(page(None)), "")      # never another album's
        self.assertEqual(animated.loop_link("<html>"), "")

    def test_version(self):
        self.assertEqual(animated.pick(M3U, "https://x/a/b.m3u8"), "https://x/a/right.m3u8")

    def test_protected_is_left_alone(self):
        with mock.patch.object(animated, "get", side_effect=[M3U.encode(), b'#EXT-X-KEY:METHOD=SAMPLE-AES\nv.mp4\n']):
            self.assertFalse(animated.save("https://mvod.itunes.apple.com/a.m3u8", os.path.join(animated.DIR, "x.mp4")))

    def test_other_hosts_refused(self):
        with self.assertRaises(ValueError):
            animated.get("https://example.com/a", "music.apple.com", 10)

    def test_none_is_remembered_but_errors_are_retried(self):
        with mock.patch.object(animated, "pages", return_value=[]) as p:
            self.assertEqual((animated.find("Ana", "Blue"), animated.find("Ana", "Blue")), ("", ""))
            self.assertEqual(p.call_count, 1)
            self.assertEqual(animated.find("Ana", "Singles"), "")
        with mock.patch.object(animated, "pages", side_effect=OSError) as p:
            with self.assertRaises(OSError):
                animated.find("Ana", "Red")
            with self.assertRaises(OSError):
                animated.find("Ana", "Red")
            self.assertEqual(p.call_count, 1)       # not asked again straight away
            animated._failed.clear()
            with self.assertRaises(OSError):
                animated.find("Ana", "Red")

    def test_parts(self):
        Path(animated.DIR, "a.mp4").write_bytes(b"0123456789")
        def ask(rng):
            h = mock.Mock(headers={"Range": rng} if rng else {}, wfile=io.BytesIO())
            animated.send(h, "a", "GET")
            return h.send_response.call_args[0][0], h.wfile.getvalue()
        self.assertEqual(ask(None), (200, b"0123456789"))
        self.assertEqual(ask("bytes=0-1"), (206, b"01"))
        self.assertEqual(ask("bytes=7-"), (206, b"789"))
        self.assertEqual(ask("bytes=-2"), (206, b"89"))
        self.assertEqual(ask("bytes=50-"), (416, b""))


if __name__ == "__main__":
    unittest.main()
