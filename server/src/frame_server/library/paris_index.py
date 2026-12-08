"""Paris Musées' collection kept at home, read over its GraphQL API a page
of a hundred works at a time (Mateusz 2026-12-05: „A może zróbmy to
porządnie”, after a night it was left alone for: the name of an artist in
titles and authors both took it over 30 s).

The API has no dump; a token allows about 1000 requests a day
(``policy.py``), the background about 600 of them, so the first reading of
the works with a free picture of the kinds the frame shows (paintings,
drawings, prints, posters) takes a few nights, by the works' ids, taken up
where it stopped. Then searches, an artist's works and the draws are
answered at home (``ParisMusees``), and only the pictures come from the
museum. Every two months the whole list is read again.
"""

from __future__ import annotations

import logging
from collections.abc import Callable, Iterator
from functools import lru_cache
from pathlib import Path
from typing import TYPE_CHECKING, Any

import httpx

from .dumps import DumpIndex, Entry, item_texts, kind_order
from .paged_index import Page, PagedIndex

if TYPE_CHECKING:
    from .paris import ParisMusees

log = logging.getLogger(__name__)

KEY = "paris_index"
#: Works a request, the API's pages being few (a token's day).
PAGE = 100
#: How long one night reads at most (by day it goes on in the background
#: while unfinished, a quarter of an hour at a time).
NIGHT_SECONDS = 90 * 60.0
#: Between two requests.
PAUSE = 2.0
#: The kinds read: what the frame shows (``ParisMusees.kinds``).
TYPES = ("Peinture", "Arts graphiques", "Dessin", "Estampe", "Affiche")

#: The token the readings ask with (Konfiguracja → Źródła dzieł).
_token_value = [""]


def _query(after: str, limit: int) -> str:
    from .paris import FIELDS, ParisMusees

    conditions = [
        '{field: "type", value: "oeuvre"}',
        '{field: "status", value: "1"}',
        '{field: "field_visuels.entity.field_image_libre", value: "1"}',
        ParisMusees._types(TYPES),
        f'{{field: "nid", operator: GREATER_THAN, value: "{int(after or 0)}"}}',
    ]
    return (
        "{ nodeQuery("
        f"offset: 0, limit: {limit}, "
        'sort: [{field: "nid", direction: ASC}], '
        f"filter: {{conjunction: AND, conditions: [{', '.join(conditions)}]}}"
        f") {{ {FIELDS} }} }}"
    )


def pages(http: httpx.Client, since: str = "", token: str = "") -> Iterator[Page]:
    """The works from the one after id ``token`` on, by their ids, a page
    a request (the API has no ``since``: every reading reads them all)."""
    from .paris import ParisMusees

    key = _token_value[0]
    if not key:
        raise RuntimeError("Paris Musées: no token")
    while True:
        resp = http.post(
            ParisMusees.api,
            json={"query": _query(token, PAGE)},
            headers={"auth-token": key},
            timeout=120,
        )
        resp.raise_for_status()
        body = resp.json()
        if body.get("errors"):
            raise ValueError(f"Paris Musées: {body['errors'][0].get('message')}")
        found = (body.get("data") or {}).get("nodeQuery") or {}
        records = [e for e in found.get("entities") or [] if isinstance(e, dict)]
        ids = [int(e["entityId"]) for e in records if str(e.get("entityId") or "").isdigit()]
        last = str(max(ids)) if ids else ""
        # A page may hold fewer works than asked for (the API leaves out
        # what it does not show): only an empty one is the end. On
        # 2026-12-08 a page of 99 ended the reading at 4699 of some 184
        # thousand works.
        size = found.get("count")
        # Its count is of the works from ``token`` on: a page holding them
        # all is the last.
        more = bool(last) and last != token and not (isinstance(size, int) and size <= len(records))
        yield Page(
            records=records,
            token=last if more else "",
            size=size if isinstance(size, int) else None,
        )
        if not more:
            return
        token = last


@lru_cache(maxsize=1)
def _museum() -> ParisMusees:
    from .museums import Access
    from .paris import ParisMusees

    return ParisMusees(None, access=Access(private_use=True))  # type: ignore[arg-type]


def entry(record: dict[str, Any]) -> Entry | None:
    """A work as the index keeps it: the API's record, found by its texts
    and its types (``ParisMusees.kinds``' names)."""
    item = _museum()._map(record)
    if item is None:
        return None
    types = [
        str(((t or {}).get("entity") or {}).get("name") or "")
        for t in record.get("fieldOeuvreTypesObjet") or []
    ]
    record = {**record, "id": item.source_id}
    return Entry(
        id=item.source_id,
        record=record,
        year=item.year,
        highlight=False,
        private=False,  # CC0, the free pictures only
        rank=kind_order(item.classification),
        kinds=[t for t in types if t],
        texts=item_texts(item),
    )


INDEX = PagedIndex(KEY, pages, entry, night_seconds=NIGHT_SECONDS, pause=PAUSE)


def local_index(folder: Path | None) -> DumpIndex | None:
    return INDEX.get(folder) if folder is not None else None


def _take_up(data_dir: Path) -> None:
    """An index ended by a short page (before 1.145.577) becomes a reading
    again, taken up after its last work, and answers no search till whole."""
    import os

    from .paged_index import Store

    live = INDEX.index_path(data_dir)
    if not live.is_file():
        return
    store = Store(live)
    try:
        if store.get("taken_up"):
            return
        row = store.db.execute("SELECT max(CAST(id AS INTEGER)) FROM works").fetchone()
        last = int(row[0] or 0) if row else 0
        size = int(store.get("size") or 0)
        store.set(taken_up="1")
        if last and size > store.count() * 2:
            store.set(token=str(last), read_at=None)
            store.commit()
            store.close()
            INDEX._open.pop(live, None)
            os.replace(live, INDEX.reading_path(data_dir))
            log.info("%s: taken up again after work %d (ended by a short page)", KEY, last)
            return
        store.commit()
    finally:
        store.close()


def read_at_night(
    data_dir: Path, token: str, go: Callable[[], bool], pause: Callable[[float], bool]
) -> int:
    _token_value[0] = token
    _take_up(data_dir)
    return INDEX.read(data_dir, go, pause)


def read_now(
    data_dir: Path, token: str, go: Callable[[], bool], pause: Callable[[float], bool]
) -> bool:
    _token_value[0] = token
    _take_up(data_dir)
    return INDEX.read_now(data_dir, go, pause)
