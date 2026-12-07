"""Calibration du manche : quadrilatère grossier -> repère fretté.

    .venv/bin/python calibrate_neck.py --frame preview/sample-60.png \
        --coarse coarse_quad.json --out calibration.json --overlay preview/calib-60.png

Entrée : une frame et un quadrilatère grossier tracé à la main (sillet + une
ligne lointaine sur le manche). Sortie : `calibration.json`, qui contient le
quadrilatère et la projectivité 1D ajustée sur les frettes détectées, plus une
image de contrôle avec les frettes prédites superposées.

Le quadrilatère grossier n'a pas besoin d'être juste : il sert seulement à
redresser le manche pour détecter les frettes comme des lignes verticales. La
projectivité 1D absorbée dans `fret_model.projectivity_abc` corrige l'échelle et
la perspective, et le décalage entier `fret_offset` permet au premier pic détecté
d'être une frette autre que le sillet.
"""

from __future__ import annotations

import argparse
import json
from pathlib import Path

import cv2
import numpy as np

import neck

STRIP_W = 800
STRIP_H = 160


def column_profile(strip: np.ndarray) -> np.ndarray:
    """Profil de brillance par colonne, sur la bande centrale du manche."""
    gray = cv2.cvtColor(strip, cv2.COLOR_BGR2GRAY).astype(np.float64)
    gray = cv2.createCLAHE(clipLimit=3.0, tileGridSize=(8, 8)).apply(gray.astype(np.uint8)).astype(np.float64)
    band = gray[int(0.15 * STRIP_H) : int(0.85 * STRIP_H), :]
    return band.mean(axis=0)


def rolling_median(x: np.ndarray, window: int) -> np.ndarray:
    half = window // 2
    padded = np.pad(x, half, mode="edge")
    windows = np.lib.stride_tricks.sliding_window_view(padded, window)
    return np.median(windows, axis=1)


def find_peaks(profile: np.ndarray, min_distance: int = 12, rel_threshold: float = 0.25) -> np.ndarray:
    """Maxima locaux du profil au-dessus du fond, espacés d'au moins `min_distance`."""
    signal = profile - rolling_median(profile, 41)
    signal = np.clip(signal, 0.0, None)
    if signal.max() <= 0:
        return np.array([], dtype=float)
    threshold = rel_threshold * signal.max()
    candidates = []
    for i in range(1, len(signal) - 1):
        if signal[i] < threshold or signal[i] < signal[i - 1] or signal[i] < signal[i + 1]:
            continue
        # centroïde local pour une position sous-pixel
        lo, hi = max(0, i - 3), min(len(signal), i + 4)
        weights = signal[lo:hi]
        weights = weights / weights.sum()
        candidates.append(float(np.dot(np.arange(lo, hi), weights)))
    candidates.sort()
    kept: list[float] = []
    for value in candidates:
        if not kept or value - kept[-1] >= min_distance:
            kept.append(value)
    return np.array(kept, dtype=float)


def fit_projectivity(peaks_u: np.ndarray, fret_offset: int) -> tuple[np.ndarray, float]:
    """Ajuste u_real = (a u + b) / (c u + 1) pour des frettes consécutives."""
    frets = np.arange(len(peaks_u), dtype=np.float64) + fret_offset
    target = neck.fret_to_u(frets)
    # target * (c u + 1) = a u + b  ->  a u + b - c u target = target
    a_mat = np.column_stack([peaks_u, np.ones_like(peaks_u), -peaks_u * target])
    solution, *_ = np.linalg.lstsq(a_mat, target, rcond=None)
    predicted = (solution[0] * peaks_u + solution[1]) / (solution[2] * peaks_u + 1.0)
    rms = float(np.sqrt(np.mean((predicted - target) ** 2)))
    return solution, rms


def u_strip_from_real(u_real: float, abc: np.ndarray) -> float:
    """Inverse de la projectivité 1D."""
    a, b, c = abc
    denom = c * u_real - a
    if abs(denom) < 1e-12:
        return float("nan")
    return (b - u_real) / denom


def strip_point_to_image(u_strip: float, v: float, quad: dict) -> np.ndarray:
    h = neck.homography_from_quad(quad)
    inv = np.linalg.inv(h)
    return neck.project(inv, [[u_strip, v]])[0]


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--frame", required=True, help="image servant de référence")
    parser.add_argument("--coarse", required=True, help="JSON {quad: {nut_top, nut_bottom, far_bottom, far_top}}")
    parser.add_argument("--out", required=True, help="calibration.json à écrire")
    parser.add_argument("--overlay", help="image de contrôle avec les frettes prédites")
    parser.add_argument(
        "--fret-offset",
        type=int,
        help="numéro de la première frette détectée (1 si toutes les frettes sont visibles depuis le sillet)",
    )
    parser.add_argument(
        "--timestamp",
        type=float,
        help="horodatage de la frame de référence dans la vidéo source",
    )
    parser.add_argument("--min-distance", type=int, default=12)
    parser.add_argument("--rel-threshold", type=float, default=0.25)
    args = parser.parse_args()

    frame = cv2.imread(args.frame)
    if frame is None:
        raise SystemExit(f"frame illisible: {args.frame}")
    with open(args.coarse, encoding="utf-8") as fh:
        coarse = json.load(fh)
    quad = {k: tuple(coarse["quad"][k]) for k in neck.QUAD_KEYS}

    strip = neck.rectified_strip(frame, quad, STRIP_W, STRIP_H)
    profile = column_profile(strip)
    peaks_px = find_peaks(profile, args.min_distance, args.rel_threshold)
    peaks_u = peaks_px / (STRIP_W - 1)
    print(f"pics détectés dans la bande redressée: {len(peaks_u)}")
    print("u_strip des pics:", np.round(peaks_u, 4).tolist())
    if len(peaks_u) < 5:
        raise SystemExit("trop peu de frettes détectées, ajuste --min-distance / --rel-threshold")

    best = None
    for offset in range(0, 7):
        solution, rms = fit_projectivity(peaks_u, offset)
        # rejette les solutions non monotones ou dégénérées
        a, b, c = solution
        denom = c * peaks_u[-1] + 1.0
        if a <= 0 or denom <= 0:
            continue
        print(f"  offset {offset}: RMS(u_real) = {rms:.5f}")
        if best is None or rms < best[1]:
            best = (offset, rms, solution)
    if best is None:
        raise SystemExit("aucun ajustement monotone trouvé")
    if args.fret_offset is None:
        offset, rms_u, abc = best
        print(f"décalage retenu (RMS minimal): {offset}, RMS(u_real) = {rms_u:.5f}")
        print("ATTENTION: le décalage entier n'est pas discriminant sur RMS seul,")
        print("vérifie-le à l'oeil sur l'overlay ou force-le avec --fret-offset.")
    else:
        offset = args.fret_offset
        solution, rms_u = fit_projectivity(peaks_u, offset)
        abc = solution
        print(f"décalage imposé: {offset}, RMS(u_real) = {rms_u:.5f}")

    frets = np.arange(len(peaks_u)) + offset
    # résidu exprimé en pixels de l'image, le long de l'axe du manche
    residuals_px = []
    for index, fret in enumerate(frets):
        u_strip_model = u_strip_from_real(neck.fret_to_u(fret), abc)
        p_model = strip_point_to_image(u_strip_model, 0.5, quad)
        p_obs = strip_point_to_image(float(peaks_u[index]), 0.5, quad)
        residuals_px.append(float(np.linalg.norm(p_model - p_obs)))
    residuals_px = np.array(residuals_px)
    print(f"frettes détectées: {int(frets[0])}..{int(frets[-1])}")
    print(f"résidu image: moyenne {residuals_px.mean():.2f} px, max {residuals_px.max():.2f} px")

    calibration = {
        "source_video": "https://www.youtube.com/watch?v=S3GhCOWuHjY (Thu Le, Porro), 1920x1080, 25 fps",
        "reference_frame": str(args.frame),
        "reference_timestamp_s": args.timestamp,
        "reference_size": [int(frame.shape[1]), int(frame.shape[0])],
        "quad": {k: [float(c) for c in quad[k]] for k in neck.QUAD_KEYS},
        "notes": [
            "quadrilatere lu a la main sur la frame de reference : le sillet est la jonction manche/tete, bande d'os epaisse, mecaniques au-dela",
            "premiere frette detectee = frette 1 : les ecarts entre pics sont reguliers depuis le sillet, aucun trou",
            "numerotation absolue portee par ces deux points seulement, incertitude estimee +/- 1 frette",
            "la position exacte du sillet le long de l'axe est de toute facon reajustee par le parametre b de la projectivite",
        ],
        "fret_model": {
            "law": "u_real = 2 * (1 - 2^(-n/12)), u_real = 1.0 sur la frette 12",
            "projectivity_abc": [float(v) for v in abc],
            "fret_offset": int(offset),
            "frets_detected": [int(frets[0]), int(frets[-1])],
            "rms_residual_u": rms_u,
            "residual_px_mean": float(residuals_px.mean()),
            "residual_px_max": float(residuals_px.max()),
        },
    }
    Path(args.out).write_text(json.dumps(calibration, indent=2) + "\n", encoding="utf-8")
    print(f"écrit: {args.out}")

    if args.overlay:
        canvas = frame.copy()
        for fret in range(0, 20):
            u_strip = u_strip_from_real(neck.fret_to_u(fret), abc)
            if not np.isfinite(u_strip) or not (-0.05 <= u_strip <= 1.05):
                continue
            p1 = strip_point_to_image(u_strip, 0.0, quad)
            p2 = strip_point_to_image(u_strip, 1.0, quad)
            colour = (0, 0, 255) if fret % 12 == 0 else (0, 255, 0)
            cv2.line(canvas, tuple(np.int32(p1)), tuple(np.int32(p2)), colour, 1, cv2.LINE_AA)
            mid = (p1 + p2) / 2
            cv2.putText(canvas, str(fret), tuple(np.int32(mid)), cv2.FONT_HERSHEY_SIMPLEX, 0.35, colour, 1)
        src = np.array([quad[k] for k in neck.QUAD_KEYS], dtype=np.int32)
        cv2.polylines(canvas, [src], True, (255, 0, 255), 1)
        cv2.imwrite(args.overlay, canvas)
        print(f"écrit: {args.overlay}")


if __name__ == "__main__":
    main()
