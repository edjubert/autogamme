"""Grille de coordonnées sur une frame : lecture des points du quadrilatère.

    .venv/bin/python annotate_frame.py --frame frames/frame-000358.jpg \
        --out preview/grid.png [--crop 1050 250 1500 800] [--zoom 3]

Affiche une grille tous les 10 px (rouge tous les 50 px) avec les coordonnées en
pixels de l'image source, éventuellement recadrée et agrandie, pour lire à la
main les quatre sommets du manche dans `coarse_quad.json`. Un rehaussement de
contraste local (CLAHE) et un masque flou rendent les cordes et les frettes
lisibles.
"""

from __future__ import annotations

import argparse

import cv2
import numpy as np


def enhance(image: np.ndarray) -> np.ndarray:
    lab = cv2.cvtColor(image, cv2.COLOR_BGR2LAB)
    l_channel, a_channel, b_channel = cv2.split(lab)
    l_channel = cv2.createCLAHE(clipLimit=3.0, tileGridSize=(8, 8)).apply(l_channel)
    image = cv2.cvtColor(cv2.merge([l_channel, a_channel, b_channel]), cv2.COLOR_LAB2BGR)
    blurred = cv2.GaussianBlur(image, (0, 0), 2)
    return cv2.addWeighted(image, 1.8, blurred, -0.8, 0)


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--frame", required=True)
    parser.add_argument("--out", required=True)
    parser.add_argument("--crop", nargs=4, type=int, metavar=("X0", "Y0", "X1", "Y1"))
    parser.add_argument("--zoom", type=float, default=1.0)
    parser.add_argument("--step", type=int, default=10, help="pas de la grille en pixels source")
    parser.add_argument("--no-enhance", action="store_true")
    args = parser.parse_args()

    image = cv2.imread(args.frame)
    if image is None:
        raise SystemExit(f"frame illisible: {args.frame}")
    x0, y0 = 0, 0
    if args.crop:
        x0, y0, x1, y1 = args.crop
        image = image[y0:y1, x0:x1]
    if not args.no_enhance:
        image = enhance(image)
    if args.zoom != 1.0:
        image = cv2.resize(image, None, fx=args.zoom, fy=args.zoom, interpolation=cv2.INTER_LANCZOS4)

    height, width = image.shape[:2]
    source_width = width / args.zoom
    source_height = height / args.zoom
    for step_x in range(0, int(source_width) + 1, args.step):
        x = int(step_x * args.zoom)
        major = (x0 + step_x) % (5 * args.step) == 0
        cv2.line(image, (x, 0), (x, height), (0, 0, 255) if major else (180, 180, 180), 1)
        if major:
            cv2.putText(image, str(x0 + step_x), (x + 1, 12), cv2.FONT_HERSHEY_SIMPLEX, 0.35, (0, 0, 255), 1)
    for step_y in range(0, int(source_height) + 1, args.step):
        y = int(step_y * args.zoom)
        major = (y0 + step_y) % (5 * args.step) == 0
        cv2.line(image, (0, y), (width, y), (0, 0, 255) if major else (180, 180, 180), 1)
        if major:
            cv2.putText(image, str(y0 + step_y), (1, max(y - 2, 8)), cv2.FONT_HERSHEY_SIMPLEX, 0.35, (0, 0, 255), 1)

    cv2.imwrite(args.out, image)
    print(f"écrit: {args.out} ({width}x{height})")


if __name__ == "__main__":
    main()
