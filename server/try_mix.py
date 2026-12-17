"""Render an Auto Mix transition between two local audio files (for testing the planner/renderer).

    python server/try_mix.py song_a.mp3 song_b.mp3 out.mp3 [aVoxEnd] [bVoxStart]
"""
import json, os, sys, tempfile

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
os.environ.setdefault("ANALYSIS_DIR", os.path.join(tempfile.gettempdir(), "marquee-analysis"))
import mixer, render  # noqa: E402


def main():
    if len(sys.argv) < 4:
        sys.exit(__doc__)
    a, b, out = sys.argv[1:4]
    hints = {}
    if len(sys.argv) > 4:
        hints["aVoxEnd"] = float(sys.argv[4])
    if len(sys.argv) > 5:
        hints["bVoxStart"] = float(sys.argv[5])
    A = mixer.analyze("file:" + os.path.basename(a), lambda: a)
    B = mixer.analyze("file:" + os.path.basename(b), lambda: b)
    plan = mixer.plan(A, B, hints)
    print(json.dumps(plan, indent=1))
    x, _, meta = render.render(plan, a, b, pre=6, post=12, edges=True)
    render.to_mp3(x, out)
    print("meta", meta, "->", out)


if __name__ == "__main__":
    main()
