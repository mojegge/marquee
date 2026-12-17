"""Shared cache format for the desktop separator and the NAS renderer."""
import hashlib
import os
import struct
from pathlib import Path

SR = 44100
FRAMES = 30 * SR
HEADER = struct.Struct('<8sQ')
MAGIC = b'MQSTEM01'
CACHE = '.marquee-stems'


def location(root, relative):
    path = Path(root) / relative
    stat = path.stat()
    identity = f'{relative.as_posix().casefold()}:{stat.st_size}:{int(stat.st_mtime)}'
    name = hashlib.sha256(identity.encode()).hexdigest()
    return Path(root) / CACHE / (name + '.stem')


def load(path):
    import numpy as np
    if path.is_symlink() or path.stat().st_size != HEADER.size + FRAMES * 4:
        raise ValueError('bad stem size')
    with path.open('rb') as f:
        magic, start = HEADER.unpack(f.read(HEADER.size))
        if magic != MAGIC:
            raise ValueError('bad stem')
        samples = np.fromfile(f, dtype='<i2', count=FRAMES * 2).reshape(FRAMES, 2)
    return start / SR, samples.astype('float32') / 32768


def store(path, start, audio):
    import numpy as np
    if audio.shape != (FRAMES, 2) or not np.isfinite(audio).all() or np.max(abs(audio)) < .001:
        raise ValueError('invalid instrumental')
    temp = path.with_suffix(f'.{os.getpid()}.part')
    try:
        with temp.open('xb') as f:
            f.write(HEADER.pack(MAGIC, start))
            f.write(np.clip(audio * 32768, -32768, 32767).astype('<i2').tobytes())
        os.replace(temp, path)
    finally:
        temp.unlink(missing_ok=True)


def prepare(plan, analysis, path):
    """Build a render-only variant. Timer fallback always keeps the original plan."""
    if not plan.get('mix') or 'vocalsEndA' not in plan:
        return plan, None
    import numpy as np
    start, audio = load(path)
    bar = plan['barA']
    at = plan['aStart']
    # Extend: A keeps every word and its own beat until B lands (bassSwap); its vocals go only then,
    # so nothing is cut early and the handover is no longer than the plan's (owner: "rlly long").
    swap = plan.get('bassSwap', plan['vocalsEndA']) if plan.get('ext') else at + plan['mix']['swap']
    if abs(start + 30 - analysis['duration']) > .35 or not start <= swap < start + 30:
        return plan, None
    # Use a complete phrase before the outro, excluding silence and the last partial bar.
    width = 4 if bar <= 2.6 else 2
    length = width * bar
    end = min(start + 29.9, analysis['bars'][analysis['last']]['t'] + bar)
    choices = []
    for row in analysis['bars']:
        t = row['t']
        if t < start + .05 or t + length > end or t > swap:
            continue
        piece = audio[round((t-start)*SR):round((t-start+length)*SR)]
        energy = float(np.sqrt(np.mean(piece ** 2)))
        if energy > .01:
            choices.append((energy, t))
    if not choices:
        return plan, None
    phrase = max(choices)[1]
    p = dict(plan, mix=dict(plan['mix']), stem=True)
    if not plan.get('ext'):
        offset = swap - at
        p['mix']['fadeOutStart'] = max(p['mix']['fadeOutStart'], offset + bar)
        p['mix']['fadeOutEnd'] = max(p['mix']['fadeOutEnd'], offset + 4 * bar)
        p['aEnd'] = at + p['mix']['fadeOutEnd']
    # Play real instrumental bars as long as possible. Repeat only whole phrases.
    own = max(0, int((end - swap) / bar)) * bar
    p['loop'] = dict(at=swap - at + own, start=phrase, len=length, count=99)
    return p, (start, audio, swap)
