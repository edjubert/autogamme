"""Calibration du manche v2 : sillet et frette 12 comme ancres, points de contrôle.

    .venv/bin/python calibrate_neck.py --frame frames/frame-000358.jpg --timestamp 119.0 \
        --coarse coarse_quad.json --anchors anchors.json \
        --out calibration.json --overlay preview/calib-overlay.png

Deux différences avec la v1 :

- l'ajustement est contraint par deux ancres lues à la main, le sillet
  (`u_real = 0`) et la jonction corps/manche, frette 12 d'une classique
  (`u_real = 1`). Il ne reste qu'un paramètre libre, calé sur les frettes
  détectées ;
- les points de contrôle (`anchors.json`) ne participent pas à l'ajustement. Ils
  mesurent l'erreur qui reste, en frettes, et séparent l'erreur de lecture de
  l'erreur de modèle. C'est ce qui donne l'incertitude absolue annoncée.

La jonction et le chevalet sont lus sur d'autres frames que la référence : elles
sont recalées à la volée (DriftCompensator, mode `frame`), donc tous les points
vivent dans le même repère `u_strip`.
"""

from __future__ import annotations

import argparse
import json
from pathlib import Path

import cv2
import numpy as np

import fret_detect
import neck
from registration import DriftCompensator, wire_alignment

class FrameRegistry:
    """Projette un point d'une frame quelconque dans le repère u_strip de la référence."""

    def __init__(self, reference_path: str, quad: dict):
        self.compensator = DriftCompensator(reference_path, quad, mode="frame", model="affine")
        self.quad = quad
        self._cache: dict[str, tuple[dict, float, int]] = {}

    def quad_for(self, frame_path: str) -> tuple[dict, float, int]:
        if frame_path not in self._cache:
            gray = cv2.imread(frame_path, cv2.IMREAD_GRAYSCALE)
            if gray is None:
                raise SystemExit(f"frame illisible: {frame_path}")
            result = self.compensator.register(0, gray)
            self._cache[frame_path] = (result.quad, result.shift_px, result.inliers)
        return self._cache[frame_path]

    def u_strip(self, frame_path: str, points_px) -> np.ndarray:
        quad, _, _ = self.quad_for(frame_path)
        homography = neck.homography_from_quad(quad)
        return neck.project(homography, points_px)[:, 0]


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--frame", required=True, help="frame de référence de la calibration")
    parser.add_argument("--timestamp", type=float, help="horodatage de cette frame dans la vidéo")
    parser.add_argument("--coarse", required=True, help="quadrilatère grossier (JSON)")
    parser.add_argument("--anchors", required=True, help="ancres et points de contrôle (JSON)")
    parser.add_argument("--out", required=True, help="calibration.json à écrire")
    parser.add_argument("--overlay", help="image de contrôle avec les frettes prédites")
    parser.add_argument("--min-distance", type=int, default=12)
    parser.add_argument("--rel-threshold", type=float, default=0.25)
    parser.add_argument(
        "--outlier-fret",
        type=float,
        default=0.2,
        help="écart au-delà duquel un pic détecté n'est pas une frette (en frette)",
    )
    args = parser.parse_args()

    frame = cv2.imread(args.frame)
    if frame is None:
        raise SystemExit(f"frame illisible: {args.frame}")
    with open(args.coarse, encoding="utf-8") as fh:
        quad = {k: tuple(v) for k, v in json.load(fh)["quad"].items()}
    with open(args.anchors, encoding="utf-8") as fh:
        anchors = json.load(fh)
    frame_registry = FrameRegistry(args.frame, quad)

    # 1. frettes détectées dans la bande redressée de la frame de référence
    strip = neck.rectified_strip(frame, quad, fret_detect.STRIP_W, fret_detect.STRIP_H)
    peaks_px = fret_detect.find_peaks(
        fret_detect.column_profile(strip), args.min_distance, args.rel_threshold
    )
    peaks_u = peaks_px / (fret_detect.STRIP_W - 1)
    print(f"frettes détectées: {len(peaks_u)}")
    print("u_strip :", np.round(peaks_u, 4).tolist())
    if len(peaks_u) < 6:
        raise SystemExit("trop peu de frettes détectées")

    # 2. ancres dans le repère u_strip
    nut = anchors["anchors"]["nut_fret0"]
    joint = anchors["anchors"]["joint_fret12"]
    u_nut = float(np.mean(frame_registry.u_strip(nut["frame"], nut["points_px"])))
    u_joint = float(np.mean(frame_registry.u_strip(joint["frame"], joint["points_px"])))
    print(f"ancre sillet  : u_strip = {u_nut:+.4f}")
    print(f"ancre frette 12: u_strip = {u_joint:+.4f}")

    # 3. ajustement contraint par les deux ancres
    fitted = fret_detect.fit_anchored(peaks_u, u_nut, u_joint, fret_offset=1, outlier_fret=args.outlier_fret)
    abc = fitted["abc"]
    print(f"projectivité ajustée: a={abc[0]:.4f} b={abc[1]:+.5f} c={abc[2]:+.5f}")
    print(f"RMS en u_real sur les frettes: {fitted['rms_u']:.5f}")
    inlier_mask = fitted["inlier_mask"]
    print(f"frettes assignées: {fitted['frets_assigned'].astype(int).tolist()}")
    print(f"pics retenus: {fitted['inliers']}/{len(peaks_u)}")
    for index, fret in enumerate(fitted["frets_assigned"]):
        if not inlier_mask[index]:
            print(f"  pic rejeté: u_strip={peaks_u[index]:.4f} (aurait été la frette {int(fret)}, "
                  f"écart {fitted['fret_residuals'][index]:+.2f} frette)")

    # 4. résidu image des frettes détectées, sur les seuls pics retenus
    inverse = np.linalg.inv(neck.homography_from_quad(quad))
    residuals_px = []
    for index, fret in enumerate(fitted["frets_assigned"]):
        if not inlier_mask[index]:
            continue
        u_strip_model = fret_detect.u_strip_from_real(neck.fret_to_u(fret), abc)
        model_point = neck.project(inverse, [[u_strip_model, 0.5]])[0]
        observed_point = neck.project(inverse, [[float(peaks_u[index]), 0.5]])[0]
        residuals_px.append(float(np.linalg.norm(model_point - observed_point)))
    residuals_px = np.array(residuals_px)
    print(f"résidu image sur les pics retenus: moyenne {residuals_px.mean():.2f} px, max {residuals_px.max():.2f} px")

    # 5. modèle libre v1, pour mesurer le déplacement apporté par l'ancre de frette 12
    abc_free, rms_free = fret_detect.fit_unconstrained(peaks_u, 1)
    fret12_free = float(neck.u_to_fret(neck.strip_to_real(np.array([u_joint]), abc_free))[0])
    print(f"modèle libre (v1): frette 12 prédite sur la jonction = {fret12_free:.2f} "
          f"(écart {-12.0 + fret12_free:+.2f} frette), RMS {rms_free:.5f}")

    # 6. points de contrôle
    controls = []
    for control in anchors.get("control_points", []):
        u_strip_values = frame_registry.u_strip(control["frame"], control["points_px"])
        u_real_values = neck.strip_to_real(u_strip_values, abc)
        expect = control["expect"]
        entry = {
            "name": control["name"],
            "frame": control["frame"],
            "points_px": control["points_px"],
            "uncertainty_px": control.get("uncertainty_px"),
            "how": control.get("how"),
            "u_real_observed": [round(float(v), 4) for v in np.atleast_1d(u_real_values)],
            "expect": expect,
        }
        if "fret" in expect:
            observed_fret = float(neck.u_to_fret(np.atleast_1d(u_real_values)[0]))
            error_fret = observed_fret - expect["fret"]
            entry["fret_observed"] = round(observed_fret, 3)
            entry["fret_error"] = round(error_fret, 3)
            print(f"contrôle {control['name']:12s}: frette prédite {observed_fret:6.2f} "
                  f"vs {expect['fret']:.1f} attendue -> erreur {error_fret:+.2f} frette")
        else:
            observed = np.atleast_1d(u_real_values)
            error_u = observed - expect["u_real"]
            # Le chevalet est à un diapason du sillet, donc u_real = 2. Un écart
            # d_u à cet endroit vaut un défaut d'échelle relatif de d_u / 2.
            # Une échelle fausse de eps place la frette 12 (moitié du diapason)
            # à eps/2 en relatif, soit eps/2 / (ln2/12 * 0.5) frettes, ce qui
            # donne 17.3 * eps, donc 8.66 * d_u.
            scale_error = error_u / 2.0
            error_fret = scale_error * 17.32
            entry["fret_equivalent"] = 12.0
            entry["u_real_error"] = [round(float(v), 4) for v in error_u]
            entry["scale_error_relative"] = [round(float(v), 4) for v in scale_error]
            entry["fret_error"] = [round(float(v), 3) for v in error_fret]
            print(f"contrôle {control['name']:12s}: u_real {np.round(observed, 3).tolist()} "
                  f"vs {expect['u_real']:.1f} attendu -> défaut d'échelle "
                  f"{(100 * scale_error).round(1).tolist()} %, soit {np.round(error_fret, 2).tolist()} "
                  f"frette(s) à la frette 12")
        controls.append(entry)

    # 7. écriture
    calibration = {
        "source_video": "https://www.youtube.com/watch?v=S3GhCOWuHjY (Thu Le, Porro), 1920x1080, 25 fps",
        "schema_version": 2,
        "reference_frame": args.frame,
        "reference_timestamp_s": args.timestamp,
        "reference_size": [int(frame.shape[1]), int(frame.shape[0])],
        "quad": {k: [float(c) for c in quad[k]] for k in neck.QUAD_KEYS},
        "anchors": {
            "nut_fret0": {"u_strip": round(u_nut, 5), **{k: nut[k] for k in ("frame", "points_px", "uncertainty_px", "how")}},
            "joint_fret12": {"u_strip": round(u_joint, 5), **{k: joint[k] for k in ("frame", "points_px", "uncertainty_px", "how")}},
        },
        "fret_model": {
            "law": "u_real = 2 * (1 - 2^(-n/12)), u_real = 1.0 sur la frette 12, 2.0 au chevalet",
            "projectivity_abc": [round(float(v), 6) for v in abc],
            "constraint": "sillet (u_real = 0) et jonction corps/manche (u_real = 1, frette 12)",
            "fret_offset": 1,
            "frets_detected": [int(fitted["frets_assigned"][0]), int(fitted["frets_assigned"][-1])],
            "wires_inliers": fitted["inliers"],
            "wires_rejected_fret_labels": fitted["outliers"],
            "outlier_threshold_fret": args.outlier_fret,
            "rms_residual_u": fitted["rms_u"],
            "residual_px_mean": float(residuals_px.mean()),
            "residual_px_max": float(residuals_px.max()),
            "free_fit_fret12_on_joint": round(fret12_free, 3),
            "free_fit_rms_u": rms_free,
        },
        "control_points": controls,
    }
    Path(args.out).write_text(json.dumps(calibration, indent=2) + "\n", encoding="utf-8")
    print(f"écrit: {args.out}")

    # 8. contrôle du recalage lui-même, sur la frame de référence
    alignment = wire_alignment(frame, quad, abc, tolerance_fret=0.2)
    if alignment:
        print(f"contrôle indépendant sur la frame de référence: {alignment['wires']} frettes, "
              f"{alignment['residual_fret_mean']:.3f} frette ({alignment['residual_px_mean']:.2f} px)")

    if args.overlay:
        canvas = frame.copy()
        for fret in range(0, 20):
            u_strip = fret_detect.u_strip_from_real(neck.fret_to_u(fret), abc)
            if not np.isfinite(u_strip) or not (-0.05 <= u_strip <= 1.05):
                continue
            p1 = neck.project(inverse, [[u_strip, 0.0]])[0]
            p2 = neck.project(inverse, [[u_strip, 1.0]])[0]
            colour = (0, 0, 255) if fret % 12 == 0 else (0, 255, 0)
            cv2.line(canvas, tuple(np.int32(p1)), tuple(np.int32(p2)), colour, 1, cv2.LINE_AA)
            middle = (p1 + p2) / 2
            cv2.putText(canvas, str(fret), tuple(np.int32(middle)), cv2.FONT_HERSHEY_SIMPLEX, 0.35, colour, 1)
        source = np.array([quad[k] for k in neck.QUAD_KEYS], dtype=np.int32)
        cv2.polylines(canvas, [source], True, (255, 0, 255), 1)
        # points d'ancrage et de contrôle, ramenés dans la frame de référence
        for a in anchors["anchors"].values():
            for point in a["points_px"]:
                cv2.drawMarker(canvas, tuple(np.int32(point)), (255, 0, 0), cv2.MARKER_CROSS, 12, 1)
        cv2.imwrite(args.overlay, canvas)
        print(f"écrit: {args.overlay}")


if __name__ == "__main__":
    main()
