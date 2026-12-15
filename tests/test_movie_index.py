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
