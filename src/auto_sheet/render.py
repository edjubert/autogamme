"""Rendu de la partition MusicXML en SVG via Verovio (affichage natif dans l'app)."""

from __future__ import annotations

from pathlib import Path
from xml.etree import ElementTree

SVG_NAMESPACE = "http://www.w3.org/2000/svg"
XLINK_NAMESPACE = "http://www.w3.org/1999/xlink"


def _stack_pages(pages: list[str]) -> str:
    ElementTree.register_namespace("", SVG_NAMESPACE)
    ElementTree.register_namespace("xlink", XLINK_NAMESPACE)
    root = ElementTree.Element(f"{{{SVG_NAMESPACE}}}svg")
    total_height = 0.0
    max_width = 0.0
    for index, rendered in enumerate(pages, start=1):
        page = ElementTree.fromstring(rendered)
        prefix = f"page-{index}-"
        page_id = page.attrib["id"]
        # Les glyphes de plusieurs pages partagent leurs identifiants Verovio.
        for element in page.iter():
            if "id" in element.attrib:
                element.set("id", prefix + element.attrib["id"])
            for name in ("href", f"{{{XLINK_NAMESPACE}}}href"):
                href = element.get(name)
                if href and href.startswith("#"):
                    element.set(name, f"#{prefix}{href[1:]}")
            if element.tag == f"{{{SVG_NAMESPACE}}}style" and element.text:
                element.text = element.text.replace(f"#{page_id}", f"#{prefix}{page_id}")
        page.set("y", f"{total_height:g}")
        root.append(page)
        total_height += float(page.attrib["height"].removesuffix("px"))
        max_width = max(max_width, float(page.attrib["width"].removesuffix("px")))
    root.set("width", f"{max_width:g}")
    root.set("height", f"{total_height:g}")
    return ElementTree.tostring(root, encoding="unicode")


def musicxml_to_svg(musicxml_path: Path, out_path: Path) -> Path:
    """Convertit toutes les pages d'un MusicXML en un SVG vertical."""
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
    pages = [toolkit.renderToSVG(page) for page in range(1, toolkit.getPageCount() + 1)]
    if not pages or not all(pages):
        raise RuntimeError(f"Verovio n'a produit aucune partition pour {musicxml_path}")
    svg = pages[0] if len(pages) == 1 else _stack_pages(pages)
    out_path.write_text(svg, encoding="utf-8")
    return out_path
