import json
import unittest
from unittest.mock import patch
from server import lyrics


class LyricsTest(unittest.TestCase):
    @patch.object(lyrics, 'read')
    def test_match(self, read):
        def song(name, artist='Example', url='https://genius.com/Example-test-lyrics'):
            return dict(type='song', result=dict(title=name, primary_artist=dict(name=artist), url=url))
        hits = [song('Test', 'Other'), song('Test (Remix)'), song('Test', url='https://example.com/'),
                song('Test (Alternate)')]
        search = json.dumps(dict(response=dict(sections=[dict(hits=hits)])))
        read.side_effect = [search, '<div>other</div><div data-lyrics-container="true">One<br><a>Two</a><br/>Three &amp; four</div>']
        self.assertEqual(lyrics.genius('test', 'example')['lines'], ['One', 'Two', 'Three & four'])
        self.assertEqual(read.call_args.args[0], hits[-1]['result']['url'])
        read.side_effect = [search]
        self.assertEqual(lyrics.genius('missing', 'Example'), {})
