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


_RB = None


def _rubberband():
    """Rubber Band keeps music clean when sped up or slowed down; atempo (made for speech) is the fallback."""
    global _RB
    if _RB is None:
        try:
            _RB = " rubberband " in subprocess.run(["ffmpeg", "-hide_banner", "-filters"], capture_output=True, text=True, timeout=20).stdout
        except Exception:
            _RB = False
    return _RB


STEP = 0.25  # seconds between tempo updates in a glide (small enough to be smooth)


def _rates(dur, points):
    ts = np.arange(0, max(dur, STEP), STEP)
    rs = np.interp(ts, [p[0] for p in points], [p[1] for p in points])
    return ts, rs


def out_time(t_in, points):
    """Where input second t_in lands in the output of tempo_path(points)."""
    ts, rs = _rates(t_in + STEP, points)
    k = int(t_in // STEP)
    return float(np.sum(STEP / rs[:k]) + (t_in - k * STEP) / rs[min(k, len(rs) - 1)])


def tempo_path(x, points):
    """Change speed without changing pitch, following [(input seconds, rate), ...] (linear between,
    held after). One continuous stretch, so there are no joins, clicks or warble from chunks."""
    if len(x) == 0:
        return x
    dur = len(x) / SR
    ts, rs = _rates(dur, points)
    if np.all(np.abs(rs - 1) < 1e-3):
        return x
    name = "rubberband" if _rubberband() else "atempo"
    cmds, last = [], rs[0]
    for t, r in zip(ts[1:], rs[1:]):
        if abs(r - last) > 2e-4:
            cmds.append(f"{t:.3f} {name}@t tempo {r:.5f}")
            last = r
    filt = f"rubberband@t=tempo={rs[0]:.5f}:channels=together" if name == "rubberband" else f"atempo@t={rs[0]:.5f}"
    af = (f"asendcmd=c='{';'.join(cmds)}'," if cmds else "") + filt
    out = subprocess.run(["ffmpeg", "-v", "error", "-nostdin", "-f", "f32le", "-ar", str(SR), "-ac", "2", "-i", "-",
                          "-af", af, "-f", "f32le", "-"],
                         input=x.astype(np.float32).tobytes(), capture_output=True, timeout=300)
    if out.returncode != 0 or not out.stdout:
        return x
    return np.frombuffer(out.stdout, dtype=np.float32).reshape(-1, 2).copy()


def stretch(x, rate):
    """Change speed without changing pitch (like the browser's preservesPitch)."""
    if abs(rate - 1) < 1e-3:
        return x
    return tempo_path(x, [(0, rate)])


def ramp_chunks(x, r0, r1, steps=None):
    """Smooth speed glide from r0 to r1 across x."""
    if abs(r0 - 1) < 1e-3 and abs(r1 - 1) < 1e-3:
        return x
    return tempo_path(x, [(0, r0), (len(x) / SR, r1)])


def locate(y_tail, x, search_from):
    """Sample index in x where y_tail (a short piece of x, maybe a few ms off) starts."""
    a = y_tail[:, 0] + y_tail[:, 1]
    best, bi = None, search_from
    lo, hi = max(0, search_from - SR // 2), min(len(x) - len(a), search_from + SR // 2)
    xm = x[:, 0] + x[:, 1]
    for i in range(lo, hi, 16):
        d = float(np.abs(xm[i:i + len(a)] - a).mean())
        if best is None or d < best:
            best, bi = d, i
    for i in range(max(lo, bi - 16), min(hi, bi + 16)):
        d = float(np.abs(xm[i:i + len(a)] - a).mean())
        if d < best:
            best, bi = d, i
    return bi


XF = 0.012  # seconds of crossfade at every loop seam


def extend_with_loop(a_url, at, own_len, start, length, total, headers=None, stem=None):
    """Song A from `at` for own_len seconds, then the piece [start, start+length) repeated until
    `total` seconds, every seam a short crossfade into the music that really follows, so no clicks."""
    xf = int(XF * SR)
    own_n = int(round(own_len * SR))
    n = int(round(total * SR))
    if stem is None:
        own = segment(a_url, at, own_len + XF * 2, headers)
        seg = segment(a_url, start, length + XF * 2, headers)
    else:
        origin, instrumental, swap = stem
        cut = round((swap - at) * SR)
        own = np.zeros((own_n + xf, 2), np.float32)
        i = round((swap - origin) * SR)
        part = instrumental[i:i + len(own) - cut]
        own[cut:cut + len(part)] = part
        # Keep the original through the last word, then remove vocals over 80 ms.
        fade = min(round(.08 * SR), len(own) - cut)
        full = segment(a_url, at, (cut + fade) / SR, headers)[:cut + fade]
        alpha = np.clip((np.arange(len(full)) - cut) / max(1, fade), 0, 1)[:, None]
        own[:len(full)] = full * (1 - alpha) + own[:len(full)] * alpha
        j = round((start - origin) * SR)
        seg = instrumental[j:j + round(length * SR) + xf]

    L = max(xf * 2, int(round(length * SR)))
    out = np.zeros((n + len(seg) + len(own), 2), np.float32)
    up = np.linspace(0, 1, xf, dtype=np.float32)[:, None]
    o = own.copy()
    if len(o) >= own_n + xf:
        o[own_n:own_n + xf] *= up[::-1]
        o = o[:own_n + xf]
    out[:len(o)] += o
    k = own_n
    while k < n:
        c = seg[:L + xf].copy()
        c[:xf] *= up
        if len(c) > L:
            c[L:L + xf] *= up[::-1][:len(c) - L]
        out[k:k + len(c)] += c
        k += L
    return out[:n]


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


def render_extend(plan, a_url, b_url, a_headers=None, b_headers=None, pre=PRE, post=POST, edges=True, stem=None):
    """A finishes, its beat carries on (looping if needed) while gliding slowly to the meeting tempo,
    B drops in there and glides back to its own speed. Each song is one continuous stretch."""
    ex, barA = plan["ext"], plan.get("barA", 2.0)
    r = ex.get("rate", 1.0)
    at = plan["aStart"]
    g_from = min(at, ex.get("gFrom", at))                # A's tempo glide starts here, well before the end
    pre = max(pre, at - g_from + 1.0)
    PR = 1.0                                              # pre-roll fed to the stretcher and thrown away
    preA = segment(a_url, at - pre, g_from - (at - pre), a_headers)
    T0 = len(preA) / SR
    fadeA = (ex.get("fadeBars") or 2) * barA            # A-time of A's fade under B
    need = ex["bIn"] + fadeA + barA                       # A-time needed after the mix starts
    lead = segment(a_url, g_from - PR, PR + at - g_from, a_headers)[:int(round((PR + at - g_from) * SR))]
    lp = plan.get("loop")
    if lp:
        src = extend_with_loop(a_url, at, lp["at"], lp["start"], lp["len"], max(need, lp["at"] + 0.1), a_headers, stem)
    else:
        src = segment(a_url, at, need, a_headers)
    a_in = np.vstack([lead, src])
    g_len = PR + (at - g_from) + ex["bIn"]                # input seconds until B comes in
    pts = [(0, 1.0), (PR, 1.0), (g_len, r)]
    Ay = tempo_path(a_in, pts)
    Ay = Ay[int(round(PR * SR)):]                         # drop the pre-roll (played at normal speed)
    T = out_time(g_len, pts) - PR                         # output seconds from g_from until B comes in
    cut_i = int(round(T * SR))
    A1, A2 = Ay[:cut_i], Ay[cut_i:]
    fl = fadeA / r
    n2 = len(A2)
    gA = env(n2, [(fl * j / 12, float(np.cos(j / 12 * np.pi / 2))) for j in range(13)] + [(max(n2 / SR, fl + 0.01), 0)])
    cut = 10 ** (-30 / 20)
    A2 = A2 - _filt("low", 220, A2) * (1 - env(n2, [(0, 1), (0.2, cut), (max(n2 / SR, 0.21), cut)]))
    hpw = env(n2, [(0, 0), (fl, 1), (max(n2 / SR, fl + 0.01), 1)])
    A2 = (A2 * (1 - hpw) + _filt("high", 700, A2) * hpw) * gA
    # B: starts at the meeting tempo and glides slowly back to its own speed, in one continuous stretch
    rateB = float(plan.get("rateB") or 1)
    glide = (plan.get("glideBars") or 8) * barA / r
    bpr = min(0.5, plan["bStart"])
    b_in_len = bpr + fl * rateB + glide * (rateB + 1) / 2 + post
    b_in = segment(b_url, plan["bStart"] - bpr, b_in_len, b_headers)
    bpts = [(0, rateB), (bpr + fl * rateB, rateB), (bpr + fl * rateB + glide * (rateB + 1) / 2, 1.0)]
    By = tempo_path(b_in, bpts)
    B = By[int(round(out_time(bpr, bpts) * SR)):]
    # find exactly which point of song B the clip ends on (the stretcher can be a few ms off)
    tail = B[-SR // 2:]
    guess = len(b_in) - len(tail)
    bi = locate(tail, b_in, guess)
    b_end = plan["bStart"] - bpr + (bi + len(tail)) / SR
    total = T0 + T + len(B) / SR
    meta = {"aFrom": at - pre, "bAt": T0 + T, "bEnd": b_end}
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


def render(plan, a_url, b_url, a_headers=None, b_headers=None, pre=PRE, post=POST, edges=True, stem=None):
    """Returns (audio, T0, meta). meta: aFrom = song A position where the audio starts (unchanged A),
    bAt = seconds into the audio where B comes in, bEnd = song B position where the audio ends (unchanged B)."""
    if plan.get("ext"):
        return render_extend(plan, a_url, b_url, a_headers, b_headers, pre, post, edges, stem)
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
        if plan.get("fade"):
            overlap = max(overlap, plan["fade"]["bUp"])
    else:
        overlap = max(bar * 2, (plan["aEnd"] - plan["aStart"]) / rateA)

    # ---- song B: plan speed through the overlap, then glides back to normal
    rateB = 1.0 if typ == "echo" else float(plan.get("rateB") or 1)
    hold = overlap + (bar * 3 if typ == "echo" else 0)
    glide = (plan.get("glideBars") or 4) * plan.get("barA", 2.0)
    g_in = glide * (rateB + 1) / 2
    b_in = segment(b_url, plan["bStart"], hold * rateB + g_in + post, b_headers)
    if abs(rateB - 1) < 1e-3:
        B, b_end = b_in, plan["bStart"] + len(b_in) / SR
    else:  # one continuous stretch: plan speed through the overlap, then a smooth glide back to normal
        B = tempo_path(b_in, [(0, rateB), (hold * rateB, rateB), (hold * rateB + g_in, 1.0)])
        tail = B[-SR // 2:]
        b_end = plan["bStart"] + (locate(tail, b_in, len(b_in) - len(tail)) + len(tail)) / SR

    total = T0 + len(B) / SR
    meta = {"aFrom": at - pre, "bAt": T0, "bEnd": b_end}
    out = np.zeros((int(total * SR) + SR, 2), np.float32)
    out[:len(preA)] += preA

    # ---- song A after the transition point
    mix = plan.get("mix") if typ != "echo" else None
    tail_len = overlap + bar * 4
    if mix and plan.get("loop"):
        # A plays on, then its last instrumental bar loops from loop.at to stretch the ending
        lp = plan["loop"]
        at_real = lp["at"] / rateA
        At = stretch(extend_with_loop(a_url, at, lp["at"], lp["start"], lp["len"],
                                      max(tail_len * rateA, lp["at"] + 0.1), a_headers, stem), rateA)
    elif typ == "loop" and plan.get("loop"):
        lp = plan["loop"]
        At = stretch(extend_with_loop(a_url, lp["start"], 0, lp["start"], lp["len"], tail_len * rateA, a_headers), rateA)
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
    elif typ == "fade" and plan.get("fade"):
        # B's intro rises slowly under A's last line (equal power), B's bass waits for the swap at A's
        # last word, then A fades out over 2+ bars with its lows gone and a rising high-pass. No cuts.
        f = plan["fade"]
        cut = 10 ** (-30 / 20)
        sw = max(0.3, plan.get("barA", 2.0) / 4)
        swap, a0, al = f["swap"], f["aFrom"], f["aLen"]
        gA = env(n, [(0, 1), (a0, 1)] + [(a0 + al * j / 16, float(np.cos(j / 16 * np.pi / 2))) for j in range(1, 17)]
                 + [(max(tail_len, a0 + al + 0.01), 0)])
        lowA = _filt("low", 220, At)
        A2 = At - lowA * (1 - env(n, [(0, 1), (swap, 1), (swap + sw, cut), (max(tail_len, swap + sw + 0.01), cut)]))
        hpw = env(n, [(0, 0), (a0, 0), (a0 + al, 1), (max(tail_len, a0 + al + 0.01), 1)])
        A2 = A2 * (1 - hpw) + _filt("high", 600, A2) * hpw
        place(out, A2 * gA, T0)
        nb = len(B)
        up = f["bUp"]
        gB = env(nb, [(up * j / 16, float(np.sin(j / 16 * np.pi / 2)) ** 1.5) for j in range(17)] + [(max(nb / SR, up + 0.01), 1)])
        lowB = _filt("low", 220, B)
        shB = env(nb, [(0, cut), (swap, cut), (swap + sw, 1), (max(nb / SR, swap + sw + 0.01), 1)])
        place(out, (B - lowB * (1 - shB)) * gB, T0)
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
