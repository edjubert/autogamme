"""Chiffres du spike : dérive, résolution, stabilité, distribution des positions.

    .venv/bin/python analyze.py --observations out/observations.json \
        --static out/observations-static.json --calibration calibration.json \
        --plot out/position-timeline.png

Sort des chiffres sur stdout, destinés au README.
"""

from __future__ import annotations

import argparse
import json
import math

import numpy as np

import neck


def load(path: str) -> dict:
    with open(path, encoding="utf-8") as fh:
        return json.load(fh)


def positions(payload: dict) -> dict[int, tuple[float, float]]:
    """frame_index -> (temps, frette estimée)."""
    return {
        o["frame_index"]: (o["time_s"], o["position"]["fret"])
        for o in payload["observations"]
        if "position" in o
    }


def px_per_fret(calibration: dict, frets=(1.0, 3.0, 5.0, 7.0, 9.0, 12.0)) -> list[tuple[float, float]]:
    """Résolution spatiale du repère, en pixels par frette, le long du manche."""
    frame = neck.NeckFrame.from_calibration(calibration)
    h = neck.homography_from_quad(frame.quad)
    inv = np.linalg.inv(h)
    rows = []
    for fret in frets:
        u1 = neck.fret_to_u(fret)
        u2 = neck.fret_to_u(fret + 1.0)
        uv = np.array([[u1, 0.5], [u2, 0.5]])
        homog = np.hstack([uv, np.ones((2, 1))]) @ inv.T
        points = homog[:, :2] / homog[:, 2:3]
        rows.append((fret, float(np.linalg.norm(points[1] - points[0]))))
    return rows


def window_stability(fret_by_frame: dict[int, tuple[float, float]], window_s: float = 1.5) -> dict:
    """Dispersion de l'estimation dans des fenêtres glissantes de `window_s`.

    1.5 s = 4 à 5 frames à 3 fps : assez pour une dispersion, assez court pour que
    la main soit encore dans la même position.
    """
    times = np.array([v[0] for v in fret_by_frame.values()])
    frets = np.array([v[1] for v in fret_by_frame.values()])
    order = np.argsort(times)
    times, frets = times[order], frets[order]
    mads = []
    for start in np.arange(times.min(), times.max() - window_s, window_s / 2):
        mask = (times >= start) & (times < start + window_s)
        if mask.sum() >= 3:
            chunk = frets[mask]
            mads.append(float(np.median(np.abs(chunk - np.median(chunk)))))
    mads = np.array(mads)
    return {
        "windows": int(len(mads)),
        "mad_median": round(float(np.median(mads)), 3) if len(mads) else 0.0,
        "mad_p90": round(float(np.percentile(mads, 90)), 3) if len(mads) else 0.0,
        "share_windows_below_half_fret": round(float(np.mean(mads < 0.5)), 3) if len(mads) else 0.0,
        "share_windows_below_one_fret": round(float(np.mean(mads < 1.0)), 3) if len(mads) else 0.0,
    }


def fret_clustering(frets: np.ndarray) -> dict:
    """Les positions estimées tombent-elles près de frettes entières ?"""
    fractional = frets - np.round(frets)
    return {
        "share_within_0_3_of_integer": round(float(np.mean(np.abs(fractional) < 0.3)), 3),
        "share_within_0_25_of_integer": round(float(np.mean(np.abs(fractional) < 0.25)), 3),
    }


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--observations", default="out/observations.json")
    parser.add_argument("--static", default="out/observations-static.json")
    parser.add_argument("--calibration", default="calibration.json")
    parser.add_argument("--plot", default=None)
    args = parser.parse_args()

    compensated = load(args.observations)
    static = load(args.static)
    calibration = load(args.calibration)

    drift = positions(compensated)
    fixed = positions(static)
    common = sorted(set(drift) & set(fixed))
    print(f"frames avec position dans les deux passes : {len(common)}")

    deltas = np.array([abs(drift[k][1] - fixed[k][1]) for k in common])
    times = np.array([drift[k][0] for k in common])
    print(f"écart quadrilatère fixe / compensé : médiane {np.median(deltas):.2f} frette, "
          f"p90 {np.percentile(deltas, 90):.2f}, max {deltas.max():.2f}")
    for low, high in ((13, 30), (30, 60), (60, 90), (90, 120)):
        mask = (times >= low) & (times < high)
        if mask.any():
            print(f"  {low:3d}-{high:3d} s : écart médian {np.median(deltas[mask]):.2f} frette "
                  f"(n={int(mask.sum())})")

    shifts = np.array([o.get("drift_px", 0.0) for o in compensated["observations"]])
    print(f"dérive caméra estimée : médiane {np.median(shifts):.1f} px, max {shifts.max():.1f} px")

    print("\nrésolution du repère (pixels par frette, sur le bord haut du manche) :")
    for fret, px in px_per_fret(calibration):
        print(f"  frette {fret:4.1f} : {px:5.1f} px/frette")

    stats = window_stability(drift)
    print("\nstabilité par fenêtre glissante de 1.5 s (médiane des écarts absolus à la médiane) :")
    for key, value in stats.items():
        print(f"  {key}: {value}")

    ordered = sorted(drift.items(), key=lambda item: item[1][0])
    series = np.array([v[1] for _, v in ordered])
    jitter = np.abs(np.diff(series))
    smoothed = np.array([np.median(series[max(0, i - 1):i + 2]) for i in range(len(series))])
    jitter_smoothed = np.abs(np.diff(smoothed))
    print("\nbruit frame à frame (3 fps) :")
    print(f"  brut          : médiane {np.median(jitter):.3f} frette, p90 {np.percentile(jitter, 90):.3f}")
    print(f"  médiane 3 frames: médiane {np.median(jitter_smoothed):.3f} frette, p90 {np.percentile(jitter_smoothed, 90):.3f}")

    frets = np.array([v[1] for v in drift.values()])
    print("\ndistribution des positions estimées :")
    print(f"  min {frets.min():.2f}  p05 {np.percentile(frets, 5):.2f}  médiane {np.median(frets):.2f} "
          f" p95 {np.percentile(frets, 95):.2f}  max {frets.max():.2f}")
    values, counts = np.unique(np.round(frets), return_counts=True)
    top = sorted(zip(counts, values), reverse=True)[:8]
    print("  frettes entières les plus fréquentes : " + ", ".join(f"{int(v)} ({c} frames)" for c, v in top))
    for key, value in fret_clustering(frets).items():
        print(f"  {key}: {value}")

    frames = len(compensated["observations"])
    with_position = len(drift)
    print(f"\nframes traitées {frames}, avec position {with_position} ({100.0 * with_position / frames:.1f} %)")

    if args.plot:
        import matplotlib

        matplotlib.use("Agg")
        import matplotlib.pyplot as plt

        fig, axes = plt.subplots(2, 1, figsize=(11, 6), sharex=True, height_ratios=[3, 1])
        for key, label, colour in ((fixed, "quadrilatère fixe", "#999999"), (drift, "dérive compensée", "#cc0000")):
            ordered = sorted(key.values())
            axes[0].plot([t for t, _ in ordered], [f for _, f in ordered], ".", markersize=2, label=label, color=colour)
        axes[0].set_ylabel("frette estimée (0 = sillet)")
        axes[0].invert_yaxis()
        axes[0].legend(loc="lower left", fontsize=8)
        axes[0].set_title("Position de main gauche estimée, Thu Le / Porro")
        axes[0].grid(alpha=0.3)
        axes[1].plot([o["time_s"] for o in compensated["observations"]],
                     [o.get("drift_px", 0.0) for o in compensated["observations"]],
                     ".", markersize=2, color="#0066cc")
        axes[1].set_ylabel("dérive (px)")
        axes[1].set_xlabel("temps (s)")
        axes[1].grid(alpha=0.3)
        fig.tight_layout()
        fig.savefig(args.plot, dpi=110)
        print(f"écrit: {args.plot}")


if __name__ == "__main__":
    main()
