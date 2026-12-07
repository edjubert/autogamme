"""Grille rythmique : conversion entre temps (secondes) et cases de tablature.

La grille suit les beats détectés dans l'audio (tempo local) et retombe sur une
grille uniforme quand aucun beat n'est disponible. Une case vaut une double
croche, soit quatre cases par beat.
"""

from __future__ import annotations

from bisect import bisect_right
from dataclasses import dataclass

CELLS_PER_BEAT = 4


@dataclass
class Grid:
    beats: list[float] | None = None
    cell_duration: float = 0.25

    @property
    def uniform(self) -> bool:
        return not self.beats

    def beat_interval(self, index: int) -> float:
        """Durée du beat `index`, extrapolée aux extrémités."""
        assert self.beats
        if index < len(self.beats) - 1:
            return self.beats[index + 1] - self.beats[index]
        if len(self.beats) >= 2:
            return self.beats[-1] - self.beats[-2]
        return self.cell_duration * CELLS_PER_BEAT

    def cell_for_time(self, time: float) -> int:
        """Index de la case (double croche) la plus proche d'un instant."""
        if not self.beats:
            return round(time / self.cell_duration)
        beats = self.beats
        if time <= beats[0]:
            interval = self.beat_interval(0)
            return round(((time - beats[0]) / interval) * CELLS_PER_BEAT)
        index = bisect_right(beats, time) - 1
        if index >= len(beats) - 1:
            interval = self.beat_interval(index)
            return round(
                ((len(beats) - 1) + (time - beats[-1]) / interval) * CELLS_PER_BEAT
            )
        interval = beats[index + 1] - beats[index]
        fraction = (time - beats[index]) / interval if interval > 0 else 0.0
        return round((index + fraction) * CELLS_PER_BEAT)

    def time_for_cell(self, cell: int) -> float:
        """Instant (secondes) du début d'une case."""
        if not self.beats:
            return cell * self.cell_duration
        beats = self.beats
        index, remainder = divmod(cell, CELLS_PER_BEAT)
        fraction = remainder / CELLS_PER_BEAT
        if index >= len(beats) - 1:
            interval = self.beat_interval(len(beats) - 1)
            return beats[-1] + (index - (len(beats) - 1) + fraction) * interval
        if index < 0:
            interval = self.beat_interval(0)
            return beats[0] + (index + fraction) * interval
        interval = beats[index + 1] - beats[index]
        return beats[index] + fraction * interval

    def cell_span(self, cell: int) -> tuple[float, float]:
        """Bornes temporelles d'une case."""
        start = self.time_for_cell(cell)
        end = self.time_for_cell(cell + 1)
        return start, max(end, start + 0.03)

    def tempo_bpm(self, cell: int | None = None) -> float:
        """Tempo (BPM) local autour d'une case, ou tempo médian global."""
        if not self.beats:
            return 60.0 / (self.cell_duration * CELLS_PER_BEAT)
        if cell is None:
            durations = [b - a for a, b in zip(self.beats, self.beats[1:])]
            durations = [d for d in durations if d > 0]
            median = sorted(durations)[len(durations) // 2] if durations else self.cell_duration * 4
            return 60.0 / median
        index = cell // CELLS_PER_BEAT
        return 60.0 / self.beat_interval(min(max(index, 0), len(self.beats) - 1))
