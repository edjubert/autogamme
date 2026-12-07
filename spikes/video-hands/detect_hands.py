"""Détection des mains et projection de la main gauche sur l'axe des frettes.

    .venv/bin/python detect_hands.py --calibration calibration.json \
        --frames frames --out out/observations.json [--drift-compensate] [--overlay-dir out/qc]

Sortie : un JSON d'observations (temps, position estimée le long du manche,
confiance) plus un résumé chiffré sur stdout. Aucune transcription, uniquement
des contraintes de position de main.

Choix de la main fretée
-----------------------
MediaPipe renvoie jusqu'à deux mains par frame et une étiquette gauche/droite
qui dépend du miroir de la prise de vue. On ne s'appuie donc pas sur l'étiquette :
la main retenue est celle dont le centre est le plus proche de l'axe du manche
dans l'espace redressé (|v - 0.5| minimal), avec une pénalité quand le centre
tombe hors de l'emprise du manche. Les deux candidates restent dans la sortie
pour permettre l'audit frame par frame.
"""

from __future__ import annotations

import argparse
import json
import math
from dataclasses import dataclass
from pathlib import Path

import cv2
import mediapipe as mp
import numpy as np
from mediapipe.tasks.python import BaseOptions, vision

import neck

# Indices MediaPipe des bouts de doigts et du centre de paume.
INDEX_TIP = 8
FINGERTIPS = (8, 12, 16, 20)
INDEX_MIDDLE = (8, 12)

# Filtre de plausibilité, en coordonnées du manche (u = 0 au sillet, v = 0 et 1
# sur les deux bords). Le bout de l'index dépasse souvent d'un bord du manche
# (le doigt enveloppe la touche), d'où une tolérance plus large pour lui que
# pour le centre de la main. Calibré à vue sur cette vidéo : la main qui pince
# tombe à v < -1 et n'a aucun landmark sur le manche.
GATE = {
    "u_min": -0.05,
    "u_max": 1.35,
    "v_centroid_min": -0.5,
    "v_centroid_max": 1.5,
    "v_tip_min": -1.0,
    "v_tip_max": 2.0,
    "on_neck_min": 0.25,
}


def build_landmarker(model_path: str, mode: str, num_hands: int = 2, detection_confidence: float = 0.3):
    options = vision.HandLandmarkerOptions(
        base_options=BaseOptions(model_asset_path=model_path),
        num_hands=num_hands,
        min_hand_detection_confidence=detection_confidence,
        min_hand_presence_confidence=detection_confidence,
        running_mode=vision.RunningMode.VIDEO if mode == "video" else vision.RunningMode.IMAGE,
    )
    return vision.HandLandmarker.create_from_options(options)


def detect(landmarker, frame_bgr: np.ndarray, mode: str, timestamp_ms: int):
    rgb = cv2.cvtColor(frame_bgr, cv2.COLOR_BGR2RGB)
    image = mp.Image(image_format=mp.ImageFormat.SRGB, data=rgb)
    if mode == "video":
        return landmarker.detect_for_video(image, timestamp_ms)
    return landmarker.detect(image)


def landmarks_px(result, index: int, width: int, height: int) -> np.ndarray:
    return np.array([[p.x * width, p.y * height] for p in result.hand_landmarks[index]], dtype=np.float64)


@dataclass
class HandEstimate:
    label: str
    score: float
    centroid_px: tuple[float, float]
    index_fret: float
    centroid_fret: float
    fingertips_fret: float
    index_middle_fret: float
    v: float
    inside: bool
    on_neck: float
    plausible: bool


def estimate_hand(landmarks: np.ndarray, label: str, score: float, neck_frame: neck.NeckFrame) -> HandEstimate:
    centroid = landmarks.mean(axis=0)
    tips = landmarks[list(FINGERTIPS)].mean(axis=0)
    im = landmarks[list(INDEX_MIDDLE)].mean(axis=0)
    index_tip = landmarks[INDEX_TIP]

    u_all, v_all = neck_frame.project_points(landmarks)
    u_c, v_c = neck_frame.project_points([centroid])
    u_t, _ = neck_frame.project_points([tips])
    u_im, _ = neck_frame.project_points([im])
    u_i, v_i = neck_frame.project_points([index_tip])

    # Part des landmarks qui tombent sur le manche élargi : la main fretée en a
    # plusieurs, la main qui pince est au-dessus de la rosace et n'en a aucune.
    on_neck = float(
        np.mean(
            (u_all >= GATE["u_min"])
            & (u_all <= GATE["u_max"])
            & (v_all >= GATE["v_centroid_min"])
            & (v_all <= GATE["v_centroid_max"])
        )
    )
    plausible = bool(
        GATE["u_min"] <= u_i[0] <= GATE["u_max"]
        and GATE["v_tip_min"] <= v_i[0] <= GATE["v_tip_max"]
        and GATE["v_centroid_min"] <= v_c[0] <= GATE["v_centroid_max"]
        and on_neck >= GATE["on_neck_min"]
    )
    return HandEstimate(
        label=label,
        score=float(score),
        centroid_px=(float(centroid[0]), float(centroid[1])),
        index_fret=float(neck_frame.fret(u_i[0])),
        centroid_fret=float(neck_frame.fret(u_c[0])),
        fingertips_fret=float(neck_frame.fret(u_t[0])),
        index_middle_fret=float(neck_frame.fret(u_im[0])),
        v=float(v_c[0]),
        inside=bool(np.all(np.isfinite([u_c[0], v_c[0]])) and 0.0 <= v_c[0] <= 1.0 and 0.0 <= u_c[0] <= 1.0),
        on_neck=on_neck,
        plausible=plausible,
    )


def choose_fretting_hand(hands: list[HandEstimate]) -> HandEstimate | None:
    """Main fretée : celle qui pose le plus de landmarks sur le manche.

    Renvoie None plutôt qu'une position douteuse quand aucune main ne passe le
    filtre : une observation manquante est moins coûteuse qu'une frette fausse
    pour l'optimiseur.
    """
    candidates = [hand for hand in hands if hand.plausible]
    if not candidates:
        return None
    return max(candidates, key=lambda hand: (hand.on_neck, -abs(hand.v - 0.5)))


class DriftEstimator:
    """Recale le quadrilatère du manche sur la frame de référence (dérive caméra)."""

    def __init__(self, reference_path: str, quad: dict):
        self.quad = quad
        reference = cv2.imread(reference_path, cv2.IMREAD_GRAYSCALE)
        if reference is None:
            raise SystemExit(f"frame de référence illisible: {reference_path}")
        self.reference = reference
        self.orb = cv2.ORB_create(nfeatures=3000)
        self.matcher = cv2.BFMatcher(cv2.NORM_HAMMING, crossCheck=True)
        self.keypoints, self.descriptors = self.orb.detectAndCompute(reference, None)

    def quad_for(self, frame_gray: np.ndarray) -> tuple[dict, float, int]:
        """Quadrilatère recalé, déplacement médian en px, nombre d'inliers."""
        keypoints, descriptors = self.orb.detectAndCompute(frame_gray, None)
        if descriptors is None or self.descriptors is None:
            return self.quad, 0.0, 0
        matches = self.matcher.match(self.descriptors, descriptors)
        if len(matches) < 8:
            return self.quad, 0.0, len(matches)
        src = np.float32([self.keypoints[m.queryIdx].pt for m in matches]).reshape(-1, 1, 2)
        dst = np.float32([keypoints[m.trainIdx].pt for m in matches]).reshape(-1, 1, 2)
        matrix, inliers = cv2.estimateAffinePartial2D(src, dst, method=cv2.RANSAC, ransacReprojThreshold=3.0)
        if matrix is None or inliers is None:
            return self.quad, 0.0, 0
        n_inliers = int(inliers.sum())
        quad_ref = np.float32([self.quad[k] for k in neck.QUAD_KEYS]).reshape(-1, 1, 2)
        quad_moved = cv2.transform(quad_ref, matrix).reshape(-1, 2)
        shift = float(np.median(np.linalg.norm(quad_moved - quad_ref.reshape(-1, 2), axis=1)))
        moved = {k: tuple(float(v) for v in quad_moved[i]) for i, k in enumerate(neck.QUAD_KEYS)}
        return moved, shift, n_inliers


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--calibration", default="calibration.json")
    parser.add_argument("--frames", default="frames")
    parser.add_argument("--timestamps", default=None, help="défaut: <frames>/timestamps.txt")
    parser.add_argument("--model", default="models/hand_landmarker.task")
    parser.add_argument("--out", default="out/observations.json")
    parser.add_argument("--mode", choices=("video", "image"), default="video")
    parser.add_argument("--drift-compensate", action="store_true")
    parser.add_argument("--overlay-dir", help="écrit des frames annotées pour contrôle visuel")
    parser.add_argument("--overlay-every", type=int, default=30)
    parser.add_argument("--start", type=float, default=0.0, help="temps de début (s)")
    parser.add_argument("--end", type=float, default=1e9, help="temps de fin (s)")
    parser.add_argument("--detection-confidence", type=float, default=0.3)
    args = parser.parse_args()

    calibration = neck.load_calibration(args.calibration)
    static_neck = neck.NeckFrame.from_calibration(calibration)
    drift = DriftEstimator(calibration["reference_frame"], static_neck.quad) if args.drift_compensate else None

    frames_dir = Path(args.frames)
    timestamps_path = Path(args.timestamps) if args.timestamps else frames_dir / "timestamps.txt"
    timestamps = [float(line) for line in timestamps_path.read_text().split()]
    frame_paths = sorted(frames_dir.glob("frame-*.jpg"))
    if not frame_paths:
        raise SystemExit(f"aucune frame dans {frames_dir}")
    if len(frame_paths) != len(timestamps):
        raise SystemExit(f"{len(frame_paths)} frames pour {len(timestamps)} horodatages")

    landmarker = build_landmarker(args.model, args.mode, detection_confidence=args.detection_confidence)
    if args.overlay_dir:
        Path(args.overlay_dir).mkdir(parents=True, exist_ok=True)

    observations: list[dict] = []
    n_frames = 0
    n_hand_any = 0
    n_hand_two = 0
    n_selected = 0
    drift_shifts: list[float] = []

    for index, (path, timestamp) in enumerate(zip(frame_paths, timestamps), start=1):
        if not (args.start <= timestamp <= args.end):
            continue
        frame = cv2.imread(str(path))
        if frame is None:
            continue
        height, width = frame.shape[:2]
        n_frames += 1

        neck_frame = static_neck
        shift_px = 0.0
        n_inliers = 0
        if drift is not None:
            moved_quad, shift_px, n_inliers = drift.quad_for(cv2.cvtColor(frame, cv2.COLOR_BGR2GRAY))
            neck_frame = neck.NeckFrame(quad=moved_quad, abc=static_neck.abc)
            drift_shifts.append(shift_px)

        result = detect(landmarker, frame, args.mode, int(round(timestamp * 1000)))
        hands: list[HandEstimate] = []
        if result.hand_landmarks:
            n_hand_any += 1
            if len(result.hand_landmarks) >= 2:
                n_hand_two += 1
            for hand_index, _ in enumerate(result.hand_landmarks):
                category = result.handedness[hand_index][0]
                points = landmarks_px(result, hand_index, width, height)
                hands.append(estimate_hand(points, category.category_name, float(category.score), neck_frame))

        chosen = choose_fretting_hand(hands)
        observation = {
            "time_s": round(timestamp, 4),
            "frame_index": index,
            "n_hands": len(hands),
            "hands": [
                {
                    "mediapipe_label": h.label,
                    "mediapipe_score": round(h.score, 4),
                    "centroid_px": [round(c, 1) for c in h.centroid_px],
                    "fret_index_tip": round(h.index_fret, 3),
                    "fret_centroid": round(h.centroid_fret, 3),
                    "fret_fingertips": round(h.fingertips_fret, 3),
                    "fret_index_middle": round(h.index_middle_fret, 3),
                    "v": round(h.v, 3),
                    "on_neck": round(h.on_neck, 3),
                    "inside_neck": h.inside,
                    "plausible": h.plausible,
                }
                for h in hands
            ],
        }
        if chosen is not None:
            n_selected += 1
            confidence = float(np.clip(chosen.score * (1.0 if chosen.inside else 0.5), 0.0, 1.0))
            observation["position"] = {
                "fret": round(chosen.index_fret, 3),
                "fret_centroid": round(chosen.centroid_fret, 3),
                "fret_fingertips": round(chosen.fingertips_fret, 3),
                "fret_index_middle": round(chosen.index_middle_fret, 3),
                "u_real": round(neck.fret_to_u(chosen.index_fret), 5),
                "v": round(chosen.v, 3),
                "inside_neck": chosen.inside,
            }
            observation["confidence"] = round(confidence, 4)
        if drift is not None:
            observation["drift_px"] = round(shift_px, 2)
            observation["drift_inliers"] = n_inliers
        observations.append(observation)

        if args.overlay_dir and (index - 1) % args.overlay_every == 0 and chosen is not None:
            write_overlay(frame, neck_frame, hands, chosen, Path(args.overlay_dir) / f"qc-{index:06d}.jpg")

    summary = build_summary(observations, n_frames, n_hand_any, n_hand_two, n_selected, drift_shifts)
    payload = {
        "schema": "auto-sheet/hand-position-observations/1",
        "purpose": "contraintes de position de main gauche pour l'optimiseur de doigté, pas une transcription",
        "source": {
            "video": calibration.get("source_video"),
            "reference_timestamp_s": calibration.get("reference_timestamp_s"),
            "frame_size": calibration.get("reference_size"),
            "sampling_fps": round(1.0 / float(np.median(np.diff(timestamps))) if len(timestamps) > 1 else 0.0, 3),
            "calibration": args.calibration,
            "drift_compensation": bool(args.drift_compensate),
            "hand_model": "mediapipe HandLandmarker (hand_landmarker.task, float16)",
        },
        "summary": summary,
        "observations": observations,
        "windows": windowed_constraints(observations, window_s=1.0),
    }
    Path(args.out).parent.mkdir(parents=True, exist_ok=True)
    Path(args.out).write_text(json.dumps(payload, indent=1) + "\n", encoding="utf-8")

    print(f"frames traitées: {n_frames}")
    print(f"frames avec au moins une main: {n_hand_any} ({100.0 * n_hand_any / max(n_frames, 1):.1f} %)")
    print(f"frames avec deux mains: {n_hand_two}")
    print(f"frames avec une main fretée retenue: {n_selected} ({100.0 * n_selected / max(n_frames, 1):.1f} %)")
    for key, value in summary.items():
        if isinstance(value, (int, float)):
            print(f"  {key}: {value}")
    print(f"écrit: {args.out}")


def write_overlay(frame, neck_frame, hands, chosen, path: Path) -> None:
    canvas = frame.copy()
    quad = np.array([neck_frame.quad[k] for k in neck.QUAD_KEYS], dtype=np.int32)
    cv2.polylines(canvas, [quad], True, (255, 0, 255), 1)
    centre = np.int32(chosen.centroid_px)
    cv2.circle(canvas, tuple(centre), 6, (0, 0, 255), 2)
    cv2.putText(
        canvas,
        f"fret {chosen.index_fret:.2f} v={chosen.v:.2f} conf={chosen.score:.2f}",
        (centre[0] + 10, centre[1] - 10),
        cv2.FONT_HERSHEY_SIMPLEX,
        0.5,
        (0, 0, 255),
        1,
    )
    for hand in hands:
        if hand is chosen:
            continue
        cv2.circle(canvas, tuple(np.int32(hand.centroid_px)), 5, (0, 255, 255), 2)
    cv2.imwrite(str(path), canvas)


def build_summary(observations, n_frames, n_hand_any, n_hand_two, n_selected, drift_shifts) -> dict:
    frets = np.array([o["position"]["fret"] for o in observations if "position" in o], dtype=np.float64)
    fingertips = np.array([o["position"]["fret_fingertips"] for o in observations if "position" in o], dtype=np.float64)
    centroids = np.array([o["position"]["fret_centroid"] for o in observations if "position" in o], dtype=np.float64)
    inside = np.array([o["position"]["inside_neck"] for o in observations if "position" in o], dtype=bool)
    deltas = np.abs(np.diff(frets)) if len(frets) > 1 else np.array([0.0])
    summary = {
        "gate": dict(GATE),
        "frames": n_frames,
        "detection_rate_any_hand": round(n_hand_any / max(n_frames, 1), 4),
        "detection_rate_two_hands": round(n_hand_two / max(n_frames, 1), 4),
        "plausible_fretting_hand_rate": round(n_selected / max(n_frames, 1), 4),
        "inside_neck_rate": round(float(inside.mean()) if len(inside) else 0.0, 4),
        "fret_median": round(float(np.median(frets)) if len(frets) else 0.0, 3),
        "fret_p05": round(float(np.percentile(frets, 5)) if len(frets) else 0.0, 3),
        "fret_p95": round(float(np.percentile(frets, 95)) if len(frets) else 0.0, 3),
    }
    if len(frets) > 1:
        summary["frame_to_frame_abs_delta_median"] = round(float(np.median(deltas)), 3)
        summary["frame_to_frame_abs_delta_p95"] = round(float(np.percentile(deltas, 95)), 3)
        summary["fret_mad_overall"] = round(float(np.median(np.abs(frets - np.median(frets)))), 3)
        summary["share_of_frames_within_half_fret_of_previous"] = round(float(np.mean(deltas < 0.5)), 3)
        summary["index_tip_vs_centroid_median_gap_fret"] = round(float(np.median(np.abs(frets - centroids))), 3)
        summary["index_tip_vs_fingertips_median_gap_fret"] = round(float(np.median(np.abs(frets - fingertips))), 3)
    if drift_shifts:
        summary["drift_px_median"] = round(float(np.median(drift_shifts)), 2)
        summary["drift_px_max"] = round(float(np.max(drift_shifts)), 2)
    return summary


def windowed_constraints(observations, window_s: float = 1.0) -> list[dict]:
    """Agrège les observations par fenêtre : support, médiane, dispersion.

    C'est la forme directement exploitable par l'optimiseur : une position de main
    (frette de référence) par fenêtre, avec un support et une dispersion qui
    donnent le poids de la contrainte. Une seconde suffit à couvrir plusieurs
    attaques ; l'intégration réelle alignera ces observations sur la grille des
    cellules de la transcription plutôt que sur des fenêtres fixes.
    """
    rows = [(o["time_s"], o["position"]["fret"], o.get("confidence", 0.0)) for o in observations if "position" in o]
    if not rows:
        return []
    windows: list[dict] = []
    start = rows[0][0]
    bucket: list[tuple[float, float, float]] = []
    for time_s, fret, confidence in rows + [(1e9, 0.0, 0.0)]:
        if time_s - start >= window_s and bucket:
            frets = np.array([r[1] for r in bucket])
            windows.append(
                {
                    "start_s": round(start, 3),
                    "end_s": round(bucket[-1][0], 3),
                    "support": len(bucket),
                    "fret_median": round(float(np.median(frets)), 3),
                    "fret_mad": round(float(np.median(np.abs(frets - np.median(frets)))), 3),
                    "confidence_mean": round(float(np.mean([r[2] for r in bucket])), 3),
                }
            )
            start = time_s
            bucket = []
        bucket.append((time_s, fret, confidence))
    return windows


if __name__ == "__main__":
    main()
