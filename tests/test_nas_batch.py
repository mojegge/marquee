import unittest
from server import nas_batch as batch


def catalog(kind, ident):
    if ident == 'missing':
        raise ValueError()
    artist = kind == 'artist'
    return dict(albums=[{'id':'LP'}] if artist else [],
                singles=[{'id':'single'}, {'id':'missing'}] if artist else [],
                tracks=[dict(videoId=x*11, title=x) for x in
                        {'artist':'ad','LP':'ab','single':'c'}[ident]])


class Batch(unittest.TestCase):
    def test_complete_artist(self):
        state = dict(checked=0, saved=0, skipped=0, failed=0, processed=0, cancel=False)
        added = []
        def add(track):
            added.append(track['title'])
            return {'b':'skipped','c':'failed'}.get(track['title'], 'saved')
        batch.run(state, 'artist', 'artist', catalog, add, lambda: added.append('scan'))
        self.assertEqual(added, ['a','b','c','c','d','scan'])
        self.assertTrue(state['partial'])
        self.assertEqual((state['saved'],state['skipped'],state['failed']), (2,1,1))
        self.assertEqual(state['processed'], state['total'])

    def test_stop_album(self):
        state = dict(checked=0, saved=0, skipped=0, failed=0, processed=0, cancel=False)
        def add(track):
            state['cancel'] = True
            return 'saved'
        batch.run(state, 'album', 'LP', catalog, add, lambda: None)
        self.assertEqual(state['processed'], 1)
        self.assertEqual(state['phase'], 'stopped')

    def test_alternate(self):
        track=dict(title='Example', artists=['Singer'], duration=200, videoId='a'*11)
        other=dict(track, videoId='b'*11)
        self.assertIsNone(batch.alternate(track,[track,dict(other,duration=240),dict(other,artists=['Other'])]))
        self.assertEqual(batch.alternate(track,[other]),'b'*11)
