import os, subprocess, sys, tempfile, unittest
from pathlib import Path
from unittest import mock

sys.path.insert(0, str(Path(__file__).resolve().parent.parent / "server"))
import albums, covers, stems


def picture(w, h, colour):
    return subprocess.run(["ffmpeg", "-v", "error", "-f", "lavfi", "-i", f"color={colour}:s={w}x{h}", "-frames:v", "1",
                           "-f", "image2pipe", "-c:v", "mjpeg", "-"], capture_output=True, check=True).stdout


def row(title, artist, host="lh3.googleusercontent.com", **more):
    return {"title": title, "artists": [{"name": artist}], "thumbnails": [{"url": f"https://{host}/x=w60-h60-l90"}], **more}


class Yt:
    def __init__(self, albums=(), songs=()):
        self.rows = {"albums": albums, "songs": songs}

    def search(self, q, filter, limit):
        return self.rows[filter]


class Find(unittest.TestCase):
    def test_same_album_only(self):
        yt = Yt([row("Cry Baby (Deluxe Edition)", "Melanie Martinez"), row("Cry Baby", "Someone Else")])
        self.assertEqual(covers.find(yt, "Melanie Martinez", "Cry Baby", "Pacify Her"), "")
        yt.rows["albums"].append(row("Cry Baby", "Melanie Martinez"))
        self.assertIn("=w1000-h1000", covers.find(yt, "Melanie Martinez", "Cry Baby", "Pacify Her"))

    def test_falls_back_to_the_song_on_that_album(self):
        yt = Yt([], [row("Play Date", "Melanie Martinez", album={"name": "Viral Anthems"})])
        self.assertTrue(covers.find(yt, "Melanie Martinez", "Viral Anthems", "Play Date"))
        self.assertEqual(covers.find(yt, "Melanie Martinez", "Cry Baby", "Play Date"), "")
        self.assertTrue(covers.find(yt, "Melanie Martinez", "", "Play Date"))

    def test_video_stills_are_refused(self):
        self.assertEqual(covers.find(Yt([row("A", "B", host="i.ytimg.com")]), "B", "A", ""), "")


class Repair(unittest.TestCase):
    def test_swaps_picture_and_keeps_sound_stem_and_backup(self):
        with tempfile.TemporaryDirectory() as d:
            root, folder = Path(d) / "music", Path(d) / "music/Melanie/Cry Baby"
            folder.mkdir(parents=True)
            song = folder / "Pacify Her.opus"
            subprocess.run(["ffmpeg", "-v", "error", "-f", "lavfi", "-i", "sine=d=2", "-c:a", "libopus", "-metadata", "artist=Melanie",
                            "-metadata", "album=Cry Baby", "-metadata", "title=Pacify Her", str(song)], check=True)
            still, cover = picture(480, 360, "black"), picture(300, 300, "pink")
            covers.embed(str(song), still)
            sound = lambda: subprocess.run(["ffmpeg", "-v", "error", "-i", str(song), "-map", "0:a", "-f", "md5", "-"],
                                           capture_output=True, check=True).stdout
            before = sound()
            os.utime(song, (1000, 1000))
            stem = stems.location(root, song.relative_to(root))
            stem.parent.mkdir()
            stem.write_bytes(b"stem")
            yt = Yt([row("Cry Baby", "Melanie")])
            with mock.patch.object(covers, "BACKUP", d + "/backup"), mock.patch.object(covers, "fetch", return_value=cover), \
                    mock.patch.object(albums, "_own"):
                covers.repair(yt, str(root), pause=0)
                self.assertEqual(albums.embedded_cover(str(song)), still)
                covers.repair(yt, str(root), apply=True, pause=0)
            self.assertEqual(albums.embedded_cover(str(song)), cover)
            self.assertEqual(sound(), before)
            self.assertEqual((folder / "cover.jpg").read_bytes(), cover)
            self.assertEqual((Path(d) / "backup/Melanie/Cry Baby/Pacify Her.opus.jpg").read_bytes(), still)
            self.assertEqual(stems.location(root, song.relative_to(root)).read_bytes(), b"stem")
            self.assertEqual(sorted(p.name for p in folder.iterdir()), ["Pacify Her.opus", "cover.jpg"])
            self.assertEqual(covers.wrong(str(root)), {})


if __name__ == "__main__":
    unittest.main()
