"""What the catalogue's night audit found, kept for "Do sprawdzenia".

The audit itself (Mateusz 2026-11-10, "K4": Haiku and its critic over a few
works a night drawn at random, saying what does not add up: a title that is
not what the picture shows, a date outside the maker's life, a Polish text
that adds facts, a picture on its side) is gone (Mateusz 2026-11-30: „usuń
funkcję „Przegląd dzieł””). Nothing is asked any more. What it had found
stays on the owner's list until he mends it or takes it off
(:mod:`.review_fix`), so this keeps the findings, and tells a work's facts
for the questions his remedies still ask.
"""

from __future__ import annotations

from typing import TYPE_CHECKING, Any

if TYPE_CHECKING:
    from ..library import Item, Library

#: The state's key, and the spending's kind of what the remedies ask.
KIND = "audit"
#: Text sent along, at most.
TEXT_CHARS = 1200
#: What a finding is about, with the name the app shows.
FIELDS = {
    "title": "Tytuł",
    "artist": "Autor",
    "date": "Data",
    "polish": "Polski opis",
    "picture": "Obraz",
}
#: Findings kept at most.
WRITTEN_MAX = 500


def _cut(text: str) -> str:
    text = " ".join(text.split())
    return text if len(text) <= TEXT_CHARS else text[:TEXT_CHARS].rsplit(" ", 1)[0] + " …"


class Audit:
    kind = KIND

    def __init__(self, library: Library) -> None:
        self.library = library

    def state(self) -> dict[str, Any]:
        return dict(self.library.get_state(self.kind, {}) or {})

    def _save(self, state: dict[str, Any]) -> None:
        state["written"] = (state.get("written") or [])[:WRITTEN_MAX]
        self.library.set_state(self.kind, state)

    def written(self) -> list[dict[str, Any]]:
        """The findings, newest first."""
        return list(self.state().get("written") or [])

    def forget_written(self, item_id: str) -> dict[str, Any] | None:
        """Takes ``item_id`` off the list; what it said, or None."""
        state = self.state()
        written = state.get("written") or []
        found = next((w for w in written if w.get("id") == item_id), None)
        state["written"] = [w for w in written if w.get("id") != item_id]
        self._save(state)
        return found

    def forget_many(self, item_ids: set[str]) -> None:
        """Takes every one of ``item_ids`` off the list at once (a choice
        in "Do sprawdzenia" for many works, Mateusz 2026-12-04)."""
        state = self.state()
        written = state.get("written") or []
        state["written"] = [w for w in written if w.get("id") not in item_ids]
        self._save(state)

    def facts(self, item: Item) -> str:
        lines = [
            f"Title: {item.title or '(none)'}",
            f"Maker: {item.artist or '?'}" + (f" ({item.artist_bio})" if item.artist_bio else ""),
            f"Date: {item.date_text or item.year or '?'}",
            f"Source: {item.source}" + (f", {item.held_by}" if item.held_by else ""),
        ]
        if item.classification or item.medium:
            lines.append(f"Type: {', '.join(p for p in (item.classification, item.medium) if p)}")
        if item.description:
            lines.append(f"Source's text: {_cut(item.description)}")
        note = self.library.note(item.id, "pl_text")
        data = note.data if note is not None else {}
        if data.get("title"):
            lines.append(f"Polish title: {data['title']}")
        if data.get("full") or data.get("frame"):
            lines.append(f"Polish text: {_cut(str(data.get('full') or data.get('frame')))}")
        return "\n".join(lines)
