"""Rendu PDF de la tablature (reportlab) : systèmes, barres de mesure, tempo."""

from __future__ import annotations

from pathlib import Path

from .grid import Grid
from .tab import TUNING, TabNote, build_cells, extract_notes, tuning_names

CELLS_PER_BEAT = 4
BARS_PER_SYSTEM = 2


def tab_to_pdf(
    midi_path: Path,
    out_path: Path,
    title: str = "tablature",
    *,
    tablature: tuple[list[TabNote], Grid] | None = None,
    tuning: list[int] = TUNING,
    grid: Grid | None = None,
    beats_per_bar: int = 4,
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

    notes, resolved_grid = (
        tablature if tablature is not None else extract_notes(midi_path, tuning=tuning)
    )
    grid = grid or resolved_grid
    cells = build_cells(notes)
    max_cell = max(cells) if cells else 0

    beats_per_bar = max(2, min(beats_per_bar, 7))
    cells_per_bar = CELLS_PER_BEAT * beats_per_bar
    cells_per_system = cells_per_bar * BARS_PER_SYSTEM

    page_w, page_h = A4
    margin = 40
    label_w = 16
    usable_w = page_w - 2 * margin - label_w
    cell_w = usable_w / cells_per_system
    line_gap = 14
    system_h = line_gap * 5 + 34
    systems_per_page = max(1, int((page_h - 2 * margin - 40) / system_h))
    total_systems = max_cell // cells_per_system + 1

    pdf = canvas.Canvas(str(out_path), pagesize=A4)
    pdf.setTitle(title)
    pdf.setAuthor("auto_sheet")

    # Les systèmes sans aucune note (silences, applaudissements) sont sautés.
    note_cells = set(cells)
    systems = [
        system
        for system in range(total_systems)
        if any(
            cell in note_cells
            for cell in range(system * cells_per_system, (system + 1) * cells_per_system)
        )
    ]
    if not systems:
        systems = [0]

    previous_bpm: float | None = None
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

        # Repère de tempo local du système, en gras aux changements de section.
        bpm = grid.tempo_bpm(system * cells_per_system)
        changed = previous_bpm is None or abs(bpm - previous_bpm) > 0.12 * previous_bpm
        pdf.setFont("Helvetica-Bold" if changed else "Helvetica", 7)
        pdf.setFillGray(0.35)
        pdf.drawString(margin + label_w, y_top + 10, f"tempo {bpm:.0f}")
        pdf.setFillGray(0)
        previous_bpm = bpm

        # Les 6 lignes, de la corde aiguë (haut) à la corde grave (bas).
        for row in range(6):
            y = y_top - row * line_gap
            pdf.setStrokeGray(0.2)
            pdf.setLineWidth(0.7)
            pdf.line(margin + label_w, y, page_w - margin, y)
            pdf.setFont("Helvetica", 8)
            pdf.drawString(margin, y - 3, tuning_names(tuning)[5 - row])
        # Barres verticales : temps fins, mesures épaisses.
        for beat in range(cells_per_system // CELLS_PER_BEAT + 1):
            x = margin + label_w + beat * CELLS_PER_BEAT * cell_w
            is_bar = (beat * CELLS_PER_BEAT) % cells_per_bar == 0
            pdf.setStrokeGray(0.45 if is_bar else 0.78)
            pdf.setLineWidth(1.1 if (is_bar or beat == 0) else 0.4)
            pdf.line(x, y_top, x, y_top - line_gap * 5)
        # Numéros de frette centrés dans leur case.
        pdf.setFillGray(0)
        for cell in range(system * cells_per_system, min((system + 1) * cells_per_system, max_cell + 1)):
            x = margin + label_w + (cell % cells_per_system) * cell_w
            per_string: dict[int, TabNote] = {}
            for note in cells.get(cell, []):
                existing = per_string.get(note.string)
                if existing is None or note.fret > existing.fret:
                    per_string[note.string] = note
            for string, note in per_string.items():
                y = y_top - (5 - string) * line_gap
                pdf.setFillGray(1)
                pdf.rect(x + cell_w / 2 - 6, y - 4, 12, 8, fill=1, stroke=0)
                pdf.setFillGray(0)
                pdf.setFont("Helvetica", 7)
                label = f"◇{note.fret}" if note.harmonic else str(note.fret)
                pdf.drawCentredString(x + cell_w / 2, y - 2.5, label)

    pdf.save()
    return out_path
