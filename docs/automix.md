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

## Next: stem separation (planned, not built)
Goal: when A sings right to the end, split A's last ~30 s into vocals +
instrumental, so A's beat can carry on (and be looped) without its vocals under
B. Plan:
- Separate only the last ~30 s of the outgoing song, once, cached
  (`/app/data/stems/<id>.flac`). Done in the background while the song plays,
  when the mix clip is built.
- Model: a light MDX-Net instrumental model (ONNX) via `audio-separator`, or
  Demucs on a GPU machine. The NAS is CPU-only with ~1 GiB for the music
  service, so memory is the constraint; run one at a time (share
  `_analysis_slots`). A GPU benchmark on the owner's PC is in progress.
- Mixer: after A's last word, crossfade A from the full mix to its instrumental;
  loops come from the instrumental; allow longer blends when a stem exists.
- Fallback: no stem (failure or >90 s) = today's behaviour.
