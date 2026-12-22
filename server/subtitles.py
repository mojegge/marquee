"""Subtitles built into a film, read from where you are watching.

Jellyfin reads the whole film before it hands over the first line, which took 16 to 26 minutes for some titles. This reads
one short stretch at a time through Jellyfin's own stream, with the viewer's sign-in, and passes each line on as it is found.

  GET /api/subtitles?item=<id>&source=<media source id>&track=<n>&from=<seconds>[&big=1]
      big is for films of a very high bitrate, which are read more gently.
      n counts the subtitle tracks inside the file, from 0. Answers with a text/event-stream:
      event "ready" (the film is open), data {"s":start,"e":end,"t":text} per line, event "end" {"to":seconds}
"""
import functools, json, os, re, select, subprocess, threading, time, urllib.parse

WINDOW = 300      # seconds of film per request
SLACK = 12        # read this much further: ffmpeg counts from the picture just before the asked moment
READ_RATE = 2     # times normal speed at most: the NAS disks are slow (4 to 10 MB/s) and the film needs them too
MAX_TIME = 330    # seconds one request may take
_slots = threading.BoundedSemaphore(4)
_TIME = re.compile(r"(?:(\d+):)?(\d+):(\d+)[.,](\d+)\s*-->\s*(?:(\d+):)?(\d+):(\d+)[.,](\d+)")


@functools.lru_cache(maxsize=1)
def _burst():
    """Read the first moments at full speed, where this ffmpeg knows how (6.1 and later)."""
    out = subprocess.run(["ffmpeg", "-hide_banner", "-h", "full"], capture_output=True, text=True, errors="replace").stdout
    return ["-readrate_initial_burst", "15"] if "readrate_initial_burst" in out else []


def command(url, track, start, report, rate=None):
    # The picture is passed along (and thrown away) only so ffmpeg knows how far it is: subtitles alone can be silent for minutes.
    # -copyts keeps the film's own times; without it ffmpeg shifts every line when a seek lands a little early.
    return ["ffmpeg", "-v", "error", "-nostdin", "-copyts", "-start_at_zero", "-readrate", str(rate or READ_RATE), *_burst(), "-progress", f"pipe:{report}", "-ss", f"{start:.3f}",
            "-probesize", "500000", "-analyzeduration", "500000", "-i", url,
            "-map", f"0:s:{track}", "-c:s", "webvtt", "-flush_packets", "1", "-f", "webvtt", "pipe:1",
            "-map", "0:V:0?", "-c:v", "copy", "-f", "null", "-"]


def cue(block):
    """One WebVTT block as a dict, or None."""
    lines = block.strip("\n").split("\n")
    for i, line in enumerate(lines[:2]):
        m = _TIME.match(line)
        if m:
            h, mi, s, ms, h2, mi2, s2, ms2 = (int(x or 0) for x in m.groups())
            a, b = h*3600+mi*60+s+ms/1000, h2*3600+mi2*60+s2+ms2/1000
            text = "\n".join(lines[i+1:]).strip()
            return {"s": round(a, 3), "e": round(b, 3), "t": text} if text and b > a else None
    return None


def event(data, name=None):
    return ((f"event: {name}\n" if name else "") + "data: " + json.dumps(data, ensure_ascii=False) + "\n\n").encode()


def launch(url, track, start, rate=None):
    """ffmpeg, and the pipe where it says how far it is (its own -t doesn't stop subtitles)."""
    report, end = os.pipe()
    try:
        return subprocess.Popen(command(url, track, start, end, rate), stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, pass_fds=(end,)), report
    except BaseException:
        os.close(report)
        raise
    finally:
        os.close(end)


def pump(proc, report, sock, write, start):
    """Pass lines on as they come. Stops when the viewer has gone, which closes the connection."""
    buf, begun, quiet, ready, sources = b"", time.monotonic(), time.monotonic(), False, [proc.stdout, sock, report]
    while True:
        able, _, _ = select.select(sources, [], [], 1)
        now = time.monotonic()
        if sock in able:
            return
        if now - begun > MAX_TIME:
            return
        if proc.stdout in able:
            data = proc.stdout.read1(65536)
            buf += data
            if not ready and buf:
                ready = True
                write(event({}, "ready"))
            *blocks, buf = buf.split(b"\n\n")
            if not data:
                blocks.append(buf)
            for b in blocks:
                c = cue(b.decode("utf-8", "replace").replace("\r", ""))
                if c:
                    write(event(c))
                    quiet = now
            if not data:
                if proc.wait(timeout=10) == 0:
                    write(event({"to": start + WINDOW}, "end"))
                return
        if report in able:
            said = os.read(report, 65536)
            if not said:
                sources.remove(report)
            far = re.findall(rb"out_time_us=(\d+)", said)
            if far and int(far[-1]) / 1e6 >= WINDOW + SLACK:
                return write(event({"to": start + WINDOW}, "end"))
        if now - quiet > 10:   # keeps the proxies in between from hanging up
            write(b": still reading\n\n")
            quiet = now


def serve(handler, jellyfin, token, qs):
    item, source = (re.sub("-", "", (qs.get(k) or [""])[0]) for k in ("item", "source"))
    try:
        track, start = int((qs.get("track") or [""])[0]), float((qs.get("from") or ["0"])[0])
    except ValueError:
        track = -1
    if not re.fullmatch("[0-9a-fA-F]{32}", item) or not re.fullmatch("[0-9a-fA-F]{32}", source) \
            or not 0 <= track < 200 or not 0 <= start < 86400:
        return handler.send_json({"error": "bad request"}, 400)
    if not _slots.acquire(timeout=3):
        return handler.send_json({"error": "busy"}, 503)
    proc = report = None
    try:
        url = f"{jellyfin}/Videos/{item}/stream?" + urllib.parse.urlencode({"static": "true", "mediaSourceId": source, "api_key": token})
        proc, report = launch(url, track, start, 1.3 if qs.get("big") == ["1"] else None)
        handler.close_connection = True
        handler.send_response(200)
        # An event stream is the one kind of answer the proxies in between pass on line by line.
        handler.send_header("Content-Type", "text/event-stream; charset=utf-8")
        handler.send_header("Cache-Control", "no-store, no-transform")
        handler.send_header("X-Accel-Buffering", "no")
        handler.send_header("Connection", "close")
        handler.cors()
        handler.end_headers()
        def write(b):
            handler.wfile.write(b)
            handler.wfile.flush()
        pump(proc, report, handler.connection, write, start)
    except OSError:
        pass   # the viewer left
    finally:
        if proc:
            if proc.poll() is None:
                proc.kill()
            proc.stdout.close()
            proc.wait()
            os.close(report)
        _slots.release()
