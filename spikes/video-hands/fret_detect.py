"""Détection des frettes dans la bande redressée et ajustement de la loi des frettes.

Extrait de `calibrate_neck.py` pour être réutilisable par la mesure de recalage
(`registration.py`) sans import circulaire.

Rappel de la loi : `u_real = 2 * (1 - 2^(-n/12))`, donc `u_real = 1` sur la
frette 12 et `u_real = 2` sur le chevalet (distance = diapason). `u_real` est
linéaire en distance physique le long du manche, ce que garantit l'homographie.
"""

from __future__ import annotations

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


def rolling_median(values: np.ndarray, window: int) -> np.ndarray:
    half = window // 2
    padded = np.pad(values, half, mode="edge")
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


def detect_wires(frame: np.ndarray, quad: dict, width: int = STRIP_W, height: int = STRIP_H,
                 min_distance: int = 12, rel_threshold: float = 0.25) -> np.ndarray:
    """Positions u_strip (0..1) des frettes détectées, croissantes depuis le sillet."""
    strip = neck.rectified_strip(frame, quad, width, height)
    peaks = find_peaks(column_profile(strip), min_distance, rel_threshold)
    return peaks / (width - 1)


def projectivity_from_abc(abc) -> tuple[float, float, float]:
    return (float(abc[0]), float(abc[1]), float(abc[2]))


def u_strip_from_real(u_real: float, abc) -> float:
    """Inverse de la projectivité 1D."""
    a, b, c = abc
    denom = c * u_real - a
    if abs(denom) < 1e-12:
        return float("nan")
    return (b - u_real) / denom


def constrained_from_anchors(a: float, u_nut: float, u_joint: float) -> tuple[float, float, float]:
    """Projectivité passant exactement par le sillet (u_real = 0) et la frette 12 (u_real = 1).

    Deux contraintes pour trois inconnues, il reste le seul paramètre `a` :
        b = -a * u_nut
        c = (a * (u_joint - u_nut) - 1) / u_joint
    """
    b = -a * u_nut
    c = (a * (u_joint - u_nut) - 1.0) / u_joint
    return a, b, c


def fit_wires(frets: np.ndarray, peaks_u: np.ndarray, abc) -> float:
    """RMS en u_real entre les frettes prédites et les pics détectés."""
    predicted = neck.strip_to_real(peaks_u, abc)
    target = neck.fret_to_u(frets)
    return float(np.sqrt(np.mean((predicted - target) ** 2)))


def fit_anchored(peaks_u: np.ndarray, u_nut: float, u_joint: float, fret_offset: int = 1,
                 a_low: float = 0.2, a_high: float = 6.0, iterations: int = 6,
                 outlier_fret: float = 0.35) -> dict:
    """Ajuste `a` sous les deux contraintes d'ancrage, avec réassignation des frettes.

    L'assignation des pics aux numéros de frette part de `fret_offset` (frette de la
    première frette détectée) puis est réestimée en arrondissant la frette prédite :
    si l'assignation bouge, on réajuste.
    """
    a_grid = np.linspace(a_low, a_high, 2000)
    frets = np.arange(len(peaks_u), dtype=np.float64) + fret_offset
    best: dict = {}
    for _ in range(iterations):
        best_rms = np.inf
        best_a = None
        for a in a_grid:
            abc = constrained_from_anchors(a, u_nut, u_joint)
            denominator = abc[2] * peaks_u[-1] + 1.0
            if denominator <= 0 or abc[2] * peaks_u[0] + 1.0 <= 0:
                continue
            rms = fit_wires(frets, peaks_u, abc)
            if rms < best_rms:
                best_rms, best_a = rms, a
        if best_a is None:
            raise SystemExit("aucun ajustement ancré réalisable, relis les points d'ancrage")
        abc = constrained_from_anchors(best_a, u_nut, u_joint)
        predicted = neck.strip_to_real(peaks_u, abc)
        predicted_frets = neck.u_to_fret(np.clip(predicted, 0.0, 2.0 - 1e-9))
        new_frets = np.round(predicted_frets)
        best = {
            "abc": abc,
            "rms_u": best_rms,
            "frets": new_frets,
            "fret_residuals": predicted_frets - new_frets,
        }
        if np.array_equal(new_frets, frets):
            break
        frets = new_frets
    # rejet des pics qui ne collent pas (reflet, doigt, case) : on réajuste sur
    # les seuls pics cohérents à moins de `outlier_fret` de leur frette prédite
    keep = np.abs(best["fret_residuals"]) <= outlier_fret
    outliers = [int(f) for f in best["frets"][~keep]]
    if keep.sum() >= 6 and not keep.all():
        kept_peaks = peaks_u[keep]
        kept_frets = best["frets"][keep]
        best_rms = np.inf
        best_a = None
        for a in a_grid:
            abc = constrained_from_anchors(a, u_nut, u_joint)
            if abc[2] * kept_peaks[-1] + 1.0 <= 0 or abc[2] * kept_peaks[0] + 1.0 <= 0:
                continue
            target = neck.fret_to_u(kept_frets)
            predicted = neck.strip_to_real(kept_peaks, abc)
            rms = float(np.sqrt(np.mean((predicted - target) ** 2)))
            if rms < best_rms:
                best_rms, best_a = rms, a
        if best_a is not None:
            abc = constrained_from_anchors(best_a, u_nut, u_joint)
            predicted = neck.strip_to_real(peaks_u, abc)
            predicted_frets = neck.u_to_fret(np.clip(predicted, 0.0, 2.0 - 1e-9))
            best = {
                "abc": abc,
                "rms_u": best_rms,
                "frets": np.round(predicted_frets),
                "fret_residuals": predicted_frets - np.round(predicted_frets),
            }
    best["inliers"] = int(keep.sum())
    best["outliers"] = outliers
    best["inlier_mask"] = keep
    best["frets_assigned"] = np.round(best["frets"])
    return best


def fit_unconstrained(peaks_u: np.ndarray, fret_offset: int) -> tuple[np.ndarray, float]:
    """Ajustement libre des trois paramètres (méthode v1, sans ancre de frette 12).

    Sert de référence : on mesure ensuite de combien ce modèle libre plaçait la
    frette 12 par rapport à l'ancre de la jonction corps/manche.
    """
    frets = np.arange(len(peaks_u), dtype=np.float64) + fret_offset
    target = neck.fret_to_u(frets)
    matrix = np.column_stack([peaks_u, np.ones_like(peaks_u), -peaks_u * target])
    solution, *_ = np.linalg.lstsq(matrix, target, rcond=None)
    predicted = (solution[0] * peaks_u + solution[1]) / (solution[2] * peaks_u + 1.0)
    rms = float(np.sqrt(np.mean((predicted - target) ** 2)))
    return solution, rms
