"""Résidu de recalage du repère, mode par mode, mesuré sur les frettes.

    .venv/bin/python measure_registration.py --calibration calibration.json \
        --frames frames --out out/registration.json [--every 10]

Pour chaque mode de compensation de dérive (`off`, `frame`, `segment`) et chaque
modèle (`affine`, `homography`), on recale une frame, on redresse le manche avec
le quadrilatère obtenu et on mesure l'écart entre les frettes détectées et les
frettes prédites par la calibration. C'est la seule mesure qui dise si le repère
suit vraiment la touche, indépendamment de la qualité de l'appariement ORB.

Le résidu est donné en pixels et en frettes, plus la part de frames où il reste
sous 1 px et sous 2 px.
"""

from __future__ import annotations

import argparse
import json
import time
from pathlib import Path

import cv2
import numpy as np

import neck
import registration


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--calibration", default="calibration.json")
    parser.add_argument("--frames", default="frames")
    parser.add_argument("--out", default="out/registration.json")
    parser.add_argument("--every", type=int, default=10, help="une frame sur N")
    parser.add_argument("--start", type=float, default=13.0)
    parser.add_argument("--end", type=float, default=120.0)
    parser.add_argument("--segment-seconds", type=float, default=10.0)
    args = parser.parse_args()

    calibration = neck.load_calibration(args.calibration)
    neck_frame = neck.NeckFrame.from_calibration(calibration)
    abc = neck_frame.abc

    frames_dir = Path(args.frames)
    timestamps = [float(line) for line in (frames_dir / "timestamps.txt").read_text().split()]
    frame_paths = sorted(frames_dir.glob("frame-*.jpg"))
    selected = [
        index
        for index, time_s in enumerate(timestamps)
        if args.start <= time_s <= args.end and index % args.every == 0
    ]
    print(f"frames échantillonnées: {len(selected)}")

    results = []
    for mode, model in (("off", "affine"), ("frame", "affine"), ("segment", "affine"),
                        ("frame", "homography"), ("segment", "homography")):
        compensator = registration.DriftCompensator(
            calibration["reference_frame"],
            neck_frame.quad,
            mode=mode,
            segment_seconds=args.segment_seconds,
            model=model,
        )
        compensator.prepare([str(path) for path in frame_paths], timestamps)
        gray_cache: dict[int, np.ndarray] = {}
        residuals_px = []
        residuals_fret = []
        shifts = []
        fallbacks = 0
        started = time.time()
        for index in selected:
            frame = cv2.imread(str(frame_paths[index]))
            if frame is None:
                continue
            result = compensator.register(index, cv2.cvtColor(frame, cv2.COLOR_BGR2GRAY), gray_cache)
            fallbacks += int(result.fallback)
            shifts.append(result.shift_px)
            alignment = registration.wire_alignment(frame, result.quad, abc)
            if alignment is None:
                continue
            residuals_px.append(alignment["residual_px_mean"])
            residuals_fret.append(alignment["residual_fret_mean"])
        elapsed = time.time() - started
        residuals_px = np.array(residuals_px)
        entry = {
            "mode": mode,
            "model": model,
            "frames_sampled": len(selected),
            "frames_measured": int(len(residuals_px)),
            "residual_px_median": round(float(np.median(residuals_px)), 2) if len(residuals_px) else None,
            "residual_px_mean": round(float(np.mean(residuals_px)), 2) if len(residuals_px) else None,
            "residual_px_p90": round(float(np.percentile(residuals_px, 90)), 2) if len(residuals_px) else None,
            "residual_px_max": round(float(np.max(residuals_px)), 2) if len(residuals_px) else None,
            "residual_fret_median": round(float(np.median(residuals_fret)), 3) if len(residuals_fret) else None,
            "share_under_1px": round(float(np.mean(residuals_px < 1.0)), 3) if len(residuals_px) else None,
            "share_under_2px": round(float(np.mean(residuals_px < 2.0)), 3) if len(residuals_px) else None,
            "drift_px_median": round(float(np.median(shifts)), 1) if shifts else None,
            "drift_px_max": round(float(np.max(shifts)), 1) if shifts else None,
            "fallback_frames": fallbacks,
            "seconds": round(elapsed, 1),
        }
        results.append(entry)
        print(f"{mode:8s}/{model:11s} résidu {entry['residual_px_median']} px médian, "
              f"{entry['residual_px_p90']} px p90, {entry['frames_measured']}/{entry['frames_sampled']} mesurables, "
              f"replis {fallbacks}, {elapsed:.0f} s")

    payload = {
        "reference_frame": calibration["reference_frame"],
        "sampling": {"every": args.every, "start_s": args.start, "end_s": args.end},
        "metric": "écart moyen entre frettes détectées et frettes prédites, après recalage",
        "results": results,
    }
    Path(args.out).parent.mkdir(parents=True, exist_ok=True)
    Path(args.out).write_text(json.dumps(payload, indent=2) + "\n", encoding="utf-8")
    print(f"écrit: {args.out}")


if __name__ == "__main__":
    main()
