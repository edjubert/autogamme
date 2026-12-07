"""Chiffres de la v2 : calibration, recalage, bruit, fenêtres stables, écarts entre variantes.

    .venv/bin/python analyze.py --observations out/observations.json \
        --variants off=out/observations-off.json v1_affine=out/observations-v1-affine.json \
                   v2_affine=out/observations-v2-affine.json segment=out/observations-segment.json \
        --calibration calibration.json --registration out/registration.json \
        --plot position-timeline.png

Tout sort sur stdout, destiné au README. Les écarts entre variantes isolent deux
effets : le passage de la calibration v1 à la v2 (à recalage identique) et le
passage de la similarité par frame à l'homographie par frame (à calibration
identique).
"""

from __future__ import annotations

import argparse
import json

import numpy as np

import neck


def load(path: str) -> dict:
    with open(path, encoding="utf-8") as fh:
        return json.load(fh)


def fret_series(payload: dict) -> dict[int, tuple[float, float]]:
    """frame_index -> (temps, frette estimée)."""
    return {
        o["frame_index"]: (o["time_s"], o["position"]["fret"])
        for o in payload["observations"]
        if "position" in o
    }


def jitter(series: dict[int, tuple[float, float]]) -> dict:
    ordered = sorted(series.items(), key=lambda item: item[1][0])
    frets = np.array([value[1] for _, value in ordered])
    if len(frets) < 3:
        return {}
    deltas = np.abs(np.diff(frets))
    smoothed = np.array([np.median(frets[max(0, i - 1) : i + 2]) for i in range(len(frets))])
    return {
        "frames": len(frets),
        "raw_median": round(float(np.median(deltas)), 3),
        "raw_p90": round(float(np.percentile(deltas, 90)), 3),
        "smoothed3_median": round(float(np.median(np.abs(np.diff(smoothed)))), 3),
        "smoothed3_p90": round(float(np.percentile(np.abs(np.diff(smoothed)), 90)), 3),
    }


def delta_against(series: dict, reference: dict) -> dict | None:
    common = sorted(set(series) & set(reference))
    if not common:
        return None
    deltas = np.array([abs(series[k][1] - reference[k][1]) for k in common])
    return {
        "frames": len(common),
        "median": round(float(np.median(deltas)), 3),
        "p90": round(float(np.percentile(deltas, 90)), 3),
        "max": round(float(deltas.max()), 3),
    }


def window_stats(windows: list[dict]) -> dict:
    if not windows:
        return {}
    durations = np.array([w["duration_s"] for w in windows])
    mads = np.array([w["fret_mad"] for w in windows])
    supports = np.array([w["support"] for w in windows])
    return {
        "count": len(windows),
        "duration_median_s": round(float(np.median(durations)), 2),
        "duration_min_s": round(float(durations.min()), 2),
        "duration_max_s": round(float(durations.max()), 2),
        "duration_total_s": round(float(durations.sum()), 1),
        "support_median": int(np.median(supports)),
        "mad_median": round(float(np.median(mads)), 3),
        "mad_p90": round(float(np.percentile(mads, 90)), 3),
        "share_mad_under_half_fret": round(float(np.mean(mads < 0.5)), 3),
        "share_mad_under_one_fret": round(float(np.mean(mads < 1.0)), 3),
    }


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--observations", default="out/observations.json")
    parser.add_argument("--variants", nargs="*", default=[], help="nom=chemin, comparés à --observations")
    parser.add_argument("--calibration", default="calibration.json")
    parser.add_argument("--registration", default="out/registration.json")
    parser.add_argument("--plot", default=None)
    args = parser.parse_args()

    shipped = load(args.observations)
    calibration = load(args.calibration)
    series = fret_series(shipped)

    print("== calibration ==")
    model = calibration["fret_model"]
    for name, anchor in calibration["anchors"].items():
        print(f"  ancre {name:13s}: u_strip {anchor['u_strip']:+.4f}  (±{anchor['uncertainty_px']} px de lecture)")
    print(f"  frettes détectées: {model['frets_detected']}, retenues {model['wires_inliers']}, "
          f"rejetées {model['wires_rejected_fret_labels']}")
    print(f"  RMS u_real {model['rms_residual_u']:.5f}, résidu image {model['residual_px_mean']:.2f} px "
          f"moyen, {model['residual_px_max']:.2f} px max")
    print(f"  modèle libre (sans ancre de frette 12) plaçait la jonction à la frette "
          f"{model['free_fit_fret12_on_joint']:.2f}")
    for control in calibration.get("control_points", []):
        if "fret_observed" in control:
            print(f"  contrôle {control['name']:11s}: frette {control['fret_observed']:.2f} "
                  f"vs {control['expect']['fret']:.1f} -> erreur {control['fret_error']:+.2f} frette")
        else:
            print(f"  contrôle {control['name']:11s}: défaut d'échelle "
                  f"{[round(100 * v, 1) for v in control['scale_error_relative']]} %, "
                  f"soit {control['fret_error']} frette(s) à la frette 12")

    registration_summary = load(args.registration) if args.registration else None
    if registration_summary:
        print("\n== recalage, résidu mesuré sur les frettes ==")
        print(f"  {'mode':16s} {'médian':>8s} {'p90':>8s} {'max':>8s} {'<1px':>6s} {'replis':>6s}")
        for row in registration_summary["results"]:
            label = f"{row['mode']}/{row['model']}"
            print(f"  {label:16s} {row['residual_px_median']:8.2f} {row['residual_px_p90']:8.2f} "
                  f"{row['residual_px_max']:8.2f} {row['share_under_1px']:6.2f} {row['fallback_frames']:6d}")

    summary = shipped["summary"]
    print("\n== détection ==")
    print(f"  frames {summary['frames']}, au moins une main {100 * summary['detection_rate_any_hand']:.1f} %, "
          f"deux mains {100 * summary['detection_rate_two_hands']:.1f} %, "
          f"main fretée exploitable {100 * summary['plausible_fretting_hand_rate']:.1f} %")

    stats = jitter(series)
    print("\n== bruit frame à frame (3 fps) ==")
    for key, value in stats.items():
        print(f"  {key}: {value}")

    windows = shipped.get("windows", [])
    print("\n== fenêtres de position stable ==")
    for key, value in window_stats(windows).items():
        print(f"  {key}: {value}")

    if args.variants:
        print("\n== écarts de position entre variantes (frames communes) ==")
        for variant in args.variants:
            name, _, path = variant.partition("=")
            other = fret_series(load(path))
            delta = delta_against(other, series)
            if delta:
                print(f"  {name:10s} vs livré: médiane {delta['median']:.2f} frette, "
                      f"p90 {delta['p90']:.2f}, max {delta['max']:.2f} (n={delta['frames']})")
                for low, high, label in ((0.0, 4.0, "frettes < 4"), (4.0, 8.0, "frettes 4-8"),
                                         (8.0, 20.0, "frettes > 8")):
                    subset = [k for k in set(other) & set(series) if low <= series[k][1] < high]
                    if len(subset) >= 10:
                        values = np.array([abs(other[k][1] - series[k][1]) for k in subset])
                        print(f"      {label:12s} médiane {np.median(values):.2f} "
                              f"max {values.max():.2f} (n={len(values)})")

    frets = np.array([value[1] for value in series.values()])
    print("\n== distribution des positions ==")
    print(f"  min {frets.min():.2f}  p05 {np.percentile(frets, 5):.2f}  médiane {np.median(frets):.2f}  "
          f"p95 {np.percentile(frets, 95):.2f}  max {frets.max():.2f}")
    fractional = frets - np.round(frets)
    print(f"  part à moins de 0,3 frette d'une frette entière: {np.mean(np.abs(fractional) < 0.3):.3f}")
    values, counts = np.unique(np.round(frets), return_counts=True)
    top = sorted(zip(counts, values), reverse=True)[:6]
    print("  frettes entières les plus fréquentes: " + ", ".join(f"{int(v)} ({c})" for c, v in top))

    if windows:
        print("\n== fenêtres (5 premières et la plus dispersée) ==")
        for window in windows[:5]:
            print(f"  {window['start_s']:6.2f}-{window['end_s']:6.2f} s  frette {window['fret_median']:5.2f} "
                  f"± {window['fret_mad']:.2f}  support {window['support']:2d}  conf {window['confidence_mean']:.2f}")
        worst = max(windows, key=lambda w: w["fret_mad"])
        print(f"  la plus dispersée: {worst['start_s']:.2f}-{worst['end_s']:.2f} s  "
              f"frette {worst['fret_median']:.2f} ± {worst['fret_mad']:.2f}  support {worst['support']}")

    if args.plot:
        import matplotlib

        matplotlib.use("Agg")
        import matplotlib.pyplot as plt

        fig, axes = plt.subplots(2, 1, figsize=(11, 6), sharex=True, height_ratios=[3, 1])
        for variant in args.variants:
            name, _, path = variant.partition("=")
            if name == "off":
                ordered = sorted(fret_series(load(path)).values())
                axes[0].plot([t for t, _ in ordered], [f for _, f in ordered], ".", markersize=2,
                             color="#999999", label="quadrilatère figé")
        ordered = sorted(series.values())
        axes[0].plot([t for t, _ in ordered], [f for _, f in ordered], ".", markersize=2,
                     color="#cc0000", label="recalage par frame, homographie")
        for window in windows:
            axes[0].hlines(window["fret_median"], window["start_s"], window["end_s"],
                           color="#0066cc", linewidth=2, alpha=0.7)
        axes[0].set_ylabel("frette estimée (0 = sillet)")
        axes[0].invert_yaxis()
        axes[0].legend(loc="lower left", fontsize=8)
        axes[0].set_title("Position de main gauche estimée, Thu Le / Porro (v2)")
        axes[0].grid(alpha=0.3)
        axes[1].plot([o["time_s"] for o in shipped["observations"]],
                     [o.get("drift_px", 0.0) for o in shipped["observations"]],
                     ".", markersize=2, color="#0066cc")
        axes[1].set_ylabel("dérive estimée (px)")
        axes[1].set_xlabel("temps (s)")
        axes[1].grid(alpha=0.3)
        fig.tight_layout()
        fig.savefig(args.plot, dpi=110)
        print(f"\nécrit: {args.plot}")


if __name__ == "__main__":
    main()
