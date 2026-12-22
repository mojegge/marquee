import io, json, os, shutil, subprocess, sys, tempfile, threading, time, unittest, urllib.error, urllib.request, zipfile
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

TMP = tempfile.mkdtemp()
os.environ["MUSIC_DIR"] = TMP
sys.path.insert(0, os.path.join(os.path.dirname(__file__), "..", "server"))
import albums


class Handler(BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"
    def log_message(self, *a): pass
    def send_json(self, obj, code=200):
        b = json.dumps(obj).encode()
        self.send_response(code)
        self.send_header("Content-Length", str(len(b)))
        self.end_headers()
        self.wfile.write(b)
    def send_picture(self, f):
        self.send_json({"size": os.path.getsize(f)})
    def go(self):
        albums.handle(self, self.command, self.path, {"Id": self.headers.get("X-User", "me")}, lambda: None)
    do_GET = do_POST = do_PUT = do_DELETE = go


def sound(ext, seconds=1, **tags):
    f = os.path.join(TMP, "make" + ext)
    meta = [x for k, v in tags.items() for x in ("-metadata", f"{k}={v}")]
    subprocess.run(["ffmpeg", "-v", "error", "-y", "-f", "lavfi", "-i", f"sine=duration={seconds}", *meta, f], check=True)
    with open(f, "rb") as fh:
        data = fh.read()
    os.remove(f)
    return data


JPG = b"\xff\xd8\xff\xe0" + b"x" * 500


@unittest.skipUnless(shutil.which("ffmpeg"), "needs ffmpeg")
class Albums(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.server = ThreadingHTTPServer(("127.0.0.1", 0), Handler)
        threading.Thread(target=cls.server.serve_forever, daemon=True).start()
        albums.KEEP_FREE = 0
        cls.flac = sound(".flac", 20)       # more than one piece is covered by test_pieces

    @classmethod
    def tearDownClass(cls):
        cls.server.shutdown()
        shutil.rmtree(TMP)

    def setUp(self):
        for f in os.listdir(TMP):
            shutil.rmtree(os.path.join(TMP, f))

    def call(self, method, path, body=None, user="me"):
        data = body if isinstance(body, bytes) else json.dumps(body).encode() if body is not None else None
        r = urllib.request.Request(f"http://127.0.0.1:{self.server.server_port}/albums{path}", data, {"X-User": user}, method=method)
        try:
            with urllib.request.urlopen(r) as x:
                return x.status, json.load(x)
        except urllib.error.HTTPError as e:
            return e.code, json.load(e)

    def wait(self, uid):
        for _ in range(200):
            st = self.call("GET", "/" + uid)[1]
            if st["state"] not in ("checking", "saving"):
                return st
            time.sleep(.05)
        self.fail("took too long")

    def send(self, files):
        code, r = self.call("POST", "", {"files": [{"name": n, "size": len(b)} for n, b in files]})
        self.assertEqual(code, 200, r)
        for n, (_, b) in enumerate(files):
            for k in range(0, len(b), r["chunk"]):
                self.assertEqual(self.call("PUT", f"/{r['id']}/{n}/{k // r['chunk']}", b[k:k + r["chunk"]])[0], 200)
        self.assertEqual(self.call("POST", f"/{r['id']}/check", {})[0], 200)
        return r["id"], self.wait(r["id"])

    def save(self, uid, found, **more):
        code, r = self.call("POST", f"/{uid}/save", {"albums": [{**a, "cover": a["id"] if a["cover"] else None} for a in found], **more})
        return (code, r) if code != 200 else (code, self.wait(uid))

    def tree(self):
        return sorted(os.path.relpath(os.path.join(d, f), TMP) for d, _, fs in os.walk(TMP) for f in fs if ".marquee" not in d)

    def test_tagged_folder_with_two_discs(self):
        tag = dict(album="Blue", album_artist="Joni", artist="Joni", date="1971")
        uid, st = self.send([
            ("Blue/CD2/01 b.mp3", sound(".mp3", title="Second", track="1", **tag)),
            ("Blue/CD1/02 a.flac", sound(".flac", title="Two", track="2/9", **tag)),
            ("Blue/CD1/01 a.m4a", sound(".m4a", title="One?", track="1", **{**tag, "artist": "Joni & James"})),
            ("Blue/cover.jpg", JPG)])
        self.assertEqual(st["state"], "ready", st)
        self.assertEqual([(a["artist"], a["album"], a["year"], a["cover"]) for a in st["albums"]], [("Joni", "Blue", "1971", True)])
        self.assertEqual([t["title"] for t in st["albums"][0]["tracks"]], ["One?", "Two", "Second"])
        a = st["albums"][0]
        a["artist"] = "Joni Mitchell"
        code, st = self.save(uid, [a])
        self.assertEqual((code, st["state"], st["saved"]), (200, "done", 3))
        self.assertEqual(self.tree(), ["Joni Mitchell/Blue/" + n for n in ("1-01 - One.m4a", "1-02 - Two.flac", "2-01 - Second.mp3", "cover.jpg")])
        t = albums.read_tags(os.path.join(TMP, "Joni Mitchell/Blue/1-01 - One.m4a"))
        self.assertEqual((t["title"], t["artist"], t["albumartist"], t["discnumber"][0]), ("One?", "Joni & James", "Joni Mitchell", "1"))
        self.assertEqual(albums.read_tags(os.path.join(TMP, "Joni Mitchell/Blue/2-01 - Second.mp3"))["artist"], "Joni Mitchell")

    def test_untagged_zip_uses_its_names(self):
        z = io.BytesIO()
        with zipfile.ZipFile(z, "w") as f:
            for n in ("01 First.wav", "02 - Last.ogg"):
                f.writestr(n, sound(n[-4:]))
            f.writestr("../../evil.mp3", b"not music")
            f.writestr("__MACOSX/._01 First.wav", b"junk")
            f.writestr("run.sh", b"junk")
        uid, st = self.send([("Some Band - The Record (2019).zip", z.getvalue())])
        self.assertEqual(st["skipped"], ["evil.mp3"])
        rec = [a for a in st["albums"] if a["tracks"]]
        self.assertEqual([(a["artist"], a["album"], a["year"]) for a in rec], [("Some Band", "The Record", "2019")])
        self.assertEqual(self.save(uid, rec)[1]["state"], "done")
        self.assertEqual(self.tree(), ["Some Band/The Record/01 - First.wav", "Some Band/The Record/02 - Last.ogg"])
        self.assertEqual(albums.read_tags(os.path.join(TMP, "Some Band/The Record/01 - First.wav"))["album"], "The Record")

    def test_names_cannot_leave_the_library(self):
        uid, st = self.send([("../../x/01 a.flac", self.flac)])
        a = {**st["albums"][0], "artist": "../../etc", "album": "/..hidden/ok"}
        a["tracks"][0]["title"] = "../../../boom\0"
        self.assertEqual(self.save(uid, [a])[1]["state"], "done")
        self.assertEqual(self.tree(), ["etc/hiddenok/01 - ......boom.flac"])
        self.assertEqual(albums.safe_name("..."), "Unknown")
        self.assertLessEqual(len(albums.safe_name("é" * 400).encode()), 150)

    def test_existing_album_is_never_overwritten(self):
        for merge, titles in ((False, ("A", "B")), (True, ("A", "C"))):
            uid, st = self.send([(f"0{i} {t}.flac", self.flac) for i, t in enumerate(titles, 1)])
            a = {**st["albums"][0], "artist": "X" if not merge else "x", "album": "Y"}
            if merge:
                code, r = self.save(uid, [a])
                self.assertEqual((code, r["exists"][0]["songs"]), (409, 2))
            self.assertEqual(self.save(uid, [a], merge=merge)[1]["saved"], 1 if merge else 2)
        self.assertEqual(self.tree(), ["X/Y/01 - A.flac", "X/Y/02 - B.flac", "X/Y/02 - C.flac"])

    def test_pieces(self):
        big = sound(".wav", 15)
        self.assertGreater(len(big), albums.CHUNK)
        _, r = self.call("POST", "", {"files": [{"name": "a.wav", "size": len(big)}]})
        self.assertEqual(self.call("PUT", f"/{r['id']}/0/1", big[albums.CHUNK:])[0], 200)
        self.assertEqual(self.call("POST", f"/{r['id']}/check", {})[0], 409)
        self.assertEqual(self.call("PUT", f"/{r['id']}/0/0", big[:100])[0], 400)
        self.assertEqual(self.call("PUT", f"/{r['id']}/0/2", b"x")[0], 400)
        self.assertEqual(self.call("GET", "/" + r["id"], user="someone else")[0], 404)
        self.assertEqual(self.call("PUT", f"/{r['id']}/0/0", big[:albums.CHUNK])[0], 200)
        with open(os.path.join(albums.ROOT, r["id"], "0.wav"), "rb") as f:
            self.assertEqual(f.read(), big)

    def test_refuses_what_is_not_music(self):
        for name, size, code in (("a.exe", 5, 415), (".a.mp3", 5, 415), ("a.mp3", 0, 400), ("a.mp3", albums.MAX_TOTAL + 1, 413), ("a.jpg", albums.MAX_IMAGE + 1, 413)):
            self.assertEqual(self.call("POST", "", {"files": [{"name": name, "size": size}]})[0], code, name)
        self.assertEqual(self.send([("fake.mp3", b"MZ" * 500)])[1]["state"], "error")
        self.assertEqual(self.send([("fake.zip", b"PK" * 500)])[1]["state"], "error")

    def test_zip_bomb(self):
        z = io.BytesIO()
        with zipfile.ZipFile(z, "w", zipfile.ZIP_DEFLATED) as f:
            f.writestr("a.wav", b"\0" * 5_000_000)
        old, albums.MAX_TOTAL = albums.MAX_TOTAL, 1_000_000
        try:
            st = self.send([("b.zip", z.getvalue())])[1]
        finally:
            albums.MAX_TOTAL = old
        self.assertIn("too big", st["error"])

    def test_save_carries_on_after_a_restart(self):
        uid, st = self.send([("01 A.flac", self.flac), ("02 B.flac", self.flac)])
        s = albums.load(uid)
        s["moves"] = albums.plan(s, {"albums": [{**st["albums"][0], "artist": "X", "album": "Y"}]})
        s["state"] = "saving"
        albums.store(s)
        os.makedirs(os.path.join(TMP, "X/Y"))
        os.rename(os.path.join(albums.ROOT, uid, "0.flac"), os.path.join(TMP, "X/Y/01 - A.flac"))
        albums.resume()
        self.assertEqual(self.wait(uid)["state"], "done")
        self.assertEqual(self.tree(), ["X/Y/01 - A.flac", "X/Y/02 - B.flac"])


if __name__ == "__main__":
    unittest.main()
