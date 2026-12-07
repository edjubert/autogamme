"""Rendu PDF de la tablature (reportlab) : 6 lignes par système, frettes centrées."""

from __future__ import annotations

from pathlib import Path

from .tab import TUNING, TabNote, build_cells, extract_notes, tuning_names

CELLS_PER_SYSTEM = 32  # deux mesures 4/4 en doubles croches
CELLS_PER_BAR = 16


def tab_to_pdf(
    midi_path: Path,
    out_path: Path,
    title: str = "tablature",
    *,
    tablature: tuple[list[TabNote], float] | None = None,
    tuning: list[int] = TUNING,
) -> Path:
    """Dessine la tablature du MIDI dans un PDF A4 portrait."""
    try:
        from reportlab.lib.pagesizes import A4
        from reportlab.pdfgen import canvas
    except ImportError as exc:
        raise RuntimeError(
            "reportlab n'est pas installé. Installe l'extra avec : "
            "pip install 'auto_sheet[render]'"
        ) from exc

    notes, cell_duration = (
        tablature if tablature is not None else extract_notes(midi_path, tuning=tuning)
    )
    cells = build_cells(notes, cell_duration)
    max_cell = max(cells) if cells else 0

    page_w, page_h = A4
    margin = 40
    label_w = 16
    usable_w = page_w - 2 * margin - label_w
    cell_w = usable_w / CELLS_PER_SYSTEM
    line_gap = 14
    system_h = line_gap * 5 + 26
    systems_per_page = max(1, int((page_h - 2 * margin - 40) / system_h))
    total_systems = max_cell // CELLS_PER_SYSTEM + 1

    pdf = canvas.Canvas(str(out_path), pagesize=A4)
    pdf.setTitle(title)
    pdf.setAuthor("auto_sheet")

    # Les systèmes sans aucune note (silences, applaudissements) sont sautés
    # pour garder un document dense.
    note_cells = set(cells)
    systems = [
        system
        for system in range(total_systems)
        if any(
            cell in note_cells
            for cell in range(system * CELLS_PER_SYSTEM, (system + 1) * CELLS_PER_SYSTEM)
        )
    ]
    if not systems:
        systems = [0]

    for drawn, system in enumerate(systems):
        row_in_page = drawn % systems_per_page
        if row_in_page == 0:
            if drawn > 0:
                pdf.showPage()
            pdf.setFont("Helvetica-Bold", 11)
            pdf.saveState()
            clip = pdf.beginPath()
            clip.rect(margin, page_h - margin, usable_w - 28, 28)
            pdf.clipPath(clip, stroke=0)
            pdf.drawString(margin, page_h - margin + 12, title)
            pdf.restoreState()
            pdf.setFont("Helvetica", 8)
            pdf.drawRightString(
                page_w - margin, page_h - margin + 12, f"page {drawn // systems_per_page + 1}"
            )
        y_top = page_h - margin - 34 - row_in_page * system_h
        if not notes:
            pdf.drawString(margin, y_top, "Aucune note détectée.")
            break
        # Les 6 lignes, de la corde aiguë (haut) à la corde grave (bas).
        for row in range(6):
            y = y_top - row * line_gap
            pdf.setStrokeGray(0.2)
            pdf.setLineWidth(0.7)
            pdf.line(margin + label_w, y, page_w - margin, y)
            pdf.setFont("Helvetica", 8)
            pdf.drawString(margin, y - 3, tuning_names(tuning)[5 - row])
        # Barres verticales : temps tous les 4 cases (fines), mesure tous les
        # CELLS_PER_BAR (épaisses), plus fortes en début de système.
        for beat in range(CELLS_PER_SYSTEM // 4 + 1):
            x = margin + label_w + beat * 4 * cell_w
            is_bar = (beat * 4) % CELLS_PER_BAR == 0
            pdf.setStrokeGray(0.45 if is_bar else 0.78)
            pdf.setLineWidth(1.1 if (is_bar or beat == 0) else 0.4)
            pdf.line(x, y_top, x, y_top - line_gap * 5)
        # Numéros de frette centrés dans leur case.
        pdf.setFillGray(0)
        for cell in range(system * CELLS_PER_SYSTEM, min((system + 1) * CELLS_PER_SYSTEM, max_cell + 1)):
            x = margin + label_w + (cell % CELLS_PER_SYSTEM) * cell_w
            per_string: dict[int, int] = {}
            for note in cells.get(cell, []):
                per_string[note.string] = max(per_string.get(note.string, -1), note.fret)
            for string, fret in per_string.items():
                y = y_top - (5 - string) * line_gap
                pdf.setFillGray(1)
                pdf.rect(x + cell_w / 2 - 6, y - 4, 12, 8, fill=1, stroke=0)
                pdf.setFillGray(0)
                pdf.setFont("Helvetica", 7)
                pdf.drawCentredString(x + cell_w / 2, y - 2.5, str(fret))

    pdf.save()
    return out_path
