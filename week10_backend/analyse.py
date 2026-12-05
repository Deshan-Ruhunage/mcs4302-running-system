"""Week 10 lab: analyse w10_results.csv.

    python analyse.py              # reads w10_results.csv next to this file

Prints a summary table, the effective application-level transfer rate
(bytes x 8 / overhead, which includes HTTP and any simulated delay), energy estimates and the
break-even points, and saves w10_summary.csv and w10_plot.png.

Energy is ESTIMATED with the lecture's model, using assumed phone power values
(not measured on the emulator):
    E_local   = P_COMPUTE * T_local
    E_offload = P_TRANSMIT * T_network + P_IDLE * T_server
"""
import csv
import os
import statistics
from collections import defaultdict

P_COMPUTE = 0.9   # W, phone CPU busy (assumption)
P_TRANSMIT = 1.3  # W, radio sending (assumption)
P_IDLE = 0.3      # W, phone waiting for the server (assumption)

HERE = os.path.dirname(os.path.abspath(__file__))
SRC = os.path.join(HERE, "w10_results.csv")


def p95(xs):
    xs = sorted(xs)
    k = 0.95 * (len(xs) - 1)
    lo, hi = int(k), min(int(k) + 1, len(xs) - 1)
    return xs[lo] + (xs[hi] - xs[lo]) * (k - lo)


def load():
    groups = defaultdict(list)
    bad = 0
    with open(SRC) as f:
        for r in csv.DictReader(f):
            if r["warmup"].lower() in ("1", "true"):
                continue
            if r["checksum_ok"].lower() not in ("1", "true"):
                bad += 1
                continue  # wrong result: exclude from the timing analysis
            key = (r["mode"], r["profile"], int(r["size"]), int(r["passes"]))
            groups[key].append(r)
    return groups, bad


def summarise(groups):
    rows = []
    for (mode, profile, size, passes), rs in sorted(groups.items()):
        total = [float(r["total_ms"]) for r in rs]
        comp = [float(r["compute_ms"]) for r in rs]
        over = [float(r["overhead_ms"]) for r in rs]
        nbytes = int(rs[0]["bytes"])
        t, c, o = statistics.median(total), statistics.median(comp), statistics.median(over)
        if mode == "local":
            energy = P_COMPUTE * t / 1000
            eff = ""
        else:
            # Simplification: transmit-level power for the whole overhead period
            energy = (P_TRANSMIT * o + P_IDLE * c) / 1000
            eff = round(nbytes * 8 / (o / 1000) / 1e6, 1) if o > 0 else ""
        rows.append(dict(mode=mode, profile=profile, size=size, passes=passes, n=len(rs),
                         median_ms=round(t, 1), p95_ms=round(p95(total), 1),
                         compute_ms=round(c, 1), overhead_ms=round(o, 1),
                         eff_rate_mbps=eff, energy_J=round(energy, 3)))
    return rows


def crossing(xs, local, remote):
    """First passes value where offloading becomes better (linear interpolation)."""
    d = [l - r for l, r in zip(local, remote)]  # > 0 means offloading is better
    if d[0] > 0:
        return f"offloading already better at the lowest tested value ({xs[0]} passes)"
    for i in range(1, len(xs)):
        if d[i - 1] <= 0 < d[i]:
            x = xs[i - 1] + (xs[i] - xs[i - 1]) * (-d[i - 1]) / (d[i] - d[i - 1])
            return f"about {x:.1f} passes"
    return f"no break-even point within the tested range (up to {xs[-1]} passes)"


def main():
    if not os.path.exists(SRC):
        raise SystemExit(f"No results yet: {SRC} not found. Run the app first.")
    groups, bad = load()
    rows = summarise(groups)
    if not rows:
        raise SystemExit("No valid measured trials (warm-ups and wrong checksums are excluded). "
                         "Check your results file.")

    print(f"\n{'mode':7} {'profile':7} {'size':>5} {'passes':>6} {'n':>3} {'median':>8} {'p95':>8} "
          f"{'compute':>8} {'overhead':>8} {'eff Mbps':>8} {'energy J':>8}")
    for r in rows:
        print(f"{r['mode']:7} {r['profile']:7} {r['size']:>5} {r['passes']:>6} {r['n']:>3} "
              f"{r['median_ms']:>8} {r['p95_ms']:>8} {r['compute_ms']:>8} {r['overhead_ms']:>8} "
              f"{str(r['eff_rate_mbps']):>8} {r['energy_J']:>8}")
    if bad:
        print(f"\nWARNING: {bad} trials had a checksum mismatch and were excluded. Check your server call.")

    print("\nBreak-even (512 px), where offloading starts to win (interpolated between measured points):")
    local = {r["passes"]: r for r in rows if r["mode"] == "local" and r["size"] == 512}
    for prof in ("fast", "slow"):
        srv = {r["passes"]: r for r in rows if r["mode"] == "server" and r["profile"] == prof and r["size"] == 512}
        xs = sorted(set(local) & set(srv))
        if len(xs) < 2:
            print(f"  {prof:5}: not enough runs")
            continue
        t = crossing(xs, [local[x]["median_ms"] for x in xs], [srv[x]["median_ms"] for x in xs])
        e = crossing(xs, [local[x]["energy_J"] for x in xs], [srv[x]["energy_J"] for x in xs])
        print(f"  {prof:5} network:  time -> {t};  energy -> {e}")

    out = os.path.join(HERE, "w10_summary.csv")
    with open(out, "w", newline="") as f:
        w = csv.DictWriter(f, fieldnames=list(rows[0].keys()))
        w.writeheader()
        w.writerows(rows)
    print(f"\nSaved {out}")

    try:
        import matplotlib
        matplotlib.use("Agg")
        import matplotlib.pyplot as plt
    except ImportError:
        print("matplotlib not installed: skipping the plot")
        return
    fig, ax = plt.subplots(1, 2, figsize=(11, 4))
    series = [("local", "local", "Local (phone)"), ("server", "fast", "Offload, fast network"),
              ("server", "slow", "Offload, slow network")]
    for mode, prof, label in series:
        pts = sorted((r["passes"], r["median_ms"], r["energy_J"]) for r in rows
                     if r["mode"] == mode and r["profile"] == prof and r["size"] == 512)
        if pts:
            ax[0].plot([p[0] for p in pts], [p[1] for p in pts], marker="o", label=label)
            ax[1].plot([p[0] for p in pts], [p[2] for p in pts], marker="o", label=label)
    ax[0].set(title="Time (512 px, median)", xlabel="Blur passes", ylabel="ms")
    ax[1].set(title="Estimated phone energy (512 px)", xlabel="Blur passes", ylabel="J")
    for a in ax:
        a.grid(alpha=0.3)
        a.legend()
    fig.tight_layout()
    png = os.path.join(HERE, "w10_plot.png")
    fig.savefig(png, dpi=130)
    print(f"Saved {png}")


if __name__ == "__main__":
    main()
