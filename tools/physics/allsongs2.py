import sys, os
from multiprocessing import Pool
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from engine import melodies, build_back
def one(args):
    (name, mel), P = args
    pads, drop, fails = build_back(mel, P)
    return name, len(mel), fails
if __name__ == "__main__":
    drag, wall, bump = (float(v) for v in sys.argv[1:4])
    P = dict(bar=0.45, bumper=bump, wall=wall, drag=drag, grip=0.0)
    ok = 0; ms = melodies()
    with Pool(os.cpu_count()) as pool:
        for name, n, fails in pool.imap_unordered(one, [(m, P) for m in ms]):
            if fails: print(f"  {name}: {n - len(fails)}/{n}, misses at {[f[0] for f in fails][:6]}", flush=True)
            else: ok += 1
    print(f"BUILDER+BACKSTEP drag {drag} wall {wall} bumper {bump}: {ok}/{len(ms)} songs complete")
