"""Construit le livrable `observations_porro.json`, prêt pour l'optimiseur de doigté.

    .venv/bin/python build_deliverable.py \
        --observations out/observations.json --calibration calibration.json \
        --registration out/registration.json --out observations_porro.json

Le fichier est volontairement petit : pas d'image, pas de vidéo, pas de bloc
d'audit par main. Il garde le format documenté (`observations` par frame,
`windows` agrégées) et y ajoute les métadonnées de calibration qui disent à quoi
la numérotation des frettes est accrochée et quelle incertitude l'accompagne.
"""

from __future__ import annotations

import argparse
import json
from pathlib import Path

import numpy as np


def load(path: str) -> dict:
    with open(path, encoding="utf-8") as fh:
        return json.load(fh)


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--observations", default="out/observations.json")
    parser.add_argument("--calibration", default="calibration.json")
    parser.add_argument("--registration", default="out/registration.json")
    parser.add_argument("--out", default="observations_porro.json")
    parser.add_argument("--min-confidence", type=float, default=0.5)
    args = parser.parse_args()

    observations = load(args.observations)
    calibration = load(args.calibration)
    registration = load(args.registration)

    chosen = next(
        row for row in registration["results"]
        if row["mode"] == observations["source"]["drift_mode"]
        and row["model"] == observations["source"]["drift_model"]
    )
    fixed = next(row for row in registration["results"] if row["mode"] == "off")

    compact = [
        {
            "time_s": o["time_s"],
            "frame_index": o["frame_index"],
            "position": {"fret": o["position"]["fret"]},
            "confidence": o["confidence"],
        }
        for o in observations["observations"]
        if "position" in o and o["confidence"] >= args.min_confidence
    ]

    model = calibration["fret_model"]
    payload = {
        "schema": "auto-sheet/hand-position-observations/2",
        "purpose": "contraintes de position de main gauche pour l'optimiseur de doigté, pas une transcription",
        "source": {
            "video": calibration["source_video"],
            "reference_frame": calibration["reference_frame"],
            "reference_timestamp_s": calibration["reference_timestamp_s"],
            "frame_size": calibration["reference_size"],
            "sampling_fps": observations["source"]["sampling_fps"],
            "hand_model": observations["source"]["hand_model"],
            "drift": {
                "mode": observations["source"]["drift_mode"],
                "model": observations["source"]["drift_model"],
                "segment_seconds": observations["source"]["segment_seconds"],
            },
        },
        "calibration": {
            "law": model["law"],
            "constraint": model["constraint"],
            "projectivity_abc": model["projectivity_abc"],
            "anchors": calibration["anchors"],
            "wires": {
                "frets_detected": model["frets_detected"],
                "inliers": model["wires_inliers"],
                "rejected_fret_labels": model["wires_rejected_fret_labels"],
                "rms_residual_u": model["rms_residual_u"],
                "residual_px_mean": model["residual_px_mean"],
                "residual_px_max": model["residual_px_max"],
            },
            "free_fit_fret12_on_joint": model["free_fit_fret12_on_joint"],
            "control_points": calibration["control_points"],
            "absolute_error_fret": {
                "reading_repeatability": 0.15,
                "scale_check_range": [0.16, 0.77],
                "joint_convention": 1.0,
                "summary": (
                    "±0,15 frette de répétabilité sur les lectures de jonction, 0,2 à 0,8 "
                    "frette sur le contrôle d'échelle au chevalet, ±1 frette si l'instrument "
                    "n'était pas joint à la frette 12"
                ),
            },
        },
        "registration": {
            "mode": chosen["mode"],
            "model": chosen["model"],
            "residual_px_median": chosen["residual_px_median"],
            "residual_px_p90": chosen["residual_px_p90"],
            "fixed_quad_residual_px_median": fixed["residual_px_median"],
            "drift_px_median": chosen["drift_px_median"],
            "drift_px_max": chosen["drift_px_max"],
        },
        "estimator": {
            "position": "bout de l'index (landmark 8), converti en frette décimale, 0 = sillet",
            "hand_selection": "géométrique (landmarks sur le manche), pas l'étiquette gauche/droite de MediaPipe",
            "gates": observations["summary"]["gate"],
            "window_method": observations["window_method"],
        },
        "summary": {
            "frames": observations["summary"]["frames"],
            "observations": len(compact),
            "detection_rate_any_hand": observations["summary"]["detection_rate_any_hand"],
            "plausible_fretting_hand_rate": observations["summary"]["plausible_fretting_hand_rate"],
            "frame_to_frame_abs_delta_median_fret": observations["summary"]["frame_to_frame_abs_delta_median"],
            "frame_to_frame_abs_delta_p90_fret": observations["summary"]["frame_to_frame_abs_delta_p95"],
            "positions": {
                "median_fret": round(float(np.median([o["position"]["fret"] for o in compact])), 3),
                "min_fret": round(float(np.min([o["position"]["fret"] for o in compact])), 3),
                "max_fret": round(float(np.max([o["position"]["fret"] for o in compact])), 3),
            },
            "windows": len(observations["windows"]),
        },
        "windows": observations["windows"],
        "observations": compact,
    }

    text = json.dumps(payload, indent=1, ensure_ascii=False)
    Path(args.out).write_text(text + "\n", encoding="utf-8")
    print(f"écrit: {args.out} ({len(text) / 1024:.0f} Ko, {len(compact)} observations, "
          f"{len(observations['windows'])} fenêtres)")


if __name__ == "__main__":
    main()
