"""Contrôle visuel de la bande redressée : sert à régler le quadrilatère grossier.

    .venv/bin/python inspect_strip.py --frame frames/frame-000358.jpg \
        --coarse coarse_quad.json --out preview/strip.png

Écrit la bande redressée (u en abscisse) avec les pics de frettes détectés en
rouge. Les bords du manche doivent apparaître horizontaux et les frettes
verticales. Si ce n'est pas le cas, les deux lignes longues du quadrilatère ne
suivent pas l'axe du manche.
"""

from __future__ import annotations

import argparse
import json

import cv2
import numpy as np

import fret_detect
import neck

STRIP_W = 1600
STRIP_H = 240


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--frame", required=True)
    parser.add_argument("--coarse", required=True)
    parser.add_argument("--out", required=True)
    parser.add_argument("--min-distance", type=int, default=12)
    parser.add_argument("--rel-threshold", type=float, default=0.25)
    args = parser.parse_args()

    frame = cv2.imread(args.frame)
    if frame is None:
        raise SystemExit(f"frame illisible: {args.frame}")
    with open(args.coarse, encoding="utf-8") as fh:
        quad = {k: tuple(v) for k, v in json.load(fh)["quad"].items()}

    strip = neck.rectified_strip(frame, quad, STRIP_W, STRIP_H)
    lab = cv2.cvtColor(strip, cv2.COLOR_BGR2LAB)
    l_channel, a_channel, b_channel = cv2.split(lab)
    l_channel = cv2.createCLAHE(clipLimit=3.0, tileGridSize=(8, 8)).apply(l_channel)
    strip = cv2.cvtColor(cv2.merge([l_channel, a_channel, b_channel]), cv2.COLOR_LAB2BGR)

    peaks = fret_detect.find_peaks(
        fret_detect.column_profile(strip), args.min_distance, args.rel_threshold
    )
    u = peaks / (STRIP_W - 1)
    print(f"{len(u)} pics")
    print("u_strip :", np.round(u, 3).tolist())
    print("écarts  :", np.round(np.diff(u), 3).tolist())

    for x in peaks.astype(int):
        cv2.line(strip, (x, 0), (x, STRIP_H), (0, 0, 255), 1)
    for y in range(0, STRIP_H, 24):
        cv2.line(strip, (0, y), (STRIP_W, y), (255, 128, 0), 1)
    cv2.imwrite(args.out, cv2.resize(strip, None, fx=1.0, fy=1.6, interpolation=cv2.INTER_NEAREST))
    print(f"écrit: {args.out}")


if __name__ == "__main__":
    main()
