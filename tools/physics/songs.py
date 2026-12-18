"""Builds every song with the song builder under a physics setting and reports which notes don't get a pad."""
import sys, os
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from engine import melodies, build, simulate, TODAY

def report(P, label, only=None):
    bad = 0; total = 0
    for name, mel in melodies():
        if only and name not in only: continue
        pads, drop, fails = build(mel, P)
        total += 1
        if fails:
            bad += 1; print(f"  {label}: {name}: {len(mel) - len(fails)}/{len(mel)} notes, first miss at {fails[0][0]} ({fails[0][1]})")
    print(f"{label}: {total - bad}/{total} songs complete")

if __name__ == "__main__":
    NEW = dict(bar=0.35, bumper=0.6, wall=0.12, drag=1.2, grip=0.4)
    report(TODAY, "today", only=set(sys.argv[1:]) or None)
    report(NEW, "new", only=set(sys.argv[1:]) or None)
