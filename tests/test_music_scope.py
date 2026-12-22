import json
import tempfile
import unittest
from pathlib import Path
from server.music_scope import destination, recent


class MusicScope(unittest.TestCase):
    def test_personal_destination(self):
        with tempfile.TemporaryDirectory() as tmp:
            uid = 'a' * 32
            config = Path(tmp) / 'config.json'
            config.write_text(json.dumps([uid]))
            self.assertEqual(destination(tmp, 'b' * 32, config), tmp)
            with self.assertRaises(RuntimeError):
                destination(tmp, uid, config)
            folder = Path(tmp) / '.marquee-users' / uid
            folder.mkdir(parents=True)
            with self.assertRaises(RuntimeError):
                destination(tmp, uid, config)
            (folder.parent / '.ignore').touch()
            self.assertEqual(destination(tmp, uid, config), str(folder))

    def test_same_video(self):
        jobs = {('a','video'):dict(at=1), ('b','video'):dict(at=2)}
        self.assertEqual(recent(jobs,'a'), [dict(at=1)])
        self.assertEqual(recent(jobs,'b'), [dict(at=2)])
