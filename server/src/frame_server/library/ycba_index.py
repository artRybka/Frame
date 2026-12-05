"""The Yale Center for British Art's collection kept at home, read over
its OAI-PMH endpoint (Mateusz 2026-12-05: „Yale - a tu nie możemy zrobić
takiego spisu?”).

Yale's LUX, which searches every Yale collection, answers servers with AWS
WAF's challenge since 2026-11-29, which is not ours to get round
(``hosts.walled``). The YCBA publishes its catalogue for harvest in bulk
(LIDO over OAI-PMH, https://britishart.yale.edu/collections-data-sharing):
its paintings and its prints and drawings, a hundred records a request,
read a few hours a night until whole and taken up again where they
stopped (``paged_index``), then every two months what changed. A record
names the work's IIIF manifest, as LUX's do; the manifest still gives the
picture (``YaleMuseums.fetch``). So while LUX rests the YCBA's works are
searched, asked for by artist and drawn at home; the Yale University Art
Gallery's, which publishes no such list, still come through Wikidata.
"""

from __future__ import annotations

import logging
import re
from collections.abc import Callable, Iterator
from pathlib import Path
from typing import Any
from xml.etree import ElementTree

import httpx

from .dumps import DumpIndex, Entry, kind_order
from .paged_index import Page, PagedIndex, PlaceLost

log = logging.getLogger(__name__)

KEY = "ycba"
OAI = "https://harvester-bl.britishart.yale.edu/oaicatmuseum/OAIHandler"
#: The sets read: paintings (and sculpture), prints and drawings.
SETS = ("ycba:ps", "ycba:pd")
#: How long one night reads at most.
NIGHT_SECONDS = 60 * 60.0
#: Between two requests (no rates published; one at a time).
PAUSE = 1.0
#: A token standing for the start of a set, not the endpoint's own.
_SET = "set="

_NS = {"oai": "http://www.openarchives.org/OAI/2.0/", "lido": "http://www.lido-schema.org"}
_LIDO = "{http://www.lido-schema.org}"
_MANIFEST = re.compile(r"manifests\.collections\.yale\.edu/(?:v\d/)?ycba/obj/(\d+)")


def _texts(node: ElementTree.Element | None, path: str) -> list[str]:
    if node is None:
        return []
    return [t for e in node.findall(path, _NS) if (t := " ".join((e.text or "").split()))]


def _first(node: ElementTree.Element | None, path: str) -> str:
    found = _texts(node, path)
    return found[0] if found else ""


def record(lido: ElementTree.Element) -> dict[str, Any] | None:
    """What of a LIDO record is kept: the manifest's id (``ycba-7``), and
    what the index finds the work by; None for one not in the public
    domain or with no manifest."""
    links = " ".join(_texts(lido, ".//lido:linkResource"))
    found = _MANIFEST.search(links)
    if not found:
        return None
    rights = [
        _texts(s, ".//lido:rightsType/lido:term")
        for s in lido.findall(".//lido:rightsWorkSet", _NS)
        if any(
            c.get(f"{_LIDO}label") == "copyright"
            for c in s.findall("lido:rightsType/lido:conceptID", _NS)
        )
    ]
    if not any("Public Domain" in r for r in rights):
        return None
    production = next(
        (
            e
            for e in lido.findall(".//lido:event", _NS)
            if _first(e, "lido:eventType/lido:term") == "production"
        ),
        None,
    )
    actor = production.find(".//lido:actor", _NS) if production is not None else None
    names = (
        actor.findall("lido:nameActorSet/lido:appellationValue", _NS) if actor is not None else []
    )
    artist = next(
        (" ".join((n.text or "").split()) for n in names if n.get(f"{_LIDO}pref") == "preferred"),
        "",
    )
    born = _first(actor, "lido:vitalDatesActor/lido:earliestDate")
    died = _first(actor, "lido:vitalDatesActor/lido:latestDate")
    year = _first(production, "lido:eventDate/lido:date/lido:earliestDate")
    titles = lido.findall(".//lido:titleSet/lido:appellationValue", _NS)
    title = next(
        (" ".join((t.text or "").split()) for t in titles if t.get(f"{_LIDO}pref") == "preferred"),
        "",
    )
    return {
        "id": f"ycba-{found.group(1)}",
        "title": title,
        "artist": "" if artist.casefold().startswith("unknown") else artist,
        "bio": f"{born}–{died}" if born.isdigit() and died.isdigit() and born != "0" else "",
        "date": _first(production, "lido:eventDate/lido:displayDate"),
        "year": int(year) if re.fullmatch(r"-?\d{1,4}", year) else None,
        "kinds": [
            k.casefold()
            for k in dict.fromkeys(
                [
                    *_texts(lido, ".//lido:classification/lido:term"),
                    *_texts(lido, ".//lido:objectWorkType/lido:term"),
                ]
            )
        ],
        "medium": _first(lido, ".//lido:displayMaterialsTech"),
        "subjects": _texts(lido, ".//lido:subjectConcept/lido:term")[:12],
        "place": _first(actor, "lido:nationalityActor/lido:term"),
    }


def parse(body: bytes) -> Page:
    """One ``ListRecords`` answer."""
    root = ElementTree.fromstring(body)
    page = Page(answered=(root.findtext("oai:responseDate", "", _NS) or "")[:10])
    error = root.find("oai:error", _NS)
    if error is not None:
        if error.get("code") == "noRecordsMatch":
            return page
        if error.get("code") == "badResumptionToken":
            raise PlaceLost(f"OAI-PMH: {(error.text or '').strip()}")
        raise ValueError(f"OAI-PMH {error.get('code')}: {(error.text or '').strip()}")
    listed = root.find("oai:ListRecords", _NS)
    if listed is None:
        raise ValueError("OAI-PMH: no ListRecords in the answer")
    for entry in listed.findall("oai:record", _NS):
        header = entry.find("oai:header", _NS)
        lido = entry.find("oai:metadata/lido:lido", _NS)
        kept = record(lido) if lido is not None and header is not None else None
        if kept is not None and header is not None and header.get("status") != "deleted":
            page.records.append(kept)
        elif lido is not None:
            links = " ".join(_texts(lido, ".//lido:linkResource"))
            if gone := _MANIFEST.search(links):
                page.gone.append(f"ycba-{gone.group(1)}")
    token = listed.find("oai:resumptionToken", _NS)
    if token is not None:
        page.token = (token.text or "").strip()
        size = token.get("completeListSize")
        page.size = int(size) if size and size.isdigit() else None
    return page


def pages(http: httpx.Client, since: str = "", token: str = "") -> Iterator[Page]:
    """Each set's pages in turn, from ``token`` (the endpoint's, or the
    start of a set: ``set=…``), changed ``since`` when given."""
    while True:
        if token and not token.startswith(_SET):
            params = {"verb": "ListRecords", "resumptionToken": token}
            at = next((s for s in SETS if s.replace(":", "%3A") in token), SETS[0])
        else:
            at = token[len(_SET) :] if token else SETS[0]
            params = {"verb": "ListRecords", "metadataPrefix": "lido", "set": at}
            if since:
                params["from"] = since
        if "resumptionToken" in params:
            # The endpoint reads its token as it gave it ("ycba%3Aps"):
            # sent encoded again ("%253A") it answers 500 (2026-12-05).
            url = f"{OAI}?verb=ListRecords&resumptionToken={token}"
            resp = http.get(url, timeout=300)
        else:
            resp = http.get(OAI, params=params, timeout=300)
        resp.raise_for_status()
        page = parse(resp.content)
        if not page.token and at != SETS[-1]:
            page.token = _SET + SETS[SETS.index(at) + 1]
        yield page
        if not page.token:
            return
        token = page.token


#: The kinds the index finds works by (``YaleMuseums.kinds``' names).
KINDS: dict[str, tuple[str, ...]] = {
    "painting": ("painting",),
    "drawing": ("drawing", "watercolor", "drawing & watercolor"),
    "print": ("print", "prints"),
    "poster": ("poster",),
    "sculpture": ("sculpture",),
}
PICTURES = ("painting", "drawing", "watercolor", "drawing & watercolor", "print", "prints")


def entry(kept: dict[str, Any]) -> Entry | None:
    kinds = [str(k) for k in kept.get("kinds") or []]
    shown = " ".join(kinds)
    return Entry(
        id=str(kept["id"]),
        record=kept,
        year=kept.get("year"),
        highlight=False,
        private=False,  # the public domain only
        rank=kind_order(shown),
        kinds=kinds,
        texts={
            "title": str(kept.get("title") or ""),
            "artist": " ".join((str(kept.get("artist") or ""), str(kept.get("bio") or ""))),
            "tags": " ".join(kept.get("subjects") or []),
            "place": str(kept.get("place") or ""),
            "medium": str(kept.get("medium") or ""),
            "kind": shown,
            "about": "",
        },
    )


INDEX = PagedIndex(KEY, pages, entry, night_seconds=NIGHT_SECONDS, pause=PAUSE)


def local_index(folder: Path | None) -> DumpIndex | None:
    return INDEX.get(folder) if folder is not None else None


def read_at_night(data_dir: Path, go: Callable[[], bool], pause: Callable[[float], bool]) -> int:
    return INDEX.read(data_dir, go, pause)


def read_now(data_dir: Path, go: Callable[[], bool], pause: Callable[[float], bool]) -> bool:
    return INDEX.read_now(data_dir, go, pause)
