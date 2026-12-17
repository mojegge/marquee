"""DJ-style Auto Mix for Marquee: song analysis and transition planning.

analyze(src) reads a song once (tempo, beats, bars, phrases, energy, vocals, key)
and caches the result. plan(a, b) decides how song A should hand over to song B:
where A leaves, where B comes in, how tempos meet, and which technique sounds best:

  blend  beat-matched crossfade over a few bars with a bass swap
  loop   A's last bar(s) repeat (lyrics included) while B comes in on top
  echo   A echoes out on a downbeat, B drops on the next one (tempos too far apart)
  cut    clean switch on a downbeat (very different songs, or no clear beat)

All times are seconds in each song's own timeline at normal speed.
"""
import json, math, os, subprocess, threading, time

import numpy as np

SR = 22050
HOP = 512
CACHE_DIR = os.environ.get("ANALYSIS_DIR", "/app/data/analysis")
VERSION = 5
PLAN_VERSION = 13  # bump when plan() changes (keys the rendered previews)

_locks = {}
_locks_guard = threading.Lock()


def _lock_for(key):
    with _locks_guard:
        return _locks.setdefault(key, threading.Lock())


def decode(url, headers=None, limit_s=900):
    """Decode any audio URL/file to mono float32 at SR with ffmpeg."""
    cmd = ["ffmpeg", "-v", "error", "-nostdin"]
    if headers:
        cmd += ["-headers", "".join(f"{k}: {v}\r\n" for k, v in headers.items())]
    cmd += ["-i", url, "-t", str(limit_s), "-ac", "1", "-ar", str(SR), "-f", "f32le", "-"]
    out = subprocess.run(cmd, capture_output=True, timeout=180)
    if out.returncode != 0 or not out.stdout:
        raise RuntimeError("decode failed: " + out.stderr.decode(errors="ignore")[-300:])
    return np.frombuffer(out.stdout, dtype=np.float32).copy()


# ---------- analysis ----------
MAJOR = np.array([6.35, 2.23, 3.48, 2.33, 4.38, 4.09, 2.52, 5.19, 2.39, 3.66, 2.29, 2.88])
MINOR = np.array([6.33, 2.68, 3.52, 5.38, 2.60, 3.53, 2.54, 4.75, 3.98, 2.69, 3.34, 3.17])
NAMES = ["C", "C#", "D", "D#", "E", "F", "F#", "G", "G#", "A", "A#", "B"]
# Camelot wheel numbers for major / minor keys by pitch class
CAM_MAJ = [8, 3, 10, 5, 12, 7, 2, 9, 4, 11, 6, 1]
CAM_MIN = [5, 12, 7, 2, 9, 4, 11, 6, 1, 8, 3, 10]


def _key(chroma):
    c = chroma.mean(axis=1)
    if c.sum() <= 0:
        return None
    best = (-2, None)
    for i in range(12):
        for prof, mode in ((MAJOR, "maj"), (MINOR, "min")):
            r = np.corrcoef(c, np.roll(prof, i))[0, 1]
            if r > best[0]:
                best = (r, (i, mode))
    i, mode = best[1]
    cam = (CAM_MAJ[i], "B") if mode == "maj" else (CAM_MIN[i], "A")
    return {"name": NAMES[i] + ("" if mode == "maj" else "m"), "camelot": f"{cam[0]}{cam[1]}", "conf": round(float(best[0]), 2)}


def _norm(x):
    x = np.asarray(x, dtype=float)
    hi = np.percentile(x, 95) if len(x) else 1
    return np.clip(x / (hi or 1), 0, 1.5)


def _ac_at(ac, lag):
    """Peak autocorrelation within +-2 frames of a lag (in frames)."""
    i = int(round(lag))
    if i < 2 or i + 3 > len(ac):
        return 0.0
    return float(ac[i - 2:i + 3].max())


def pick_tempo(t0, envs):
    """Fix tracker tempo errors from busy hi-hats (trap triplet rolls give 4/3x or 2/3x the real tempo).

    Scores the tracker's tempo and its 3:4 / 2:3 relatives by how strongly the onsets repeat at
    1, 2 and 4 beats, summed over a kick/snare envelope (< 2.5 kHz) and a kick/808-only envelope
    (< 200 Hz). Hats are left out of both, so the real beat and bar stand out.
    Octave (half/double) is left to the tracker; the planner already allows half/double time.
    """
    import librosa

    fps = SR / HOP
    acs = []
    for env in envs:
        ac = librosa.autocorrelate(env - env.mean(), max_size=int(10 * SR / HOP))
        acs.append(ac / (ac[0] + 1e-9))

    def score(t):
        b = 60.0 / t * fps
        # the beat itself counts half: trap kicks are sparse, but 2-beat and bar repeats are strong
        return sum(0.5 * _ac_at(ac, b) + _ac_at(ac, 2 * b) + _ac_at(ac, 4 * b) for ac in acs)

    base = score(t0)
    best = (base, t0)
    cands = {round(t0, 1): round(base, 3)}
    for m in (0.75, 4 / 3, 2 / 3, 1.5):
        t = t0 * m
        if not 55 <= t <= 200:
            continue
        s = score(t)
        cands[round(t, 1)] = round(s, 3)
        if s > best[0] * 1.1 and s > base + 0.15:
            best = (s, t)
    return best[1], cands


def analyze_audio(y):
    import librosa

    dur = len(y) / SR
    S = np.abs(librosa.stft(y, n_fft=2048, hop_length=HOP)).astype(np.float32)
    freqs = librosa.fft_frequencies(sr=SR, n_fft=2048)
    oenv = librosa.onset.onset_strength(S=librosa.amplitude_to_db(S, ref=np.max), sr=SR, hop_length=HOP)
    # Kick/808/snare onsets only (below ~2.5 kHz): hi-hats don't fool the tempo check
    lm = freqs < 2500
    # linear magnitude, so loud kicks and snares outweigh quiet hats
    oenv_lm = librosa.onset.onset_strength(S=S[lm], sr=SR, hop_length=HOP)
    tempo0, _ = librosa.beat.beat_track(onset_envelope=oenv, sr=SR, hop_length=HOP, tightness=120, units="frames")
    tempo0 = float(np.atleast_1d(tempo0)[0])
    lo = freqs < 200
    oenv_lo = librosa.onset.onset_strength(S=S[lo], sr=SR, hop_length=HOP)
    tempo, cands = pick_tempo(tempo0, (oenv_lm, oenv_lo))
    # Track beats on the kick/snare envelope at the chosen tempo
    _, beats = librosa.beat.beat_track(onset_envelope=oenv_lm, sr=SR, hop_length=HOP, bpm=tempo, tightness=400, units="frames")
    bt = librosa.frames_to_time(beats, sr=SR, hop_length=HOP)
    if len(bt) > 16:
        # refine tempo from the tracked beats (a straight-line fit beats frame rounding)
        spb = float(np.polyfit(np.arange(len(bt)), bt, 1)[0])
        if spb > 0 and abs(60 / spb / tempo - 1) < 0.04:
            tempo = 60 / spb
    nfr = S.shape[1]

    # Beat strength from the low end (kick/808) and from everything
    low = S[freqs < 150].sum(axis=0)
    low_on = np.maximum(0, np.diff(low, prepend=low[:1]))
    rms = librosa.feature.rms(S=S, frame_length=2048)[0]
    total = S.sum(axis=0) + 1e-9

    chroma = librosa.feature.chroma_stft(S=S ** 2, sr=SR, hop_length=HOP)
    key = _key(chroma)
    del chroma

    # Rough vocal presence: harmonic energy in the voice band, relative to the rest.
    # HPSS only on the 200 Hz - 4 kHz rows to keep memory low.
    vb = (freqs > 200) & (freqs < 4000)
    Sv = S[vb]
    del S
    H, _P = librosa.decompose.hpss(Sv, margin=2.0)
    del _P, Sv
    inner = (freqs[vb] > 250) & (freqs[vb] < 3500)
    voc = H[inner].sum(axis=0) / total
    flat = librosa.feature.spectral_flatness(S=H)[0]
    del H
    voc = voc * (1 - np.clip(flat * 4, 0, 1))

    if len(bt) < 16:
        return {"v": VERSION, "duration": dur, "bpm": tempo, "beats": [], "downbeats": [], "bars": [], "key": key,
                "start": 0.0, "end": dur, "beat": False}

    # Downbeat phase: the beat position (of 4) with the strongest low-end hits
    def at(arr, i):
        f = beats[i]
        return float(arr[max(0, f - 2):min(nfr, f + 3)].max())
    lo = np.array([at(low_on, i) for i in range(len(beats))])
    al = np.array([at(oenv, i) for i in range(len(beats))])
    score = [lo[k::4].mean() * 2 + al[k::4].mean() for k in range(4)]
    phase = int(np.argmax(score))
    downs = bt[phase::4]

    # Per-bar features
    bars = []
    for j in range(len(downs)):
        t0 = downs[j]
        t1 = downs[j + 1] if j + 1 < len(downs) else min(dur, t0 + 4 * 60 / tempo)
        f0, f1 = int(t0 * SR / HOP), max(int(t0 * SR / HOP) + 1, int(t1 * SR / HOP))
        bars.append([float(t0), float(rms[f0:f1].mean()), float(voc[f0:f1].mean()), float(low[f0:f1].mean())])
    e = _norm([b[1] for b in bars])
    v = np.array([b[2] for b in bars])
    vthr = max(np.percentile(v, 35), 1e-6)
    vn = np.clip((v - vthr * 0.8) / (np.percentile(v, 90) - vthr * 0.8 + 1e-9), 0, 1)
    bass = _norm([b[3] for b in bars])

    # Song body: first and last bars with real energy (skips silence / long fades)
    med = float(np.median(e))
    loud = [i for i, x in enumerate(e) if x > 0.45 * med]
    first = loud[0] if loud else 0
    last = loud[-1] if loud else len(bars) - 1

    # Phrases: every 8 bars counted from the first full-energy bar, nudged to big energy changes
    phrases = []
    ref = first
    for i in range(len(bars)):
        if (i - ref) % 8 == 0 and i >= ref:
            phrases.append(i)
    # Section changes (energy jumps) restart the phrase grid
    jumps = [i for i in range(2, len(bars) - 1) if abs(e[i] - e[i - 1]) > 0.35]

    out_bars = [{"t": round(b[0], 3), "e": round(float(e[i]), 3), "v": round(float(vn[i]), 3), "b": round(float(bass[i]), 3)}
                for i, b in enumerate(bars)]
    return {
        "v": VERSION, "duration": round(dur, 3), "bpm": round(tempo, 2), "bpmRaw": round(tempo0, 2),
        "tempoCands": cands, "beat": True,
        "beats": [round(float(x), 3) for x in bt], "phase": phase,
        "bars": out_bars, "phrases": phrases, "jumps": jumps,
        "first": first, "last": last, "key": key,
    }


def analyze(src, url_fn, headers=None):
    """src: stable id for caching. url_fn: callable returning a decodable URL."""
    os.makedirs(CACHE_DIR, exist_ok=True)
    path = os.path.join(CACHE_DIR, "".join(c for c in src if c.isalnum() or c in "-_:") .replace(":", "_") + ".json")
    if os.path.exists(path):
        with open(path) as f:
            d = json.load(f)
        if d.get("v") == VERSION:
            return d
    with _lock_for(src):
        if os.path.exists(path):
            with open(path) as f:
                d = json.load(f)
            if d.get("v") == VERSION:
                return d
        t = time.time()
        y = decode(url_fn(), headers)
        d = analyze_audio(y)
        d["src"] = src
        d["took"] = round(time.time() - t, 2)
        with open(path + ".tmp", "w") as f:
            json.dump(d, f)
        os.replace(path + ".tmp", path)
        return d


# ---------- planning ----------
def _camelot_ok(a, b):
    try:
        na, la = int(a[:-1]), a[-1]
        nb, lb = int(b[:-1]), b[-1]
    except Exception:
        return False
    if a == b:
        return True
    if la == lb and (abs(na - nb) in (1, 11)):
        return True
    return na == nb  # relative major/minor


def _tempo_ratio(a, b):
    """Rate to play B at so its beat matches A (allowing half/double time)."""
    best = None
    for m in (0.5, 1, 2):
        r = a / (b * m)
        if best is None or abs(r - 1) < abs(best[0] - 1):
            best = (r, m)
    return best


def _vox(bar):
    return bar.get("v", 0) > 0.45


def _pick_loop(A, after, lo=None):
    """The best piece of A to repeat when it needs stretching: whole bars cut on A's real bar times
    (not an average tempo, which drifts off the beat), no singing, a full steady beat, ideally a whole
    4-bar phrase starting on a phrase line, right after the lyrics end. None if nothing clean exists."""
    bars, first, lastA = A["bars"], A["first"], A["last"]
    barA = 4 * 60 / A["bpm"]
    lo = max(first, lastA - 15 if lo is None else lo)
    e_ref = sorted(b["e"] for b in bars[first:lastA + 1])[len(bars[first:lastA + 1]) // 2] if lastA > first else 0.5
    best = None
    for L in ((4, 2) if barA < 2.4 else (2,)):  # never a single bar: that stutters
        for j in range(lo, lastA + 2 - L):
            seg = bars[j:j + L]
            if len(seg) < L:
                continue
            v = max(b["v"] for b in seg)
            if v > 0.45:
                continue  # never repeat a sung line
            e = min(b["e"] for b in seg)
            s = (e / max(e_ref, 1e-3)) - v * 2 + L * 0.35 + (0.6 if (j - first) % 4 == 0 else 0) \
                + (0.5 if j >= after else 0) - abs(j - after) * 0.02
            if e < 0.35 * e_ref:
                s -= 2  # a near-empty bar sounds like a break
            if best is None or s > best[0]:
                best = (s, j, L)
    if not best:
        return None
    _, j, L = best
    end = bars[j + L]["t"] if j + L < len(bars) else bars[j]["t"] + L * barA
    return {"start": round(bars[j]["t"], 3), "len": round(end - bars[j]["t"], 4), "bars": L}


def _long_blend(A, B, ratio, dev, key_ok, hints=None):
    """DJ-style long blend, the way Apple Music does it.

    B's intro beat comes in early (beat-matched, bass cut) under A's last lines, B's lyrics start
    on the bar where A's lyrics finish, the two beats ride together for a couple of bars, then
    A fades out. If A's outro is too short for that, A's last instrumental bar loops to stretch it.
    Returns None when the songs don't have a clear vocal start/end to line up.
    """
    barsA, barsB = A["bars"], B["bars"]
    barA = 4 * 60 / A["bpm"]
    first, lastA = A["first"], A["last"]
    hints = hints or {}
    barOf = lambda bars, t: max(0, max((i for i, b in enumerate(bars) if b["t"] <= t + 0.2), default=0))
    # where A's lyrics end: synced lyrics when the app has them, else the audio's vocal estimate
    if hints.get("aVoxEnd"):
        # the bar the last word falls in (a quarter bar of slack for a held last word)
        vA = min(len(barsA) - 1, barOf(barsA, hints["aVoxEnd"] + 0.25 * barA))
        exact_a = True
    else:
        vA = max((i for i in range(first, lastA + 1) if _vox(barsA[i])), default=None)
        exact_a = False
    if vA is None or vA < first + 12:
        return None
    e = vA + 1
    if not exact_a:
        e = min(lastA + 1, first + -(-(e - first) // 4) * 4)  # guesses snap to the next 4-bar line
    # where B's lyrics start, and how much intro beat B has before them
    b0 = next((i for i, b in enumerate(barsB) if b["e"] > 0.1), 0)
    if hints.get("bVoxStart") is not None:
        iB = max(b0, barOf(barsB, hints["bVoxStart"]))
    else:
        iB = next((i for i in range(b0, len(barsB)) if _vox(barsB[i])), None)
    if iB is None or iB > b0 + 40:
        return None
    intro = iB - b0
    short = intro < 4
    if short or dev > 0.08:
        # B raps straight away, or the tempos are too far apart to run both beats for long:
        # A finishes its lines, its beat carries on while easing to B's tempo, then B drops in
        return _extend(A, B, ratio, vA + 1, b0, hints, key_ok)
    if short:
        # B's lyrics start almost straight away (e.g. "Challenger"): let A finish its lines, then B
        # comes in from its very first beat so its lyrics land right after A's, with a quicker handover
        N = intro
    else:
        # B has a real intro (e.g. "10 Feet"): bring it in early under A's last lines, whole 4-bar lines
        N = min(16 if key_ok else 8, (intro // 4) * 4)
    N = max(0, min(N, e - first - 8))
    aStartBar = min(e - N, lastA - 1)            # the mix must start while A is still playing
    bEntry = max(0, iB - (e - aStartBar))
    swapBar = aStartBar + (iB - bEntry)           # A bar where B's lyrics come in
    # bars after B's lyrics start: both beats together, then A fades out
    ride, fade_bars = (1, 3) if short else (2, 4)
    tail_need = ride + fade_bars
    avail = lastA + 1 - swapBar
    t0 = barsA[aStartBar]["t"]
    off = lambda k: round((k - aStartBar) * barA, 3)  # A-time offset of A bar k from the mix start
    loop = None
    if avail < tail_need:
        # stretch A: loop its least vocal bar near the end once its own beat runs out
        pick = _pick_loop(A, e)
        if pick and tail_need - avail <= pick["bars"] * 1.5:
            loop = {"at": off(lastA + 1), "start": pick["start"], "len": pick["len"], "count": 99}
    mix = {"fadeIn": round(max((swapBar - aStartBar) * 0.75, 0.5) * barA, 3), "swap": off(swapBar),
           "fadeOutStart": off(swapBar + ride), "fadeOutEnd": off(swapBar + tail_need),
           "style": "quick" if short else "long", "lyrics": bool(hints)}
    if avail < tail_need and not loop:
        # nothing clean to repeat: don't loop lyrics over B's, bow out quickly instead
        mix["fadeOutStart"], mix["fadeOutEnd"] = off(swapBar), off(swapBar + 2)
    rateB, slowA = ratio, None
    if dev > 0.005:  # rule: B plays at its normal speed from the moment it comes in; A does all the easing
        # B is slower: ease A down to B's tempo over ~6 s before the mix, B plays at its own speed
        g = max(4, round(24.0 / barA))  # start early and change slowly, so nobody notices
        slowA = {"from": round(max(0, t0 - g * barA), 3), "to": round(t0, 3), "rate": round(1 / ratio, 4)}
        rateB = 1.0
    return {"type": "blend", "bpmA": A["bpm"], "bpmB": B["bpm"], "keyA": A.get("key"), "keyB": B.get("key"),
            "keyOk": key_ok, "barA": round(barA, 4), "bars": swapBar - aStartBar + tail_need, "exitBar": aStartBar, "entryBar": bEntry,
            "aStart": round(t0, 3), "aEnd": round(t0 + mix["fadeOutEnd"], 3), "bStart": round(barsB[bEntry]["t"], 3),
            "rateB": round(rateB, 4), "glideBars": 4, "slowA": slowA, "loop": loop, "mix": mix,
            "vocalsEndA": round(barsA[min(vA + 1, len(barsA) - 1)]["t"], 3), "vocalsStartB": round(barsB[iB]["t"], 3),
            "bassSwap": round(t0 + mix["swap"], 3)}


def _extend(A, B, ratio, e, b0, hints, key_ok):
    """A finishes every word, its beat carries on for a few bars while its tempo glides to B's,
    then B drops in from its first beat on A's downbeat (bass swap there) and A fades over 2 bars.
    Used when B starts rapping straight away. A's last instrumental bar loops if A runs out."""
    barsA, barsB = A["bars"], B["bars"]
    barA = 4 * 60 / A["bpm"]
    first, lastA = A["first"], A["last"]
    e = max(first + 8, min(e, len(barsA)))
    X = 2 if barA >= 2.6 else 4                       # extension bars (~5-6 s)
    # Meet in the middle: A eases halfway to B's tempo, B starts there and eases back to its own speed.
    # Each side changes by at most ~15%, slowly (the glide starts ~25 s early), so it isn't noticeable.
    # Rule: B plays at its normal speed from the moment it comes in (its drop is never stretched),
    # so A does all the easing to B's tempo, slowly, over the ~25 s before. At most ~15%.
    rate = max(0.85, min(1.15, 1 / ratio))             # A's speed by the time B comes in
    rateB = 1.0
    fade_bars = 2
    if abs(1 / ratio - rate) > 0.005:
        # Too far apart to match without an obvious speed change (e.g. 114 vs 86/171 bpm): running both
        # beats together would clash. No speed change: A's beat finishes its bar and gets out of the way
        # in a quarter bar as B lands on the downbeat, so it stays continuous without two beats fighting.
        rate, rateB, fade_bars = 1.0, 1.0, 0.25
    # The synced lyrics can run past the analysed body (an outro that still has words, e.g. K Like A
    # Russian): then B comes in on the downbeat right after the last word instead of the mix starting
    # at the end of the body, which cut A's words off and left an odd stretch of beat.
    over = e > lastA + 1
    aStartBar = min(e - 1, len(barsA) - 1) if over else min(e, lastA)   # the mix starts as A's lyrics finish
    if over:
        X = 1
    t0 = barsA[aStartBar]["t"] if aStartBar < len(barsA) else barsA[-1]["t"] + barA
    off = lambda k: round((k - aStartBar) * barA, 3)
    need = X + 2                                       # extension + A's fade under B
    loop = None
    short_by = 0 if over else aStartBar + need - (lastA + 1)   # bars A would have to be stretched by
    if short_by > 0:
        pick = _pick_loop(A, e, lo=max(first, e - 12))
        if pick and short_by <= pick["bars"] * 1.5:
            # a clean phrase plays at most ~once more, so it sounds like the song, not a stuck record
            loop = {"at": off(lastA + 1), "start": pick["start"], "len": pick["len"], "count": 99}
        else:  # nothing clean enough to repeat: no repeats, B lands as A's own beat ends
            X = max(1, lastA + 1 - aStartBar)
    return {"type": "blend", "bpmA": A["bpm"], "bpmB": B["bpm"], "keyA": A.get("key"), "keyB": B.get("key"),
            "keyOk": key_ok, "barA": round(barA, 4), "bars": need, "exitBar": aStartBar, "entryBar": b0,
            "aStart": round(t0, 3), "aEnd": round(t0 + need * barA, 3), "bStart": round(barsB[b0]["t"], 3),
            "rateB": rateB, "glideBars": max(8, round(24.0 / barA)), "slowA": None, "loop": loop,
            "ext": {"bars": X, "rate": round(rate, 4), "bIn": off(aStartBar + X), "fadeBars": fade_bars,
                    "gFrom": round(max(barsA[first]["t"], t0 - max(8, round(20.0 / barA)) * barA), 3)},
            "mix": {"style": "extend", "lyrics": bool(hints)},
            "vocalsEndA": round(t0, 3), "bassSwap": round(t0 + off(aStartBar + X), 3)}


CLEAN_DEV = 0.06   # beyond ~6% the tempo change or the beat clash is audible: use _clean_fade


def _clean_fade(A, B, hints, barA, key_ok):
    """Tempos too far apart to beat-match without an audible speed change. No stretching or loops:
    B's intro (its beat, before its vocals) creeps in quietly under A's last line, so B's first word
    lands just after A's last word; A then fades out over 2+ bars. Every gain change is a smooth curve."""
    barsA, barsB = A["bars"], B["bars"]
    dur = A["duration"]
    vox = hints.get("aVoxEnd")
    if vox is None:
        vb = [i for i, b in enumerate(barsA) if b["v"] > 0.45]
        vox = barsA[vb[-1]]["t"] + barA if vb else barsA[A["last"]]["t"] + barA
    vox = min(float(vox), dur - 0.3)
    b0 = B["first"]
    bStart0 = barsB[b0]["t"]
    vB = hints.get("bVoxStart")
    if vB is None:
        vB = next((barsB[i]["t"] for i in range(b0, len(barsB) - 1)
                   if barsB[i]["v"] > 0.45 and barsB[i + 1]["v"] > 0.25), bStart0)
    vB = max(bStart0, float(vB))
    lead = min(8.0, vB - bStart0)                       # seconds of B's intro that play before its vocals
    lead = max(lead, 0.0)
    bIn = vox + 0.25 - lead                             # A-time where B starts (quietly)
    bUp = max(2.0, lead)                                # B's rise (equal power)
    aFade = min(max(2 * barA, 3.0), 6.0)                # A's fade after its last word
    return {"type": "fade", "bpmA": A["bpm"], "bpmB": B["bpm"], "keyA": A.get("key"), "keyB": B.get("key"),
            "keyOk": key_ok, "barA": round(barA, 4), "aStart": round(bIn, 3), "aEnd": round(vox + 0.1 + aFade, 3),
            "bStart": round(vB - lead, 3), "rateB": 1, "glide": 0, "glideBars": 4, "slowA": None, "loop": None,
            "fade": {"bUp": round(bUp, 3), "aFrom": round(vox + 0.1 - bIn, 3), "aLen": round(aFade, 3),
                     "swap": round(vox + 0.1 - bIn, 3)},
            "vocalsEndA": round(vox, 3), "mix": None}


def plan(A, B, hints=None):
    """Return a transition plan from analysed song A to analysed song B."""
    durA, durB = A["duration"], B["duration"]
    if not A.get("beat") or not B.get("beat") or len(A["bars"]) < 24 or len(B["bars"]) < 16:
        # No usable beat grid: short smooth fade near the end
        endA = durA - 0.5
        return {"type": "fade", "aStart": max(0, endA - 4), "aEnd": endA, "bStart": 0.0, "rateB": 1, "glide": 0}

    barsA, barsB = A["bars"], B["bars"]
    spbA = 60 / A["bpm"]
    barA = 4 * spbA
    ratio, mult = _tempo_ratio(A["bpm"], B["bpm"])
    dev = abs(ratio - 1)
    key_ok = bool(A.get("key") and B.get("key") and _camelot_ok(A["key"]["camelot"], B["key"]["camelot"]))

    # ---- where B comes in: first downbeat with real energy, at a phrase start if close
    bi = B["first"]
    # if B has a long quiet intro, skip into it so B's energy arrives as A leaves
    bStartBar = bi
    # ---- where A leaves: a phrase boundary late in the song, preferring low vocals after it
    lastA = A["last"]
    endBody = barsA[lastA]["t"] + barA
    # Only consider leaving in the last ~45 s of the song's body, at phrase starts or section changes
    near = lambda i: endBody - barsA[i]["t"] <= 45 and i <= lastA - 1
    cand = [p for p in A["phrases"] if near(p)] + [j for j in A.get("jumps", []) if near(j)]
    # every 4 bars as a fallback grid
    cand += [i for i in range(A["first"], lastA) if (i - A["first"]) % 4 == 0 and near(i)]
    cand = sorted(set(cand)) or [max(0, lastA - 4)]

    def vocals(i, n):
        seg = barsA[i:i + n]
        return sum(b["v"] for b in seg) / max(1, len(seg))

    def energy(bars, i, n):
        seg = bars[i:i + n]
        return sum(b["e"] for b in seg) / max(1, len(seg))

    beatmatch = dev <= 0.08
    if dev > CLEAN_DEV:
        # Owner (17 Dec): "if something can't be done cleanly just don't do it ... make it sound good".
        # Tempos this far apart can't be matched without an obvious speed change or clashing beats, so
        # no stretching, loops or vocal removal: A finishes its last word, then a short smooth crossfade.
        return _clean_fade(A, B, hints or {}, barA, key_ok)
    if dev <= 0.35:
        long = _long_blend(A, B, ratio, dev, key_ok, hints)
        if long:
            return long
    # How many bars to overlap
    # Overlap length in bars, aiming for ~8-16 s like a DJ blend (longer when keys and tempos agree)
    target = 16.0 if (beatmatch and key_ok and dev <= 0.03) else 11.0
    nbars = max(2, min(16, 2 ** round(math.log2(max(1, target / barA)))))
    if not beatmatch:
        nbars = 1
    # Score exit candidates: late is good, vocals over the overlap are bad, an energy dip (outro) is good
    best = None
    for i in cand:
        n = min(nbars, lastA + 1 - i)
        if n < (2 if beatmatch else 1):
            continue
        left = endBody - barsA[i]["t"]
        s = -left / 30.0 - vocals(i, n) * 0.8 + (1 - energy(barsA, i, n)) * 0.5
        if i in A["phrases"]:
            s += 0.25
        if i + n > lastA - 1:
            s += 0.3  # uses the natural ending
        if best is None or s > best[0]:
            best = (s, i, n)
    if best is None:
        # nothing fits: leave on the last full bar
        best = (0, max(A["first"], lastA - max(1, nbars)), max(1, min(nbars, lastA)))
    _, exitBar, n = best
    nbars = n
    voxOut = vocals(exitBar, nbars)

    aStart = barsA[exitBar]["t"]
    bStart = barsB[bStartBar]["t"]
    out = {"bpmA": A["bpm"], "bpmB": B["bpm"], "keyA": A.get("key"), "keyB": B.get("key"), "keyOk": key_ok,
           "barA": round(barA, 4), "bars": nbars, "exitBar": exitBar, "entryBar": bStartBar}

    if not beatmatch:
        # Echo out A on a downbeat, B drops on the next downbeat at its own tempo
        out.update(type="echo", aStart=aStart, aEnd=aStart + barA, bStart=bStart, bAt=aStart + barA, rateB=1, glide=0)
        return out

    rateB = ratio  # B plays at A's tempo during the overlap
    # "Beat slows": if B is a bit slower, ease A down to B's tempo before the mix instead
    slowA = None
    if 0.03 < (1 - 1 / ratio) <= 0.12 and ratio > 1:
        pass
    if ratio < 1 and dev > 0.02:
        # B is faster than A: play B slowed to A's tempo, then glide B back up after the mix
        pass
    if dev > 0.005:  # rule: B plays at its normal speed from the moment it comes in; A does all the easing
        # B is slower than A: ease A down to B's tempo over 4 bars before the overlap
        g = max(4, round(24.0 / barA))
        slowA = {"from": round(max(0, aStart - g * barA), 3), "to": aStart, "rate": round(1 / ratio, 4)}
        rateB = 1.0
    aEnd = aStart + nbars * barA * (1 if not slowA else ratio)
    kind = "blend"
    loop = None
    if voxOut > 0.45:
        # A still has vocals over the overlap: loop A's bar at the exit (1 bar, or 2 for slow songs)
        # (loop its least vocal bar nearby, so two vocals never sit on top of each other)
        lb = 2 if spbA > 0.55 else 1
        j = min(range(max(0, exitBar - 6), max(1, exitBar - lb + 1)), key=lambda k: vocals(k, lb))
        loopStart = barsA[j]["t"]
        loop = {"start": loopStart, "len": round(lb * barA, 4), "count": max(2, nbars // lb)}
        kind = "loop"
    if A["bars"][exitBar]["e"] < 0.25 and not loop:
        nbars = min(nbars, 4)
    out.update(type=kind, aStart=round(aStart, 3), aEnd=round(aEnd, 3), bStart=round(bStart, 3),
               rateB=round(rateB, 4), glideBars=4, slowA=slowA, loop=loop,
               bassSwap=round(aStart + (nbars / 2) * barA * (1 if not slowA else ratio), 3))
    return out
