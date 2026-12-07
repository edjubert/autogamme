"""Géométrie du manche : quadrilatère de référence, homographie, loi des frettes.

Conventions
-----------
Le repère du manche est un quadrilatère de 4 points, dans l'ordre :

    A = nut_top      (sillet, côté haut de l'image)
    B = nut_bottom   (sillet, côté bas de l'image)
    C = far_bottom   (extrémité lointaine, côté bas de l'image)
    D = far_top      (extrémité lointaine, côté haut de l'image)

Le côté « haut de l'image » est celui du pouce dans cette prise de vue ; les
côtés grave/aigu n'ont pas été identifiés, ce qui n'a pas d'incidence sur la
position le long du manche (u) mais interdit d'exploiter v comme un numéro de
corde.

L'homographie associe A->(0,0), B->(0,1), C->(1,1), D->(1,0). On obtient donc :

    u_strip  dans [0,1] le long du manche (0 = sillet, 1 = extrémité lointaine)
    v_strip  dans [0,1] en travers (0 = côté haut de l'image, 1 = côté bas)

Le sillet n'est pas à une distance physique connue de l'extrémité lointaine, donc
`u_strip` n'est qu'un paramètre projectif. `calibrate_neck.py` le corrige en
ajustant une projectivité 1D sur les frettes détectées, ce qui donne `u_real` :

    u_real = 2 * (1 - 2^(-n/12))        n = numéro de frette

Cette loi vient du tempérament égal : la frette n est à la distance
x_n = diapason * (1 - 2^(-n/12)) du sillet, et la frette 12 est à mi-diapason
(diapason/2), d'où la normalisation par 2. Conséquence utile : u_real = 1 tombe
exactement sur la frette 12, et u_real est linéaire en distance physique, ce que
garantit l'homographie.

Le point d'application des doigts (donc la position de main) n'est pas le sillet
mais la frette réellement atteinte : on convertit u_real en numéro de frette
décimal, ce qui est directement comparable à `FingeringOptions` et à la frette
de référence de l'optimiseur.
"""

from __future__ import annotations

import json
import math
from dataclasses import dataclass
from pathlib import Path

import cv2
import numpy as np

# Ordre canonique des points du quadrilatère.
QUAD_KEYS = ("nut_top", "nut_bottom", "far_bottom", "far_top")
QUAD_DST = ((0.0, 0.0), (0.0, 1.0), (1.0, 1.0), (1.0, 0.0))

# Frette qui définit l'unité de u_real.
FRET_ANCHOR = 12.0


def fret_to_u(fret: float) -> float:
    """Distance normalisée (u_real) d'une frette, 1.0 = frette 12."""
    return 2.0 * (1.0 - 2.0 ** (-fret / 12.0))


def u_to_fret(u):
    """Inverse de `fret_to_u`, en frette décimale. u doit rester < 2.

    Accepte un scalaire ou un tableau.
    """
    values = np.clip(np.asarray(u, dtype=np.float64), 0.0, 2.0 - 1e-6)
    frets = -12.0 * np.log2(1.0 - values / 2.0)
    return float(frets) if frets.ndim == 0 else frets


def homography_from_quad(quad: dict) -> np.ndarray:
    """Homographie image -> (u_strip, v_strip), 3x3."""
    src = np.array([quad[k] for k in QUAD_KEYS], dtype=np.float32)
    dst = np.array(QUAD_DST, dtype=np.float32)
    return cv2.getPerspectiveTransform(src, dst).astype(np.float64)


def project(h: np.ndarray, points) -> np.ndarray:
    """Applique une homographie 3x3 à des points (N,2) en pixels."""
    pts = np.asarray(points, dtype=np.float64).reshape(-1, 2)
    homogeneous = np.hstack([pts, np.ones((len(pts), 1))])
    mapped = homogeneous @ h.T
    return mapped[:, :2] / mapped[:, 2:3]


def strip_to_real(u_strip, abc) -> np.ndarray:
    """Correction projective 1D : u_strip -> u_real."""
    a, b, c = abc
    u = np.asarray(u_strip, dtype=np.float64)
    return (a * u + b) / (c * u + 1.0)


@dataclass
class NeckFrame:
    """Repère du manche pour une frame donnée."""

    quad: dict
    abc: tuple[float, float, float]

    @classmethod
    def from_calibration(cls, calibration: dict) -> "NeckFrame":
        model = calibration["fret_model"]
        return cls(
            quad={k: tuple(calibration["quad"][k]) for k in QUAD_KEYS},
            abc=tuple(model["projectivity_abc"]),
        )

    def project_points(self, points) -> tuple[np.ndarray, np.ndarray]:
        """Pixels -> (u_real, v) pour des points de la frame courante."""
        h = homography_from_quad(self.quad)
        uv = project(h, points)
        u_real = strip_to_real(uv[:, 0], self.abc)
        return u_real, uv[:, 1]

    def fret(self, u_real):
        return u_to_fret(u_real)

    def to_dict(self) -> dict:
        return {"quad": {k: list(p) for k, p in self.quad.items()}, "projectivity_abc": list(self.abc)}


def load_calibration(path: str | Path) -> dict:
    with open(path, encoding="utf-8") as fh:
        return json.load(fh)


def rectified_strip(frame_bgr, quad: dict, width: int = 800, height: int = 160) -> np.ndarray:
    """Redresse le manche : u en abscisse, v en ordonnée."""
    src = np.array([quad[k] for k in QUAD_KEYS], dtype=np.float32)
    dst = np.array(
        [(0.0, 0.0), (0.0, height - 1.0), (width - 1.0, height - 1.0), (width - 1.0, 0.0)],
        dtype=np.float32,
    )
    m = cv2.getPerspectiveTransform(src, dst)
    return cv2.warpPerspective(frame_bgr, m, (width, height), flags=cv2.INTER_CUBIC)
