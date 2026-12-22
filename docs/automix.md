# Auto Mix: rules, how it works, and what's next

Read this before touching `server/mixer.py`, `server/render.py` or the `dj*`
functions in `index.html`. The owner tests on an iPhone (home-screen web app)
and a laptop browser.

## The owner's rules (do not break these)
1. Two vocal lines never play on top of each other.
2. Tempo changes are never obvious: they start early (~20-30 s before the mix)
   and move slowly, at most ~15% on one song.
3. The second song plays at its **normal speed** from the moment it comes in
   (its drop is never stretched). The outgoing song does all the easing. If
   ~15% isn't enough to match, neither song changes speed.
4. Merging the beats is the main goal; it must be continuous: never a break,
   a gap, or a stop.
5. Repeats/loops must be seamless: only clean beat-only phrases (2-4 bars, cut
   on the song's real bar times, seams crossfaded), never a single bar, never a
   sung line, and at most ~once more. If nothing clean exists, don't repeat;
   bring the next song in as the first song's beat ends.

## How it works now
- `server/mixer.py` analyses each song once (librosa: tempo, beats, bars with
  energy `e` and rough vocal presence `v`, phrases, key) and `plan(A, B, hints)`
  picks the transition. `hints` are synced-lyrics timings from the app
  (`aVoxEnd`, `bVoxStart`). Main paths:
  - `_long_blend`: B's intro rides under A's last lines; B's lyrics land where
    A's end; bass swap; A fades. Only when tempos are within ~8%.
  - `_extend`: A finishes every word, its beat carries on (A eases slowly to B's
    tempo, `ext.gFrom` = where that glide starts), then B drops in on the
    downbeat at normal speed. Used when B raps straight away or tempos differ.
    If the tempos can't meet within ~15%, `rate` stays 1 and A clears out in a
    quarter bar (`fadeBars: 0.25`).
  - `_pick_loop`: chooses what may repeat (rule 5).
  - Bump `PLAN_VERSION` whenever plans change (it keys the rendered clips).
- `server/render.py` renders a plan to audio. Tempo changes use one continuous
  Rubber Band stretch (`tempo_path`, ffmpeg `rubberband` + `asendcmd`), never
  chunked stretches (those clicked and warbled). `extend_with_loop` does loops
  with 12 ms crossfades.
- Live playback: `GET /api/mixlive` renders the transition as one gapless FLAC
  (`X-Mix: {aFrom, bAt, bEnd, dur}`); it starts on untouched A at `aFrom` and
  ends on untouched B at `bEnd`. The app (`djLive*`) starts it on the
  AudioContext clock at the exact sample, pulls B's player onto it and
  crossfades over near the end. The older timer-driven live mix (`djStart`,
  `djExtend`) is only the fallback. iPhone Safari is bad at JS timing, which is
  why the clip approach exists.
- `GET /api/mixdemo` renders the same thing as an mp3 preview ("Hear next mix").

## Trying a mix locally
With two audio files and the server deps (`librosa`, `numpy`, `scipy`, ffmpeg
with rubberband):

    python server/try_mix.py song_a.mp3 song_b.mp3 out.mp3 [aVoxEnd] [bVoxStart]

It prints the plan and writes the rendered transition.

## Cached instrumental endings

Run Start Marquee AutoMix.cmd from the Windows share containing music/ and
MarqueeFirst.zip and MarqueeModel.onnx (the MDX model named in worker.py). It installs into LocalAppData and resumes at sign-in.
Remove MarqueeFirst.lnk from shell:startup and close the worker to stop.

To rebuild, put tools/first/worker.py and server/stems.py beside python.exe
in an embedded Python 3.12 x64 runtime with numpy 2.2.6, onnxruntime-directml
1.22.0 and imageio-ffmpeg 0.6.0 installed. Zip the contents and replace
__SHA__ in tools/first/Install.cmd with its SHA-256.

The GPU worker verifies a checksum-pinned MDX instrumental model, processes
two audio reads in parallel with one GPU job and one write, and checks again every 15 minutes. The cache under
music/.marquee-stems is ignored by Jellyfin. Each result uses 5.3 MB of
stereo PCM. Vocals are the residual and need no separate file.

For rendered blends with a vocal handoff in the last 30 seconds, AutoMix
fades into the instrumental and repeats a complete phrase when needed.
Preview and live caches distinguish stem variants. Missing, invalid or
unsuitable stems leave the original planner and timer fallback intact.

### Benchmark notes (owner's PC: RTX 2080 8 GB, Ryzen 7 5700X)
- MDX-Net `UVR-MDX-NET-Inst_HQ_3`, CUDA via audio-separator: ~3-5 s per 30 s
  clip, ~14-16 s per full song; CPU ~25 s per 30 s and 3.3 GB RAM (too big for
  the NAS's 1 GiB music container).
- A beat-stem demo that worked (Rob And Scam 114 bpm -> Toe To Toe 85.5 bpm):
  A slows gently (~-8.5%, smoothstep) over its last 8 bars, then 8 bars of A's
  beat stem (a clean 4-bar block twice) keep slowing until A's bar length
  equals B's, B's bar 0 lands as the beat-only run ends, A's beat high-passed
  at 180 Hz under B's intro, B at native tempo from its drop. Neighbouring keys
  (Em vs Fm) can rub while both beats play; a semitone shift of A's beat is an
  option.

## How it chooses (17 Dec 2026, modelled on Apple Music's AutoMix)

The owner's direction: "make it sound good"; stems, slowing, speeding up and loops are
tools that guide the choice, not goals. Apple's AutoMix is the reference model:
analyse tempo, key and structure, beat-match only when the songs are close, and fall
back to a simple crossfade when they clash. (Album-in-order detection was considered
and left out at his request.)

- **Close tempos (within ~6%, half/double time counts):** the beat-matched blend
  (`_long_blend` / `_extend`), with the beat-only stems, slow tempo easing and
  phrase loops available as tools.
- **Tempos clash (> `CLEAN_DEV` = 6%):** no stretching, looping or vocal removal.
  `_clean_fade`: B starts from its intro up to 8 s before A's last word and rises
  slowly (equal power), so B's first word lands just after A's last; the bass swaps at
  A's last word; A then fades over 2+ bars with a rising high-pass. A's outro after its
  last word is not waited out (this is the "trim the dead part" fallback), and nothing
  is ever cut mid-lyric. Rendered by the `typ == "fade" and plan["fade"]` branch of
  `render.render`.
- Every gain change is a smooth curve over at least ~2 s; no hard cuts.
