"""Rendu de la partition MusicXML en SVG via Verovio (affichage natif dans l'app)."""

from __future__ import annotations

from pathlib import Path


def musicxml_to_svg(musicxml_path: Path, out_path: Path) -> Path:
    """Convertit un MusicXML en SVG (une page verticale ajustée au contenu)."""
    try:
        import verovio
    except ImportError as exc:
        raise RuntimeError(
            "verovio n'est pas installé. Installe l'extra avec : "
            "pip install 'auto_sheet[render]'"
        ) from exc
    toolkit = verovio.toolkit()
    toolkit.setOptions({
        "scale": 45,
        "pageWidth": 2100,
        "adjustPageHeight": True,
        "font": "Leipzig",
    })
    if not toolkit.loadFile(str(musicxml_path)):
        raise RuntimeError(f"Verovio n'a pas pu charger {musicxml_path}")
    out_path.write_text(toolkit.renderToSVG(1), encoding="utf-8")
    return out_path
