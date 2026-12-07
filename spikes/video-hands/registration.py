"""Recalage du repère du manche sur la dérive caméra, et résidu mesuré.

Trois modes, tous ramenés à un quadrilatère par frame :

- `off`     : quadrilatère figé de la calibration, aucune compensation.
- `frame`   : une transformation estimée par frame contre la frame de référence.
- `segment` : deux sauts courts. La frame de référence du segment (son milieu) est
  recalée une fois contre la référence globale, puis chaque frame du segment est
  recalée contre la frame de référence de son segment. Chaque saut couvre au plus
  la moitié d'un segment, ce qui limite l'accumulation d'erreur et évite de faire
  correspondre deux images séparées de 100 s.

Deux modèles de transformation : similarité (`affine`, rotation + échelle +
translation, 4 degrés de liberté) ou homographie complète (`homography`, 8 degrés
de liberté, cohérente avec l'hypothèse d'un plan).

Le résidu n'est pas mesuré par la qualité de l'appariement ORB mais sur le manche
lui-même : on redresse la frame avec le quadrilatère recalé, on détecte les
frettes et on regarde de combien elles s'écartent des frettes prédites par la
calibration. C'est la seule mesure qui dise si le repère suit vraiment la touche.
"""

from __future__ import annotations

from dataclasses import dataclass

import cv2
import numpy as np

import fret_detect
import neck


@dataclass
class RegistrationResult:
    quad: dict
    shift_px: float
    inliers: int
    hops: int
    fallback: bool = False


def _to_matrix_3x3(matrix: np.ndarray) -> np.ndarray:
    if matrix.shape == (3, 3):
        return matrix
    bottom = np.array([[0.0, 0.0, 1.0]])
    return np.vstack([matrix, bottom])


def _transform_quad(quad: dict, matrix: np.ndarray) -> dict:
    points = np.array([quad[k] for k in neck.QUAD_KEYS], dtype=np.float64).reshape(-1, 1, 2)
    moved = cv2.perspectiveTransform(points, matrix).reshape(-1, 2)
    return {k: (float(v[0]), float(v[1])) for k, v in zip(neck.QUAD_KEYS, moved)}


class DriftCompensator:
    """Estime le quadrilatère du manche pour chaque frame."""

    def __init__(
        self,
        reference_path: str,
        quad: dict,
        mode: str = "segment",
        segment_seconds: float = 10.0,
        model: str = "affine",
        n_features: int = 3000,
        ransac_px: float = 3.0,
        min_inliers: int = 12,
    ):
        if mode not in ("off", "frame", "segment"):
            raise ValueError(f"mode inconnu: {mode}")
        if model not in ("affine", "homography"):
            raise ValueError(f"modèle inconnu: {model}")
        self.quad = {k: tuple(v) for k, v in quad.items()}
        self.mode = mode
        self.model = model
        self.segment_seconds = segment_seconds
        self.ransac_px = ransac_px
        self.orb = cv2.ORB_create(nfeatures=n_features)
        self.matcher = cv2.BFMatcher(cv2.NORM_HAMMING, crossCheck=True)

        reference = cv2.imread(reference_path, cv2.IMREAD_GRAYSCALE)
        if reference is None:
            raise SystemExit(f"frame de référence illisible: {reference_path}")
        self.reference_keypoints, self.reference_descriptors = self.orb.detectAndCompute(reference, None)

        self.min_inliers = min_inliers
        self._last_matrix: np.ndarray | None = None
        self.frames_per_segment = 1
        self.segment_reference_index: dict[int, int] = {}
        self._segment_cache: dict[int, tuple[np.ndarray, int, int]] = {}
        self._frame_paths: list[str] = []
        self._timestamps: list[float] = []
        self._features_cache: dict[int, tuple[object, object]] = {}

    def prepare(self, frame_paths: list[str], timestamps: list[float]) -> None:
        """Découpe en segments et choisit la frame de référence de chacun."""
        self._frame_paths = list(frame_paths)
        self._timestamps = list(timestamps)
        if self.mode != "segment" or not timestamps:
            self.frames_per_segment = max(1, len(frame_paths))
            return
        step = float(np.median(np.diff(timestamps))) if len(timestamps) > 1 else 1.0
        self.frames_per_segment = max(1, int(round(self.segment_seconds / step)))
        for index in range(len(frame_paths)):
            segment = index // self.frames_per_segment
            if segment not in self.segment_reference_index:
                start = segment * self.frames_per_segment
                end = min(start + self.frames_per_segment, len(frame_paths))
                self.segment_reference_index[segment] = (start + end - 1) // 2

    def _estimate(self, src_keypoints, src_descriptors, dst_keypoints, dst_descriptors):
        if src_descriptors is None or dst_descriptors is None:
            return None, 0
        matches = self.matcher.match(src_descriptors, dst_descriptors)
        if len(matches) < 8:
            return None, len(matches)
        src = np.float32([src_keypoints[m.queryIdx].pt for m in matches]).reshape(-1, 1, 2)
        dst = np.float32([dst_keypoints[m.trainIdx].pt for m in matches]).reshape(-1, 1, 2)
        if self.model == "affine":
            matrix, inliers = cv2.estimateAffinePartial2D(src, dst, method=cv2.RANSAC, ransacReprojThreshold=self.ransac_px)
        else:
            matrix, inliers = cv2.findHomography(src, dst, method=cv2.RANSAC, ransacReprojThreshold=self.ransac_px)
        if matrix is None or inliers is None:
            return None, 0
        return _to_matrix_3x3(matrix.astype(np.float64)), int(inliers.sum())

    def _segment_transform(self, segment: int, gray_cache: dict[int, np.ndarray]):
        if segment in self._segment_cache:
            matrix, inliers, reference_index = self._segment_cache[segment]
            return matrix, inliers, reference_index
        reference_index = self.segment_reference_index[segment]
        keypoints, descriptors = self._features_of(reference_index, gray_cache)
        matrix, inliers = self._estimate(
            self.reference_keypoints, self.reference_descriptors, keypoints, descriptors
        )
        self._segment_cache[segment] = (matrix, inliers, reference_index)
        return matrix, inliers, reference_index

    def register(self, index: int, gray: np.ndarray, gray_cache: dict[int, np.ndarray] | None = None) -> RegistrationResult:
        if self.mode == "off":
            return RegistrationResult(self.quad, 0.0, 0, 0)

        keypoints, descriptors = self.orb.detectAndCompute(gray, None)
        if self.mode == "frame":
            matrix, inliers = self._estimate(
                self.reference_keypoints, self.reference_descriptors, keypoints, descriptors
            )
            return self._finish(matrix, inliers, 1)

        segment = index // self.frames_per_segment
        first, inliers_first, reference_index = self._segment_transform(
            segment, gray_cache if gray_cache is not None else {}
        )
        if first is None:
            return self._finish(None, inliers_first, 2)
        if index == reference_index:
            return self._finish(first, inliers_first, 1)
        second, inliers_second = self._estimate(
            *self._features_of(reference_index, gray_cache), keypoints, descriptors
        )
        if second is None:
            return self._finish(first, inliers_first, 1)
        return self._finish(second @ first, min(inliers_first, inliers_second), 2)

    def _finish(self, matrix: np.ndarray | None, inliers: int, hops: int) -> RegistrationResult:
        """Applique la transformation, avec repli sur la dernière bonne si l'appariement est pauvre.

        Les frames de fondu, floues ou uniformes, ne donnent presque aucune
        correspondance. Sans garde-fou, le RANSAC y produit une transformation
        absurde (349 px mesurés sur la dernière frame du clip).
        """
        if matrix is not None and inliers >= self.min_inliers:
            self._last_matrix = matrix
            moved = _transform_quad(self.quad, matrix)
            return RegistrationResult(moved, _shift(self.quad, moved), inliers, hops)
        if self._last_matrix is not None:
            moved = _transform_quad(self.quad, self._last_matrix)
            return RegistrationResult(moved, _shift(self.quad, moved), inliers, hops, fallback=True)
        return RegistrationResult(self.quad, 0.0, inliers, hops, fallback=matrix is None)

    def _features_of(self, index: int, gray_cache: dict[int, np.ndarray] | None):
        if index in self._features_cache:
            return self._features_cache[index]
        gray = None
        if gray_cache is not None:
            gray = gray_cache.get(index)
        if gray is None:
            gray = cv2.imread(self._frame_paths[index], cv2.IMREAD_GRAYSCALE)
            if gray_cache is not None:
                gray_cache[index] = gray
        keypoints, descriptors = self.orb.detectAndCompute(gray, None)
        self._features_cache[index] = (keypoints, descriptors)
        return keypoints, descriptors


def _shift(reference_quad: dict, moved_quad: dict) -> float:
    original = np.array([reference_quad[k] for k in neck.QUAD_KEYS])
    moved = np.array([moved_quad[k] for k in neck.QUAD_KEYS])
    return float(np.median(np.linalg.norm(moved - original, axis=1)))


def px_per_fret(quad: dict, abc, fret: float) -> float:
    """Écart en pixels entre la frette `fret` et la suivante, au bord haut du manche."""
    inverse = np.linalg.inv(neck.homography_from_quad(quad))
    u1 = fret_detect.u_strip_from_real(neck.fret_to_u(fret), abc)
    u2 = fret_detect.u_strip_from_real(neck.fret_to_u(fret + 1.0), abc)
    points = neck.project(inverse, [[u1, 0.5], [u2, 0.5]])
    return float(np.linalg.norm(points[1] - points[0]))


def wire_alignment(frame: np.ndarray, quad: dict, abc, tolerance_fret: float = 0.6) -> dict | None:
    """Résidu du repère : écart entre les frettes détectées et les frettes prédites.

    Ne garde que les frettes détectées à moins de `tolerance_fret` d'une frette
    entière, ce qui écarte les pics qui ne sont pas des frettes (reflet, doigt).
    """
    peaks = fret_detect.detect_wires(frame, quad)
    if len(peaks) < 4:
        return None
    predicted_u = neck.strip_to_real(peaks, abc)
    predicted_frets = neck.u_to_fret(np.clip(predicted_u, 0.0, 2.0 - 1e-9))
    frets = np.round(predicted_frets)
    residuals = predicted_frets - frets
    keep = (np.abs(residuals) < tolerance_fret) & (frets >= 1) & (frets <= 19)
    if keep.sum() < 4:
        return None
    median_fret = float(np.median(frets[keep]))
    scale_px = px_per_fret(quad, abc, median_fret)
    return {
        "wires": int(keep.sum()),
        "residual_fret_mean": float(np.mean(np.abs(residuals[keep]))),
        "residual_fret_max": float(np.max(np.abs(residuals[keep]))),
        "residual_px_mean": float(np.mean(np.abs(residuals[keep])) * scale_px),
        "px_per_fret": scale_px,
    }
