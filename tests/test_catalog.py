import io
import json
import sys
import types
import unittest
from contextlib import redirect_stderr
from pathlib import Path
from unittest.mock import Mock, patch

SERVER = str(Path(__file__).resolve().parents[1] / "server")
STUBS = {"yt_dlp": types.ModuleType("yt_dlp"), "ytmusicapi": types.ModuleType("ytmusicapi")}
STUBS["ytmusicapi"].YTMusic = Mock()
with patch.dict(sys.modules, STUBS), patch.object(sys, "path", [SERVER, *sys.path]):
    from server import app


def song(ident, album, **extra):
    return {"videoId": ident, "title": "Song " + ident, "album": album,
            "artists": [{"name": "Band", "id": "UCband"}], "duration_seconds": 60, **extra}


class Catalog(unittest.TestCase):
    def setUp(self):
        app._search_cache.clear()
        p = patch.object(app, "ytm")
        self.ytm = p.start()
        self.addCleanup(p.stop)

    def test_ratings(self):
        self.ytm.get_album.return_value = {"title": "LP", "tracks": [
            song("a", "LP", isExplicit=True), song("b", "LP", isExplicit=False),
            song("c", "LP", isClean=True)]}
        result = app.catalog("album", "release")
        self.assertTrue(result["explicit"])
        self.assertEqual([(t["explicit"], t["clean"]) for t in result["tracks"]],
                         [(True, False), (False, False), (False, True)])
        self.assertTrue(app.catalog_card({"browseId": "release", "explicit": True}, "album")["explicit"])

    def test_filter_is_per_user(self):
        import tempfile
        with tempfile.TemporaryDirectory() as folder, patch.object(app, "FILTER_DIR", folder):
            self.assertTrue(app.music_filter("one", True))
            self.assertFalse(app.music_filter("two"))
            self.assertTrue(app.music_filter("one"))
            self.assertEqual(app.batch_adder("", "one")({"explicit": True}), "skipped")
            self.assertFalse(app.music_filter("one", False))

    def test_album_page_songs_have_the_album_as_plain_text(self):
        self.ytm.get_album.return_value = {"title": "LP", "artists": [{"name": "Band", "id": "UCband"}],
            "tracks": [song("a", "LP"), song("b", None), song("c", "LP", isAvailable=False),
                       song("d", "LP", artists=None)]}
        out = app.catalog("album", "MPRElp")
        self.assertEqual([t["videoId"] for t in out["tracks"]], ["a", "b", "d"])
        for t in out["tracks"]:
            self.assertEqual((t["album"], t["albumId"], t["artistId"], t["artists"]),
                             ("LP", "MPRElp", "UCband", ["Band"]))

    def test_artist_page_songs(self):
        self.ytm.get_artist.return_value = {"name": "Band", "songs": {"results": [
            song("a", {"name": "LP", "id": "MPRElp"}), song("b", "Single"), song("c", None)]}}
        out = app.catalog("artist", "UCband")
        self.assertEqual([(t["album"], t["albumId"]) for t in out["tracks"]],
                         [("LP", "MPRElp"), ("Single", ""), ("", "")])

    def test_search_song_links(self):
        self.ytm.search.return_value = [song("a", {"name": "LP", "id": "MPRElp"}), song("b", "Single"), song("c", None)]
        out = app.search("song band")
        self.assertEqual([(t["album"], t["albumId"]) for t in out],
                         [("LP", "MPRElp"), ("Single", ""), ("", "")])

    def test_errors_never_show_code(self):
        h = Mock(headers={"X-Emby-Token": "t"}, path="/api/catalog?kind=album&q=MPRElp")
        self.ytm.get_album.side_effect = AttributeError("'str' object has no attribute 'get'")
        with patch.object(app, "check_token", return_value={"Id": "u"}), redirect_stderr(io.StringIO()):
            app.H.route(h, "GET")
        body, status = h.send_json.call_args.args
        self.assertEqual(status, 500)
        self.assertNotIn("attribute", json.dumps(body))


if __name__ == "__main__":
    unittest.main()
