"""Render an Auto Mix transition to an audio file, the way the app plays it.

Used for /api/mixdemo: you can hear (and keep) what a planned transition sounds like
without waiting for the song to end. Mirrors djStart() in index.html: the "beat slows"
ease, the bar loop, equal-power fades, the bass swap, the high-pass sweep and the echo out.
"""
import subprocess

import numpy as np

SR = 44100
PRE = 16.0    # seconds of song A before the transition
POST = 16.0   # seconds of song B after it


def segment(url, start, dur, headers=None):
    cmd = ["ffmpeg", "-v", "error", "-nostdin"]
    if headers:
        cmd += ["-headers", "".join(f"{k}: {v}\r\n" for k, v in headers.items())]
    cmd += ["-ss", f"{max(0.0, start):.3f}", "-i", url, "-t", f"{max(0.1, dur):.3f}",
            "-ac", "2", "-ar", str(SR), "-f", "f32le", "-"]
    out = subprocess.run(cmd, capture_output=True, timeout=120)
    if out.returncode != 0 or not out.stdout:
        raise RuntimeError("decode failed: " + out.stderr.decode(errors="ignore")[-200:])
    x = np.frombuffer(out.stdout, dtype=np.float32).reshape(-1, 2).copy()
    if start < 0:  # pad silence before the song starts
        x = np.vstack([np.zeros((int(-start * SR), 2), np.float32), x])
    return x


def stretch(x, rate):
    """Change speed without changing pitch (like the browser's preservesPitch)."""
    if abs(rate - 1) < 1e-3 or len(x) == 0:
        return x
    out = subprocess.run(["ffmpeg", "-v", "error", "-nostdin", "-f", "f32le", "-ar", str(SR), "-ac", "2", "-i", "-",
                          "-af", f"atempo={rate:.5f}", "-f", "f32le", "-"],
                         input=x.astype(np.float32).tobytes(), capture_output=True, timeout=120)
    if out.returncode != 0:
        return x
    return np.frombuffer(out.stdout, dtype=np.float32).reshape(-1, 2).copy()


def ramp_chunks(x, r0, r1, steps=None):
    """Speed glide from r0 to r1 across x, in small constant-speed steps (about one every 1.5 s)."""
    if abs(r0 - 1) < 1e-3 and abs(r1 - 1) < 1e-3:
        return x
    if steps is None:
        steps = max(6, min(40, round(len(x) / SR / 1.5)))
    parts = np.array_split(x, steps)
    return np.vstack([stretch(p, r0 + (r1 - r0) * (k + 0.5) / steps) for k, p in enumerate(parts) if len(p)])


def _sos(kind, hz):
    from scipy.signal import butter
    return butter(2, hz, btype=kind, fs=SR, output="sos")


def _filt(kind, hz, x):
    from scipy.signal import sosfilt
    return sosfilt(_sos(kind, hz), x, axis=0).astype(np.float32)


def env(n, points):
    """Piecewise-linear envelope over n samples from [(seconds, value), ...]."""
    t = np.arange(n) / SR
    xs = [p[0] for p in points]
    ys = [p[1] for p in points]
    return np.interp(t, xs, ys).astype(np.float32)[:, None]


def place(out, x, at):
    i = int(at * SR)
    if i >= len(out):
        return
    m = min(len(x), len(out) - i)
    out[i:i + m] += x[:m]


def render_extend(plan, a_url, b_url, a_headers=None, b_headers=None, pre=PRE, post=POST, edges=True):
    """A finishes, its beat carries on (looping if needed) while gliding to B's tempo, B drops in."""
    ex, barA = plan["ext"], plan.get("barA", 2.0)
    r = ex.get("rate", 1.0)
    at = plan["aStart"]
    g_from = min(at, ex.get("gFrom", at))                # A's tempo glide starts here, well before the end
    pre = max(pre, at - g_from + 1.0)
    preA = segment(a_url, at - pre, g_from - (at - pre), a_headers)
    lead = segment(a_url, g_from, at - g_from, a_headers)[:int(round((at - g_from) * SR))] if at > g_from else np.zeros((0, 2), np.float32)
    T0 = len(preA) / SR
    fadeA = (ex.get("fadeBars") or 2) * barA            # A-time of A's fade under B
    need = ex["bIn"] + fadeA + barA                       # A-time needed after the mix starts
    lp = plan.get("loop")
    if lp:
        own = segment(a_url, at, lp["at"], a_headers)[:int(lp["at"] * SR)]
        clip = segment(a_url, lp["start"], lp["len"], a_headers)
        rest = max(0, int((need - len(own) / SR) * SR))
        src = np.vstack([own, np.tile(clip, (rest // max(1, len(clip)) + 2, 1))[:rest]])
    else:
        src = segment(a_url, at, need, a_headers)
    cut_i = int(ex["bIn"] * SR)
    A1 = ramp_chunks(np.vstack([lead, src[:cut_i]]), 1.0, r)  # the slow tempo glide
    A2 = stretch(src[cut_i:], r)                           # at B's tempo while B comes in
    T = len(A1) / SR
    fl = fadeA / r
    n2 = len(A2)
    gA = env(n2, [(fl * j / 12, float(np.cos(j / 12 * np.pi / 2))) for j in range(13)] + [(max(n2 / SR, fl + 0.01), 0)])
    cut = 10 ** (-30 / 20)
    A2 = A2 - _filt("low", 220, A2) * (1 - env(n2, [(0, 1), (0.2, cut), (max(n2 / SR, 0.21), cut)]))
    hpw = env(n2, [(0, 0), (fl, 1), (max(n2 / SR, fl + 0.01), 1)])
    A2 = (A2 * (1 - hpw) + _filt("high", 700, A2) * hpw) * gA
    rateB = float(plan.get("rateB") or 1)
    glide = (plan.get("glideBars") or 8) * barA / r
    b1 = segment(b_url, plan["bStart"], (fl) * rateB, b_headers)
    b2 = segment(b_url, plan["bStart"] + fl * rateB, glide * (rateB + 1) / 2, b_headers)
    b3_at = plan["bStart"] + fl * rateB + glide * (rateB + 1) / 2
    b3 = segment(b_url, b3_at, post, b_headers)
    B = np.vstack([stretch(b1, rateB), ramp_chunks(b2, rateB, 1.0), b3])
    total = T0 + T + len(B) / SR
    meta = {"aFrom": at - pre, "bAt": T0 + T, "bEnd": b3_at + len(b3) / SR}
    out = np.zeros((int(total * SR) + SR, 2), np.float32)
    place(out, preA, 0)
    place(out, A1, T0)
    place(out, A2, T0 + T)
    nb = len(B)
    place(out, B * env(nb, [(0, 0), (0.08, 1), (max(nb / SR, 0.09), 1)]), T0 + T)
    out = out[:int(total * SR)]
    return _finish(out, edges), T0, meta


def _finish(out, edges):
    if edges:  # gentle fade in/out at the edges of a preview
        out *= env(len(out), [(0, 0), (0.4, 1), (len(out) / SR - 1.0, 1), (len(out) / SR, 0)])
    peak = float(np.abs(out).max() or 1)
    if peak > 0.98:
        if edges:
            out *= 0.98 / peak
        else:  # live clip: it joins the real songs at both ends, so only tame the peaks
            np.clip(out, -0.98, 0.98, out=out)
    return out


def render(plan, a_url, b_url, a_headers=None, b_headers=None, pre=PRE, post=POST, edges=True):
    """Returns (audio, T0, meta). meta: aFrom = song A position where the audio starts (unchanged A),
    bAt = seconds into the audio where B comes in, bEnd = song B position where the audio ends (unchanged B)."""
    if plan.get("ext"):
        return render_extend(plan, a_url, b_url, a_headers, b_headers, pre, post, edges)
    typ = plan["type"]
    at = plan["bAt"] if typ == "echo" else plan["aStart"]  # A's position when the transition starts

    # ---- song A up to the transition (with the "beat slows" ease)
    slow = plan.get("slowA") if typ != "echo" else None
    if slow and slow["to"] > slow["from"]:
        pre = max(pre, at - slow["from"] + 1.0)  # start before the ease, at normal speed
    rateA = 1.0
    if slow and slow["to"] > slow["from"]:
        f = max(at - pre, slow["from"])
        head = segment(a_url, at - pre, f - (at - pre), a_headers) if f > at - pre else np.zeros((0, 2), np.float32)
        ease = segment(a_url, f, at - f, a_headers)
        frac0 = (f - slow["from"]) / (slow["to"] - slow["from"])
        r0 = 1 + (slow["rate"] - 1) * frac0
        preA = np.vstack([head, ramp_chunks(ease, r0, slow["rate"])])
        rateA = slow["rate"]
    else:
        preA = segment(a_url, at - pre, pre, a_headers)
    T0 = len(preA) / SR

    bar = plan.get("barA", 2.0) / rateA
    if typ == "echo":
        overlap = bar
    elif typ == "fade":
        overlap = max(2.0, (plan["aEnd"] - plan["aStart"]) / rateA)
    else:
        overlap = max(bar * 2, (plan["aEnd"] - plan["aStart"]) / rateA)

    # ---- song B: plan speed through the overlap, then glides back to normal
    rateB = 1.0 if typ == "echo" else float(plan.get("rateB") or 1)
    hold = overlap + (bar * 3 if typ == "echo" else 0)
    glide = (plan.get("glideBars") or 4) * plan.get("barA", 2.0)
    b1 = segment(b_url, plan["bStart"], hold * rateB, b_headers)
    b2 = segment(b_url, plan["bStart"] + hold * rateB, glide * (rateB + 1) / 2, b_headers)
    b3_at = plan["bStart"] + hold * rateB + glide * (rateB + 1) / 2
    b3 = segment(b_url, b3_at, post, b_headers)
    B = np.vstack([stretch(b1, rateB), ramp_chunks(b2, rateB, 1.0), b3])

    total = T0 + len(B) / SR
    meta = {"aFrom": at - pre, "bAt": T0, "bEnd": b3_at + len(b3) / SR}
    out = np.zeros((int(total * SR) + SR, 2), np.float32)
    out[:len(preA)] += preA

    # ---- song A after the transition point
    mix = plan.get("mix") if typ != "echo" else None
    tail_len = overlap + bar * 4
    if mix and plan.get("loop"):
        # A plays on, then its last instrumental bar loops from loop.at to stretch the ending
        lp = plan["loop"]
        at_real = lp["at"] / rateA
        own = stretch(segment(a_url, at, lp["at"], a_headers), rateA)[:int(at_real * SR)]
        clip = stretch(segment(a_url, lp["start"], lp["len"], a_headers), rateA)
        rest = max(0, int((tail_len - len(own) / SR) * SR))
        reps = int(np.ceil(rest / max(1, len(clip)))) + 1
        At = np.vstack([own, np.tile(clip, (reps, 1))[:rest]])
    elif typ == "loop" and plan.get("loop"):
        lp = plan["loop"]
        clip = stretch(segment(a_url, lp["start"], lp["len"], a_headers), rateA)
        reps = int(np.ceil(tail_len * SR / max(1, len(clip))))
        At = np.tile(clip, (reps, 1))[:int(tail_len * SR)]
    else:
        At = stretch(segment(a_url, at, tail_len * rateA, a_headers), rateA)
    n = len(At)

    if typ == "echo":
        q = bar / 4
        dry = env(n, [(0, 1), (q, 1), (q + 0.08, 0), (tail_len, 0)])
        send = env(n, [(0, 0), (0.03, 0.8), (q, 0.8), (q + 0.05, 0), (tail_len, 0)])
        wet_in = At * send
        hpw = env(n, [(0, 0), (q, 1), (tail_len, 1)])  # high-pass rises 150 -> 1800 Hz
        wet_in = _filt("high", 150, wet_in) * (1 - hpw) + _filt("high", 1800, wet_in) * hpw
        d = int(min(1.5, plan.get("barA", 2.0) / 4 * 0.75 / rateA) * SR)
        wet = np.zeros_like(wet_in)
        g = 1.0
        for k in range(1, 9):  # feedback 0.5
            if k * d >= n:
                break
            wet[k * d:] += wet_in[:n - k * d] * g
            g *= 0.5
        place(out, At * dry + wet, T0)
        place(out, B, T0)
    elif mix:
        k = 1 / rateA
        swap, sw, cut = mix["swap"] * k, min(0.3, bar / 8), 10 ** (-30 / 20)
        fo, fe = mix["fadeOutStart"] * k, max(mix["fadeOutStart"] * k + 0.3, mix["fadeOutEnd"] * k)
        gA = env(n, [(0, 1), (fo, 1)] + [(fo + (fe - fo) * j / 12, float(np.cos(j / 12 * np.pi / 2))) for j in range(1, 13)] + [(max(tail_len, fe + 0.01), 0)])
        lowA = _filt("low", 220, At)
        A2 = At - lowA * (1 - env(n, [(0, 1), (swap, 1), (swap + sw, cut), (max(tail_len, swap + sw + 0.01), cut)]))
        hpw = env(n, [(0, 0), (fo, 0), (fe, 1), (max(tail_len, fe + 0.01), 1)])
        A2 = A2 * (1 - hpw) + _filt("high", 700, A2) * hpw
        place(out, A2 * gA, T0)
        nb = len(B)
        fi = max(0.3, mix["fadeIn"] * k)
        gB = env(nb, [(fi * j / 12, float(np.sin(j / 12 * np.pi / 2))) for j in range(13)] + [(max(nb / SR, fi + 0.01), 1)])
        lowB = _filt("low", 220, B)
        shB = env(nb, [(0, cut), (swap, cut), (swap + sw, 1), (max(nb / SR, swap + sw + 0.01), 1)])
        place(out, (B - lowB * (1 - shB)) * gB, T0)
    else:
        # bass swap on a downbeat halfway, B's lows cut before it, A's after it
        swap = round(overlap / bar / 2) * bar
        sw = min(0.3, bar / 8)
        cut = 10 ** (-30 / 20)
        gA = env(n, [(0, 1), (overlap * 0.45, 1)] + [(overlap * 0.45 + overlap * 0.55 * k / 12, float(np.cos(k / 12 * np.pi / 2))) for k in range(1, 13)] + [(tail_len, 0)])
        lowA = _filt("low", 220, At)
        shA = env(n, [(0, 1), (swap, 1), (swap + sw, cut), (tail_len, cut)])
        A2 = At - lowA * (1 - shA)
        hpw = env(n, [(0, 0), (overlap * 0.5, 0), (overlap, 1), (tail_len, 1)])
        A2 = A2 * (1 - hpw) + _filt("high", 700, A2) * hpw
        place(out, A2 * gA, T0)

        nb = len(B)
        up = [(overlap * 0.55 * k / 12, float(np.sin(k / 12 * np.pi / 2))) for k in range(13)]
        gB = env(nb, up + [(nb / SR, 1)])
        lowB = _filt("low", 220, B)
        shB = env(nb, [(0, cut), (swap, cut), (swap + sw, 1), (nb / SR, 1)])
        place(out, (B - lowB * (1 - shB)) * gB, T0)

    out = out[:int(total * SR)]
    return _finish(out, edges), T0, meta


def to_flac(x, path):
    """Lossless and gapless (no encoder delay), so the clip lines up with the songs to the sample."""
    out = subprocess.run(["ffmpeg", "-v", "error", "-nostdin", "-y", "-f", "f32le", "-ar", str(SR), "-ac", "2", "-i", "-",
                          "-c:a", "flac", "-sample_fmt", "s16", "-compression_level", "5", "-f", "flac", path],
                         input=x.astype(np.float32).tobytes(), capture_output=True, timeout=120)
    if out.returncode != 0:
        raise RuntimeError("encode failed: " + out.stderr.decode(errors="ignore")[-200:])


def to_mp3(x, path):
    out = subprocess.run(["ffmpeg", "-v", "error", "-nostdin", "-y", "-f", "f32le", "-ar", str(SR), "-ac", "2", "-i", "-",
                          "-c:a", "libmp3lame", "-b:a", "192k", path], input=x.astype(np.float32).tobytes(),
                         capture_output=True, timeout=120)
    if out.returncode != 0:
        raise RuntimeError("encode failed: " + out.stderr.decode(errors="ignore")[-200:])
