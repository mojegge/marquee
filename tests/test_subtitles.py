import json, os, shutil, socket, subprocess, sys, tempfile, threading, unittest
from pathlib import Path
from unittest import mock

sys.path.insert(0, str(Path(__file__).resolve().parent.parent / "server"))
import subtitles as S


def stamp(t):
    return "%02d:%02d:%02d,000" % (t // 3600, t // 60 % 60, t % 60)


class Cues(unittest.TestCase):
    def test_reading_a_line(self):
        self.assertEqual(S.cue("00:01.500 --> 00:03.000\nHi\nthere"), {"s": 1.5, "e": 3.0, "t": "Hi\nthere"})
        self.assertEqual(S.cue("7\n01:00:01.000 --> 01:00:02.000 align:start\nHi")["s"], 3601.0)
        for junk in ("WEBVTT", "", "00:01.000 --> 00:02.000", "00:02.000 --> 00:01.000\nback to front"):
            self.assertIsNone(S.cue(junk))

    def test_bad_requests_never_reach_ffmpeg(self):
        ok = {"item": ["a" * 32], "source": ["b" * 32], "track": ["0"], "from": ["0"]}
        for bad in ({"item": ["../x"]}, {"source": [""]}, {"track": ["0:v"]}, {"track": ["-1"]}, {"from": ["nan"]}, {"from": ["-5"]}):
            handler = mock.Mock()
            with mock.patch.object(S.subprocess, "Popen") as run:
                S.serve(handler, "http://jellyfin", "token", {**ok, **bad})
            run.assert_not_called()
            self.assertEqual(handler.send_json.call_args[0][1], 400)


@unittest.skipUnless(shutil.which("ffmpeg"), "needs ffmpeg")
class Reading(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        d = tempfile.TemporaryDirectory()
        cls.addClassCleanup(d.cleanup)
        srt = Path(d.name, "a.srt")
        srt.write_text("".join(f"{i+1}\n{stamp(t)} --> {stamp(t+2)}\nline {t}\n\n" for i, t in enumerate(range(1, 118, 4))))
        other = Path(d.name, "b.srt")
        other.write_text("1\n00:00:05,000 --> 00:00:06,000\nother\n\n")
        cls.films = []
        for name, codec in (("t.mkv", "srt"), ("t.mp4", "mov_text")):
            film = str(Path(d.name, name))
            subprocess.run(["ffmpeg", "-v", "error", "-f", "lavfi", "-i", "color=s=64x36:r=10", "-i", str(other), "-i", str(srt), "-t", "120",
                            "-map", "0", "-map", "1", "-map", "2", "-c:v", "libx264", "-preset", "ultrafast", "-c:s", codec, film], check=True)
            cls.films.append(film)

    def read(self, film, start, leave=False):
        out, (here, there) = [], socket.socketpair()
        self.addCleanup(here.close)
        self.addCleanup(there.close)
        if leave:
            there.close()
        with mock.patch.object(S, "WINDOW", 20), mock.patch.object(S, "READ_RATE", 20), mock.patch.object(S, "SLACK", 5):
            proc, report = S.launch(film, 1, start)
            try:
                S.pump(proc, report, here, out.append, start)
            finally:
                proc.kill()
                proc.stdout.close()
                proc.wait()
                os.close(report)
        return b"".join(out).decode()

    def test_only_the_asked_track_and_stretch(self):
        for film in self.films:
            text = self.read(film, 60)
            rows = [json.loads(p.split("data: ", 1)[1]) for p in text.split("\n\n") if p.startswith("data: ")]
            self.assertTrue(text.startswith("event: ready"), text[:80])
            self.assertTrue(text.endswith('event: end\ndata: {"to": 80}\n\n'), text[-80:])
            self.assertEqual([r["t"] for r in rows if 61 <= r["s"] < 79], [f"line {t}" for t in range(61, 79, 4)])
            self.assertLess(rows[-1]["s"], 115)   # stopped, not read to the end of the film
            for r in rows:
                self.assertAlmostEqual(r["s"], int(r["t"].split()[1]), delta=0.1)

    def test_stops_when_the_viewer_leaves(self):
        self.assertNotIn("event: end", self.read(self.films[0], 0, leave=True))


if __name__ == "__main__":
    unittest.main()
