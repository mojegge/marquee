import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

import numpy as np
from server import render, stems


class Stems(unittest.TestCase):
    def test_transition(self):
        with tempfile.TemporaryDirectory() as folder:
            path = Path(folder) / 'sample.stem'
            audio = np.full((stems.FRAMES, 2), .25, np.float32)
            stems.store(path, 70 * stems.SR, audio)
            plan = dict(aStart=92, vocalsEndA=96, barA=2, mix=dict(swap=4, fadeOutStart=4, fadeOutEnd=6))
            analysis = dict(duration=100, bars=[dict(t=t) for t in range(0, 100, 2)], last=49)
            variant, stem = stems.prepare(plan, analysis, path)
            self.assertNotIn('loop', plan)
            self.assertEqual(variant['aEnd'], 104)
            lp = variant['loop']
            with patch.object(render, 'segment', return_value=np.ones((5*stems.SR, 2), np.float32)):
                y = render.extend_with_loop('', 92, lp['at'], lp['start'], lp['len'], 15, stem=stem)
            self.assertTrue(np.all(y[:4*stems.SR] == 1))
            self.assertTrue(np.allclose(y[5*stems.SR:], .25))
            path.write_bytes(b'incomplete')
            with self.assertRaises(ValueError):
                stems.load(path)
