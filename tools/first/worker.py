"""Precompute one outgoing instrumental at a time. No Jellyfin credentials."""
from collections import deque
from concurrent.futures import ThreadPoolExecutor
import hashlib
import os
import subprocess
import sys
import time
import urllib.request
from pathlib import Path

import imageio_ffmpeg
import numpy as np
import onnxruntime as ort
import stems

MODEL = 'UVR-MDX-NET-Inst_HQ_3.onnx'
SHA = '317554b07fe1ea5279a77f2b1520a41ea4b93432560c4ffd08792c30fddf9adc'
N, H, T = 6144, 1024, 256
WINDOW = np.hanning(N + 1)[:-1].astype('float32')


def model():
    path = Path(MODEL)
    if not path.exists():
        tmp = path.with_suffix('.part')
        urllib.request.urlretrieve('https://github.com/TRvlvr/model_repo/releases/download/all_public_uvr_models/' + MODEL, tmp)
        if hashlib.sha256(tmp.read_bytes()).hexdigest() != SHA:
            raise ValueError('Model checksum mismatch')
        tmp.replace(path)
    if hashlib.sha256(path.read_bytes()).hexdigest() != SHA:
        raise ValueError('Model checksum mismatch')
    opts = ort.SessionOptions()
    opts.enable_mem_pattern = False
    opts.execution_mode = ort.ExecutionMode.ORT_SEQUENTIAL
    session = ort.InferenceSession(str(path), opts, providers=['DmlExecutionProvider'])
    if session.get_providers()[0] != 'DmlExecutionProvider':
        raise RuntimeError('DirectML GPU unavailable. Check the graphics driver.')
    return session


def separate(audio, session):
    # Centered STFT. Keep overlapping windows away from the model's edges.
    pad = N // 2
    X = np.pad(audio.T, ((0, 0), (pad, pad + H)), mode='reflect')
    frames = np.lib.stride_tricks.sliding_window_view(X, N, axis=1)[:, ::H]
    count = frames.shape[1]
    out = np.zeros_like(X)
    weight = np.zeros(X.shape[1], dtype=np.float32)
    for i in range(0, count, T - 32):
        block = frames[:, i:i + T]
        size = block.shape[1]
        spec = np.fft.rfft(block * WINDOW, axis=-1)[:, :, :-1].transpose(0, 2, 1)
        tensor = np.zeros((1, 4, N // 2, T), np.float32)
        tensor[0, ::2, :, :size] = spec.real
        tensor[0, 1::2, :, :size] = spec.imag
        tensor[:, :, :3] = 0
        y = session.run(None, {session.get_inputs()[0].name: tensor})[0][0]
        wave = np.fft.irfft((y[::2] + 1j*y[1::2]).transpose(0, 2, 1), n=N) * WINDOW
        for j in range(16 if i else 0, size if i + size == count else size - 16):
            k = (i + j) * H
            out[:, k:k+N] += wave[:, j]
            weight[k:k+N] += WINDOW**2
        if i + size == count:
            break
    return (out[:, pad:pad+len(audio)] * 1.022 / weight[pad:pad+len(audio)]).T


def tail(path):
    # Count decoded samples instead of trusting container duration or VBR seeking.
    cmd = [imageio_ffmpeg.get_ffmpeg_exe(), '-v', 'error', '-nostdin', '-i', str(path),
           '-map', '0:a:0', '-ac', '2', '-ar', '44100', '-f', 's16le', '-']
    blocks, total = deque(maxlen=7), 0
    with subprocess.Popen(cmd, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, creationflags=getattr(subprocess, 'CREATE_NO_WINDOW', 0)) as proc:
        for chunk in iter(lambda: proc.stdout.read(1048576), b''):
            total += len(chunk)
            blocks.append(chunk)
    if proc.returncode:
        raise RuntimeError('Audio decode failed')
    if total < stems.FRAMES * 4:
        return None
    pcm = np.frombuffer(b''.join(blocks)[-stems.FRAMES*4:], '<i2').reshape(-1, 2)
    return total // 4 - stems.FRAMES, pcm.astype('float32') / 32768


def pending(root):
    for folder, dirs, files in os.walk(root):
        dirs[:] = [d for d in dirs if not d.startswith('.')]
        for name in files:
            path = Path(folder) / name
            if path.suffix.lower() not in {'.flac','.mp3','.wav','.ogg','.aac','.opus','.m4a','.wma','.alac'}:
                continue
            try:
                dest = stems.location(root, path.relative_to(root))
                if dest.exists() and dest.stat().st_size == stems.HEADER.size + stems.FRAMES * 4:
                    continue
                if time.time() - path.stat().st_mtime < 90:
                    continue
                yield path, dest
            except OSError as exc:
                print('Retry later:', name, exc, flush=True)


def scan(root, session):
    cache = root / stems.CACHE
    cache.mkdir(exist_ok=True)
    (cache / '.ignore').touch()
    done = 0
    tracks = list(pending(root))
    total = len(tracks)
    started = time.monotonic()
    print('Parallel scan', root, flush=True)

    def confirm(job):
        nonlocal done
        path, future = job
        try:
            future.result()
            done += 1
            rate = 60 * done / max(.01, time.monotonic() - started)
            filled = int(20 * done / total)
            print('Saved', f'{done}/{total}', '[' + '#' * filled + '-' * (20-filled) + ']',
                  f'{rate:.1f} tracks/min, ~{(total-done)/rate:.1f} min left', path.name, flush=True)
        except Exception as exc:
            print('Write failed, retry later:', path.name, exc, flush=True)

    # DirectML requires serialized Run calls on a session. Overlap the two
    # network stages with inference and cap the number of resident tracks.
    with ThreadPoolExecutor(2) as readers, ThreadPoolExecutor(1) as writer:
        tracks = iter(tracks)
        queue = deque()
        saving = None
        while True:
            while len(queue) < 3:
                item = next(tracks, None)
                if item is None:
                    break
                path, dest = item
                queue.append((path, dest, readers.submit(tail, path)))
            if not queue:
                break
            path, dest, future = queue.popleft()
            try:
                result = future.result()
                if result is None:
                    continue
                start, audio = result
                instrumental = separate(audio, session)
                if stems.location(root, path.relative_to(root)) != dest:
                    continue
                if saving:
                    confirm(saving)
                saving = path, writer.submit(stems.store, dest, start, instrumental)
            except Exception as exc:
                print('Retry later:', path.name, exc, flush=True)
        if saving:
            confirm(saving)
    print('Scan finished. New stems:', done, flush=True)


if __name__ == '__main__':
    import msvcrt
    lock = open('worker.lock', 'a+b')
    try:
        msvcrt.locking(lock.fileno(), msvcrt.LK_NBLCK, 1)
    except OSError:
        sys.exit('A worker is already running.')
    root = Path(sys.argv[1])
    print('Preparing GPU. The first run downloads a 64 MB model.', flush=True)
    session = model()
    while True:
        try:
            scan(root, session)
        except OSError as exc:
            print('Waiting for NAS', exc, flush=True)
        time.sleep(900)
