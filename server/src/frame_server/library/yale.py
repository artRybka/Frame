"""Yale's art museums through LUX: the Yale Center for British Art and the
Yale University Art Gallery.

LUX searches every Yale collection and answers with record ids only; each
object's record names its IIIF manifest, and the manifest holds what the
frame needs (title, creator, date, medium, the picture in full size) and the
museum's copyright statement. Only works it calls "Public Domain" are taken.
A work's id is its manifest's path: ``ycba-34`` for ``ycba/obj/34``.
"""

from __future__ import annotations

import json
import re
from concurrent.futures import ThreadPoolExecutor
from typing import Any, ClassVar
from urllib.parse import urlsplit

import httpx

from . import ycba_index
from .dates import text_year
from .dumps import DumpIndex
from .dumps import match as dump_words
from .hosts import Resting, as_asked, guard, read_json
from .models import Item
from .museums import Discovery, Museum
from .records import Records, records

MANIFESTS = "https://manifests.collections.yale.edu"
#: Collections whose works are taken (LUX also holds books and specimens).
MUSEUMS = ("ycba", "yuag")
#: LUX object records, by their address: the manifest path each names (kept
#: a year: it does not change), so a page of results is one request.
LUX_RECORDS = "yale-lux"
PATH_DAYS = 365


class YaleMuseums(Museum):
    key = "yale"
    name = "Yale"
    api = "https://lux.collections.yale.edu/api/search/item"
    #: Two requests per work.
    page_size = 24
    kinds: ClassVar[dict[str, tuple[str, ...]]] = {
        "painting": ("paintings",),
        "drawing": ("drawings",),
        "print": ("prints",),
        "poster": ("posters",),
        "photograph": ("photographs",),
        "sculpture": ("sculpture",),
    }
    pictures = ("paintings", "drawings", "prints")

    @staticmethod
    def _text(value: Any) -> str:
        if isinstance(value, dict):
            values: list[Any] = (
                value.get("en") or value.get("none") or next(iter(value.values()), [])
            )
            return "; ".join(str(v) for v in values)
        return str(value or "")

    def _map(self, source_id: str, m: dict[str, Any]) -> Item | None:
        meta = {
            self._text(e.get("label")): self._text(e.get("value")) for e in m.get("metadata") or []
        }
        if meta.get("Copyright Statement", "").strip().lower() != "public domain":
            return None
        try:
            canvas = m["items"][0]
            body = canvas["items"][0]["items"][0]["body"]
            service = body["service"][0]
        except (KeyError, IndexError, TypeError):
            return None
        iiif = str(service.get("@id") or service.get("id") or "").rstrip("/")
        if not iiif:
            return None
        creator = meta.get("Creator(s)") or meta.get("Creator") or ""
        creator = re.sub(r"^[A-Z][\w ]*:\s*", "", creator.split(";")[0]).strip()
        bio = ""
        bracket = re.match(r"^(.*?)\s*\((.*)\)\s*$", creator)
        if bracket:
            creator, bio = bracket.group(1), bracket.group(2)
        else:  # "J. M. W. Turner, born in London, ...", "John Buckler FSA, 1770–1851"
            creator = creator.split(", born")[0]
            dated = re.match(r"^(.*?),\s*(\d{4}\s*[–-]\s*\d{4})$", creator)
            if dated:
                creator, bio = dated.group(1), dated.group(2)
        title = meta.get("Title") or self._text(m.get("label"))
        date = meta.get("Date") or ""
        if not date:
            found = re.search(r",\s*([^,]*\d{3,4}[^,]*)$", self._text(m.get("label")))
            date = found.group(1).strip() if found else ""
        year = re.search(r"-?\d{3,4}", date)
        # "1401–1391 B.C.": before Christ, which the bare number is not.
        before_christ = text_year(date) if re.search(r"B\.\s?C", date) else None
        homepage = (m.get("homepage") or [{}])[0].get("id") or ""
        width = canvas.get("width")
        return self._item(
            source_id,
            title=title,
            artist=creator,
            artist_bio=bio,
            date_text=date,
            year=before_christ
            if before_christ is not None
            else int(year.group(0))
            if year
            else None,
            medium=meta.get("Medium", ""),
            classification=meta.get("Classification") or meta.get("Collection", ""),
            culture=meta.get("Culture", ""),
            credit=", ".join(
                p
                for p in (
                    meta.get("Institution"),
                    meta.get("Credit Line") or meta.get("Creditline"),
                )
                if p
            ),
            license="Public Domain",
            url=str(homepage),
            museum=meta.get("Institution") or self.name,
            description=meta.get("Alternative Text", ""),
            image_url=f"{iiif}/full/!2560,2560/0/default.jpg",
            thumb_url=f"{iiif}/full/{'full' if width and width <= 600 else '600,'}/0/default.jpg",
            width=width,
            height=canvas.get("height"),
        )

    def _item(self, source_id: str, **fields: Any) -> Item:
        museum = fields.pop("museum", self.name)
        item = super()._item(source_id, **fields)
        return item.model_copy(update={"museum": museum})

    def _kept(self) -> Records | None:
        return records(self.access.data_dir) if self.access.data_dir else None

    def _manifest(self, record: str) -> str | None:
        """The manifest path (``ycba/obj/34``) of a LUX object record; which
        manifest a record names does not change (library/records.py)."""
        kept = self._kept()
        if kept is not None:
            known, path = kept.get(LUX_RECORDS, record, days=PATH_DAYS)
            if known:
                return str(path) if path else None
        resp = self.http.get(record)
        if resp.status_code == 404:
            return None
        resp.raise_for_status()
        found = re.search(rf"{MANIFESTS}/(?:v\d/)?((?:{'|'.join(MUSEUMS)})/obj/\d+)", resp.text)
        path = found.group(1) if found else ""
        if kept is not None:
            kept.put(LUX_RECORDS, record, path)
        return path or None

    def _one(self, record: str) -> Item | None:
        path = self._manifest(record)
        return self.fetch(path.replace("/obj/", "-")) if path else None

    def _search(self, terms: list[dict[str, Any]], limit: int, page: int) -> tuple[int, list[Item]]:
        query = {"AND": [*terms, {"hasDigitalImage": 1}]}
        resp = self.http.get(
            self.api,
            params={"q": json.dumps(query), "page": page, "pageLength": limit},
        )
        resp.raise_for_status()
        body = read_json(resp)
        total = int(((body.get("partOf") or [{}])[0]).get("totalItems") or 0)
        records = [o["id"] for o in body.get("orderedItems") or [] if o.get("id")]
        items: list[Item] = []
        with ThreadPoolExecutor(4) as pool:
            for result in pool.map(as_asked(self._safe), records):
                if isinstance(result, Resting):
                    raise result
                if isinstance(result, Item):
                    items.append(result)
        return total, items

    def _safe(self, record: str) -> Item | Exception | None:
        try:
            return self._one(record)
        except Resting as err:
            return err
        except httpx.HTTPError:
            return None

    def _kinds(self, names: tuple[str, ...]) -> dict[str, Any]:
        if len(names) == 1:
            return {"classification": {"name": names[0]}}
        return {"OR": [{"classification": {"name": n}} for n in names]}

    # -- the YCBA's catalogue kept at home, while LUX rests (ycba_index.py) ----

    def _index(self) -> DumpIndex | None:
        return ycba_index.local_index(self.access.data_dir)

    @classmethod
    def stands_in(cls) -> bool:
        """Whether the YCBA's catalogue kept at home answers while LUX
        rests behind its wall: the draws ask Yale then too."""
        return ycba_index.INDEX.ready()

    def _at_home_now(self) -> DumpIndex | None:
        """The YCBA's index, while LUX rests (behind AWS's challenge)."""
        host = urlsplit(self.api).hostname or ""
        return self._index() if guard.resting(host) > 0 else None

    def _from_index_search(
        self,
        index: DumpIndex,
        words: str = "",
        *,
        limit: int,
        page: int,
        kinds: tuple[str, ...] = ycba_index.PICTURES,
        **filters: Any,
    ) -> tuple[int, list[Item]]:
        """A page of the index's works, each read from its manifest."""
        total, found = index.search(
            words,
            kinds=kinds,
            private_use=True,
            offset=(page - 1) * limit,
            limit=limit,
            **filters,
        )
        ids = [str(r.get("id") or "") for r in found]
        items: list[Item] = []
        with ThreadPoolExecutor(4) as pool:
            for result in pool.map(as_asked(self._fetched), ids):
                if isinstance(result, Resting):
                    raise result
                if isinstance(result, Item):
                    items.append(result)
        return total, items

    def _fetched(self, source_id: str) -> Item | Exception | None:
        try:
            return self.fetch(source_id)
        except Resting as err:
            return err
        except httpx.HTTPError:
            return None

    def search_by(
        self, artist: str, words: str = "", limit: int = 20, page: int = 1
    ) -> tuple[int, list[Item]]:
        """Works by ``artist``: in the YCBA's catalogue kept at home while
        LUX rests (by its author), else the name among LUX's words."""
        index = self._at_home_now()
        if index is None or not dump_words(artist):
            return self.search(" ".join(w for w in (words, artist) if w), limit, page)
        also: list[tuple[str, tuple[str, ...]]] = [(artist, ("artist",))]
        return self._from_index_search(index, words, limit=limit, page=page, also=also)

    def search(self, query: str, limit: int = 20, page: int = 1) -> tuple[int, list[Item]]:
        index = self._at_home_now()
        if index is not None and dump_words(query):
            return self._from_index_search(index, query, limit=limit, page=page)
        terms: list[dict[str, Any]] = [self._kinds(self.pictures)]
        if query.strip():
            terms.insert(0, {"text": query.strip()})
        return self._search(terms, limit, page)

    def discover(self, spec: Discovery, limit: int = 20, page: int = 1) -> tuple[int, list[Item]]:
        if spec.highlight or (spec.kind != "any" and spec.kind not in self.kinds):
            return 0, []
        index = self._at_home_now()
        if index is not None and not spec.style.strip():
            return self._from_index_search(
                index,
                limit=limit,
                page=page,
                kinds=ycba_index.KINDS.get(spec.kind, ycba_index.PICTURES),
                year_from=spec.year_from,
                year_to=spec.year_to,
            )
        terms: list[dict[str, Any]] = [self._kinds(self.kinds.get(spec.kind, self.pictures))]
        if spec.style.strip():
            terms.insert(0, {"text": spec.style.strip()})
        if spec.year_from is not None:
            terms.append(
                {"producedDate": f"{spec.year_from:04d}-01-01T00:00:00.000Z", "_comp": ">="}
            )
        if spec.year_to is not None:
            terms.append({"producedDate": f"{spec.year_to:04d}-12-31T23:59:59.999Z", "_comp": "<="})
        return self._search(terms, limit, page)

    def fetch(self, source_id: str) -> Item | None:
        museum, _, number = source_id.partition("-")
        if museum not in MUSEUMS or not number.isdigit():
            return None
        kept = self._kept()
        if kept is not None:
            found, manifest = kept.get(self.key, source_id)
            if found:
                return None if manifest is None else self._map(source_id, manifest)
        resp = self.http.get(f"{MANIFESTS}/{museum}/obj/{number}")
        if resp.status_code == 404:
            if kept is not None:
                kept.put(self.key, source_id, None)
            return None
        resp.raise_for_status()
        manifest = read_json(resp)
        if kept is not None and isinstance(manifest, dict):
            kept.put(self.key, source_id, manifest)
        return self._map(source_id, manifest)
