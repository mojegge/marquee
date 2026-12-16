import tempfile
import unittest
from unittest.mock import patch
from pathlib import Path
from server import movie_index as idx


class MovieIndexTest(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        config = patch.multiple(idx, DB=str(Path(tmp.name) / "movies.db"), _ready=False)
        config.start()
        self.addCleanup(config.stop)

    def test_repeat_and_offline_search(self):
        film = dict(id="tt1234567", name="Example Film", runtime="120 min")
        with patch.object(idx, "fetch", return_value={"metas": [film]}) as fetch:
            self.assertFalse(idx.ready())
            first = idx.search("Example film")
            self.assertTrue(idx.ready())
            self.assertEqual(idx.search("EXAMPLE   FILM"), first)
            fetch.assert_called_once()
        with patch.object(idx, "fetch", side_effect=OSError):
            self.assertEqual(idx.search("Exam"), first)

    def test_file_identity_and_expiry(self):
        user = {"Id": "test"}
        film = "tt1234567"
        source = "https://example.org/resolve/realdebrid/secret-value/file/1?private=yes"
        key = idx.identity(user, film, True, source)
        self.assertEqual(key, idx.identity(user, film, True, source.replace("secret-value", "updated")))
        idx.observe(key, "played", 7200, 2, 1080, "eng")
        self.assertEqual(idx.cached_probe(key), (7200, 2, 1080, "eng"))
        self.assertIsNone(idx.cached_probe(idx.identity(user, film, False, source)))
        self.assertIsNone(idx.cached_probe(idx.identity({"Id": "other"}, film, True, source)))
        idx.observe(key, "failed")
        self.assertIsNone(idx.cached_probe(key))
        with patch.object(idx, "fetch", side_effect=OSError):
            self.assertEqual(idx.details(user, film, True)["history"], {idx.digest("file/1"): "failed"})
            with patch.object(idx.time, "time", return_value=idx.time.time()+1801):
                self.assertEqual(idx.details(user, film, True)["history"], {})
        self.assertNotIn(b"secret-value", Path(idx.DB).read_bytes())

    def test_audio_selection(self):
        def track(i, title, channels=2, language="eng", **flags):
            return dict(index=i, codec_type="audio", channels=channels,
                        tags=dict(title=title, language=language), disposition=flags)
        stereo = track(1, "Stereo")
        surround = track(2, "English", 6)
        for alt in (track(3, "Audio Description", 6), track(4, "Director Commentary"),
                    track(5, "Stereo", visual_impaired=1), track(6, "AD", default=1)):
            self.assertEqual(idx.select_audio([alt, stereo], True), (1, "eng"))
            self.assertIsNone(idx.select_audio([alt], False))
        self.assertEqual(idx.select_audio([stereo, surround], True), (2, "eng"))
        foreign = track(7, "Surround", 6, "pol", default=1)
        self.assertIsNone(idx.select_audio([foreign, stereo], True))
        self.assertEqual(idx.select_audio([foreign, stereo], False), (1, "eng"))
        self.assertEqual(idx.select_audio([foreign, surround], True), (2, "eng"))

    def test_episode_cache_isolation(self):
        user = {"Id": "viewer"}
        source = "https://example.org/resolve/realdebrid/private/file/1"
        first = "tt0903747:1:1"
        self.assertEqual(idx.media_kind(first), "series")
        for bad in ("tt0903747:1", "tt0903747:1:0", first+"/extra"):
            self.assertIsNone(idx.media_kind(bad))
        idx.observe(idx.identity(user, first, True, source), "played", 3400, 1, 720, "eng")
        with patch.object(idx, "fetch") as remote:
            self.assertTrue(idx.details(user, first, True)["history"])
            self.assertFalse(idx.details(user, "tt0903747:1:2", True)["history"])
            remote.assert_not_called()
