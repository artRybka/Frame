"""The collections kept at home that are read a few nights over: Paris
Musées' over its API, the Yale Center for British Art's over OAI-PMH
(Mateusz 2026-12-05: „A może zróbmy to porządnie”, „Yale - a tu nie możemy
zrobić takiego spisu?”)."""

from __future__ import annotations

import json
import shutil
from pathlib import Path
from urllib.parse import parse_qs

import httpx
import pytest
from test_more_museums import PARIS_WORK, _manifest

from frame_server.library import paris_index, ycba_index
from frame_server.library.museums import Access, Discovery, by_artist, walled_off
from frame_server.library.paris import ParisMusees
from frame_server.library.yale import YaleMuseums


def _paris_work(nid: int, author: str = "Courbet, Gustave", kind: str = "Peinture") -> dict:
    work = json.loads(json.dumps(PARIS_WORK))
    work["entityId"] = str(nid)
    work["title"] = f"Oeuvre {nid}"
    work["fieldOeuvreAuteurs"][0]["entity"]["fieldAuteurAuteur"]["entity"]["name"] = author
    work["fieldOeuvreTypesObjet"] = [{"entity": {"name": kind}}]
    return work


def test_paris_musees_is_read_a_few_nights_and_then_answers_at_home(
    tmp_path: Path, monkeypatch: pytest.MonkeyPatch
) -> None:
    monkeypatch.setattr(paris_index, "PAGE", 2)
    works = [
        _paris_work(3),
        _paris_work(7, "Carlu, Jean", "Affiche"),
        _paris_work(9, "Daumier, Honoré", "Estampe"),
        _paris_work(12),
        _paris_work(15, "Carlu, Jean", "Affiche"),
    ]
    asked: list[str] = []

    def answer(request: httpx.Request) -> httpx.Response:
        query = json.loads(request.content)["query"]
        asked.append(query)
        assert request.headers["auth-token"] == "t"
        after = int(query.split('operator: GREATER_THAN, value: "')[1].split('"')[0])
        left = [w for w in works if int(w["entityId"]) > after]
        page = left[: paris_index.PAGE]
        return httpx.Response(
            200, json={"data": {"nodeQuery": {"count": len(left), "entities": page}}}
        )

    def http() -> httpx.Client:
        return httpx.Client(transport=httpx.MockTransport(answer))

    paris_index._token_value[0] = "t"
    index = paris_index.INDEX
    # One page a night (its time spent), taken up where it stopped.
    assert index.read(tmp_path, lambda: True, lambda s: True, seconds=0, http=http()) == 1
    assert paris_index.local_index(tmp_path) is None
    assert index.read(tmp_path, lambda: True, lambda s: True, http=http()) == 2
    assert 'value: "7"' in asked[1] and 'sort: [{field: "nid", direction: ASC}]' in asked[0]
    assert paris_index.local_index(tmp_path) is not None
    assert not index.due(tmp_path)
    # Now asked at home: an artist's works, the draws and a work.
    asked.clear()
    paris = ParisMusees(http(), access=Access(paris_token="t", data_dir=tmp_path))
    total, found = paris.search_kind(by_artist("Jean Carlu"), "poster")
    assert total == 2 and {i.id for i in found} == {"paris:7", "paris:15"}
    assert paris.search_artist("Nobody Here") == (0, [])
    total, found = paris.discover(Discovery(kind="painting"))
    assert total == 2 and {i.id for i in found} == {"paris:3", "paris:12"}
    assert paris.fetch("9") is not None
    assert asked == []
    assert index.state(tmp_path)["works"] == 5


def _lido(number: int, artist: str, kind: str, rights: str = "Public Domain") -> str:
    return f"""
<record><header><identifier>oai:tms.ycba.yale.edu:{number}</identifier></header>
<metadata><lido:lido xmlns:lido="http://www.lido-schema.org">
 <lido:descriptiveMetadata>
  <lido:objectClassificationWrap>
   <lido:objectWorkTypeWrap><lido:objectWorkType><lido:term>{kind}</lido:term></lido:objectWorkType>
   </lido:objectWorkTypeWrap>
   <lido:classificationWrap><lido:classification><lido:term>{kind.title()}</lido:term>
   </lido:classification></lido:classificationWrap>
  </lido:objectClassificationWrap>
  <lido:objectIdentificationWrap><lido:titleWrap><lido:titleSet>
   <lido:appellationValue lido:pref="preferred">Work {number}</lido:appellationValue>
  </lido:titleSet></lido:titleWrap></lido:objectIdentificationWrap>
  <lido:eventWrap><lido:eventSet><lido:event>
   <lido:eventType><lido:term>production</lido:term></lido:eventType>
   <lido:eventActor><lido:actorInRole><lido:actor>
    <lido:nameActorSet>
     <lido:appellationValue lido:pref="preferred">{artist}</lido:appellationValue>
    </lido:nameActorSet>
    <lido:nationalityActor><lido:term>British</lido:term></lido:nationalityActor>
    <lido:vitalDatesActor><lido:earliestDate>1775</lido:earliestDate>
     <lido:latestDate>1851</lido:latestDate></lido:vitalDatesActor>
   </lido:actor></lido:actorInRole></lido:eventActor>
   <lido:eventDate><lido:displayDate>1820</lido:displayDate>
    <lido:date><lido:earliestDate>1820</lido:earliestDate></lido:date></lido:eventDate>
   <lido:eventMaterialsTech>
    <lido:displayMaterialsTech>Watercolor on paper</lido:displayMaterialsTech>
   </lido:eventMaterialsTech>
  </lido:event></lido:eventSet></lido:eventWrap>
 </lido:descriptiveMetadata>
 <lido:administrativeMetadata>
  <lido:rightsWorkWrap><lido:rightsWorkSet><lido:rightsType>
   <lido:conceptID lido:label="copyright">300055598</lido:conceptID><lido:term>{rights}</lido:term>
  </lido:rightsType></lido:rightsWorkSet></lido:rightsWorkWrap>
  <lido:resourceWrap><lido:resourceSet><lido:resourceRepresentation>
   <lido:linkResource>https://manifests.collections.yale.edu/v2/ycba/obj/{number}</lido:linkResource>
  </lido:resourceRepresentation></lido:resourceSet></lido:resourceWrap>
 </lido:administrativeMetadata>
</lido:lido></metadata></record>"""


def _oai(records: str, token: str = "") -> bytes:
    more = f'<resumptionToken completeListSize="3">{token}</resumptionToken>' if token else ""
    return (
        '<?xml version="1.0"?><OAI-PMH xmlns="http://www.openarchives.org/OAI/2.0/">'
        "<responseDate>2026-12-05T08:00:00Z</responseDate>"
        f"<ListRecords>{records}{more}</ListRecords></OAI-PMH>"
    ).encode()


def test_the_ycba_is_read_whole_and_stands_in_for_lux_while_it_rests(
    tmp_path: Path, monkeypatch: pytest.MonkeyPatch
) -> None:
    pages = {
        "ycba:ps": _oai(_lido(7, "J. M. W. Turner", "painting"), "0001:ycba%3Aps:100:lido"),
        "0001:ycba%3Aps:100:lido": _oai(_lido(8, "Someone Living", "painting", "© The Artist")),
        "ycba:pd": _oai(_lido(1656, "J. M. W. Turner", "watercolor")),
    }
    asked: list[dict[str, list[str]]] = []

    def answer(request: httpx.Request) -> httpx.Response:
        if request.url.host == "manifests.collections.yale.edu":
            return httpx.Response(200, json=_manifest("Public Domain"))
        if request.url.host == "lux.collections.yale.edu":
            raise AssertionError("LUX rests")
        params = parse_qs(request.url.query.decode())
        asked.append(params)
        # Its token as it gave it: encoded again it answers 500 (2026-12-05).
        assert "%25" not in request.url.query.decode()
        if "resumptionToken" in params:
            params["resumptionToken"] = [request.url.query.decode().split("resumptionToken=")[1]]
        return httpx.Response(
            200, content=pages[(params.get("resumptionToken") or params["set"])[0]]
        )

    def http() -> httpx.Client:
        return httpx.Client(transport=httpx.MockTransport(answer))

    index = ycba_index.INDEX
    assert index.read(tmp_path, lambda: True, lambda s: True, http=http()) == 3
    assert [p.get("set") or p.get("resumptionToken") for p in asked] == [
        ["ycba:ps"],
        ["0001:ycba%3Aps:100:lido"],
        ["ycba:pd"],
    ]
    found = ycba_index.local_index(tmp_path)
    assert found is not None and found.get("ycba-8") is None  # not in the public domain
    assert index.state(tmp_path)["works"] == 2
    # While LUX rests behind its wall, the YCBA's works are found at home.
    from frame_server.library import yale

    lux = "lux.collections.yale.edu"
    monkeypatch.setattr(yale.guard, "resting", lambda host: 60.0 if host == lux else 0.0)
    source = YaleMuseums(http(), access=Access(data_dir=tmp_path))
    total, works = source.search_artist("Turner")
    assert total == 2 and {w.id for w in works} == {"yale:ycba-7", "yale:ycba-1656"}
    total, works = source.discover(Discovery(kind="drawing"))
    assert total == 1 and works[0].id == "yale:ycba-1656"
    assert source.search("Work 7")[0] == 1
    # And the draws ask Yale again.
    from frame_server.library import museums

    monkeypatch.setattr(museums.guard, "resting", lambda host: 60.0 if host == lux else 0.0)
    assert not walled_off("yale")
    index.folder = None
    assert walled_off("yale")
    # Two months on, what changed since the reading began.
    asked.clear()
    assert index.due(tmp_path, now=10**12)


def test_a_short_rest_is_waited_out_within_the_nights_time(
    tmp_path: Path, monkeypatch: pytest.MonkeyPatch
) -> None:
    # Paris Musées 2026-12-06: its index came up one minute before the end
    # of a ten-minute rest and read nothing till the next night.
    from frame_server.library import hosts

    monkeypatch.setattr(paris_index, "PAGE", 2)
    works = [_paris_work(3), _paris_work(7)]
    rest = [60.0]

    def answer(request: httpx.Request) -> httpx.Response:
        if rest[0]:
            raise hosts.Resting("turned us away", request=request)
        query = json.loads(request.content)["query"]
        after = int(query.split('operator: GREATER_THAN, value: "')[1].split('"')[0])
        page = [w for w in works if int(w["entityId"]) > after]
        return httpx.Response(
            200, json={"data": {"nodeQuery": {"count": len(page), "entities": page}}}
        )

    monkeypatch.setattr(hosts.guard, "resting", lambda host: rest[0])
    waited: list[float] = []

    def pause(seconds: float) -> bool:
        waited.append(seconds)
        rest[0] = 0.0
        return True

    paris_index._token_value[0] = "t"
    http = httpx.Client(transport=httpx.MockTransport(answer))
    assert paris_index.INDEX.read(tmp_path, lambda: True, pause, seconds=600, http=http) == 1
    assert waited[0] == pytest.approx(61.0)
    assert paris_index.local_index(tmp_path) is not None
    # A rest longer than the night's time is not waited for.
    rest[0] = 3600.0
    waited.clear()
    shutil.rmtree(tmp_path)
    tmp_path.mkdir()
    http = httpx.Client(transport=httpx.MockTransport(answer))
    assert paris_index.INDEX.read(tmp_path, lambda: True, pause, seconds=600, http=http) == 0
    assert waited == []


def test_a_failed_page_is_asked_again_within_the_nights_time(
    tmp_path: Path, monkeypatch: pytest.MonkeyPatch
) -> None:
    # Paris Musées 2026-12-08: one 502 ended the night's reading.
    from frame_server.library import hosts, paged_index

    monkeypatch.setattr(paris_index, "PAGE", 2)
    monkeypatch.setattr(hosts.guard, "resting", lambda host: 0.0)
    works = [_paris_work(3), _paris_work(7)]
    failed = [True]

    def answer(request: httpx.Request) -> httpx.Response:
        if failed[0]:
            failed[0] = False
            return httpx.Response(502)
        query = json.loads(request.content)["query"]
        after = int(query.split('operator: GREATER_THAN, value: "')[1].split('"')[0])
        page = [w for w in works if int(w["entityId"]) > after]
        return httpx.Response(
            200, json={"data": {"nodeQuery": {"count": len(page), "entities": page}}}
        )

    waited: list[float] = []
    paris_index._token_value[0] = "t"
    http = httpx.Client(transport=httpx.MockTransport(answer))
    read = paris_index.INDEX.read(
        tmp_path, lambda: True, lambda s: waited.append(s) or True, seconds=600, http=http
    )
    assert read == 1 and waited[0] == paged_index.FAILED_WAIT + 1.0
    assert paris_index.local_index(tmp_path) is not None


def test_a_short_page_is_no_end_and_an_index_ended_by_one_is_taken_up(
    tmp_path: Path, monkeypatch: pytest.MonkeyPatch
) -> None:
    # Paris Musées 2026-12-08: a page of 99 ended the reading at 4699 works.
    from frame_server.library.paged_index import Store

    monkeypatch.setattr(paris_index, "PAGE", 3)
    works = [_paris_work(n) for n in (3, 5, 7, 9, 11, 13)]
    short = {5}  # the API leaves one out of the page after 5

    def answer(request: httpx.Request) -> httpx.Response:
        query = json.loads(request.content)["query"]
        after = int(query.split('operator: GREATER_THAN, value: "')[1].split('"')[0])
        page = [w for w in works if int(w["entityId"]) > after][: paris_index.PAGE]
        if after in short:
            page = page[:-1]
        left = len([w for w in works if int(w["entityId"]) > after])
        return httpx.Response(200, json={"data": {"nodeQuery": {"count": left, "entities": page}}})

    paris_index._token_value[0] = "t"
    http = httpx.Client(transport=httpx.MockTransport(answer))
    paris_index.INDEX.read(tmp_path, lambda: True, lambda s: True, seconds=600, http=http)
    index = paris_index.local_index(tmp_path)
    assert index is not None
    live = paris_index.INDEX.index_path(tmp_path)
    store = Store(live)
    assert store.count() == 6
    # An index of before: ended at work 5, its last page saying 40 more.
    for n in (7, 9, 11, 13):
        store.remove(str(n))
    store.set(size="40")
    store.commit()
    store.close()
    paris_index._take_up(tmp_path)
    assert not live.is_file() and paris_index.INDEX.due(tmp_path)
    http = httpx.Client(transport=httpx.MockTransport(answer))
    paris_index.INDEX.read(tmp_path, lambda: True, lambda s: True, seconds=600, http=http)
    store = Store(live)
    assert store.count() == 6 and store.get("taken_up") == "1"
    store.close()
    paris_index._take_up(tmp_path)
    assert live.is_file()


def test_a_work_the_api_cannot_give_is_passed_over(
    tmp_path: Path, monkeypatch: pytest.MonkeyPatch
) -> None:
    # Paris Musées 2026-12-11 to 15: every page after work 123 896 failed
    # (502, "Internal server error") and the reading stood four days.
    from frame_server.library import hosts

    monkeypatch.setattr(paris_index, "PAGE", 3)
    monkeypatch.setattr(paris_index, "SMALL", 2)
    monkeypatch.setattr(paris_index, "_failed", {})
    monkeypatch.setattr(paris_index, "_step", [0, 0])
    monkeypatch.setattr(paris_index, "PAUSE", 0.0)
    monkeypatch.setattr(hosts.guard, "resting", lambda host: 0.0)
    works = [_paris_work(n) for n in (3, 5, 7, 9, 11, 13, 15)]
    broken = {9, 11}  # close together, as on 2026-12-16
    asked: list[tuple[int, int, bool]] = []

    def answer(request: httpx.Request) -> httpx.Response:
        query = json.loads(request.content)["query"]
        after = int(query.split('operator: GREATER_THAN, value: "')[1].split('"')[0])
        limit = int(query.split("limit: ")[1].split(",")[0])
        ids_only = "title" not in query
        asked.append((after, limit, ids_only))
        left = [w for w in works if int(w["entityId"]) > after]
        page = left[:limit]
        if not ids_only and any(int(w["entityId"]) in broken for w in page):
            if after % 2:
                return httpx.Response(502)
            return httpx.Response(200, json={"errors": [{"message": "Internal server error"}]})
        if ids_only:
            page = [{"entityId": w["entityId"]} for w in page]
        return httpx.Response(
            200, json={"data": {"nodeQuery": {"count": len(left), "entities": page}}}
        )

    paris_index._token_value[0] = "t"
    http = httpx.Client(transport=httpx.MockTransport(answer))
    # One failure is waited for, the second goes to small pages; then
    # every broken work is passed over within the same reading.
    reads = 0
    while paris_index.local_index(tmp_path) is None and reads < 3:
        paris_index.INDEX.read(tmp_path, lambda: True, lambda s: True, seconds=600, http=http)
        reads += 1
    assert reads <= 2
    index = paris_index.local_index(tmp_path)
    assert index is not None
    from frame_server.library.paged_index import Store

    store = Store(paris_index.INDEX.index_path(tmp_path))
    try:
        kept = {int(r[0]) for r in store.db.execute("SELECT id FROM works")}
    finally:
        store.close()
    assert kept == {3, 5, 7, 13, 15}
    # Small pages, then the work alone, then only its id were asked for.
    assert (7, 2, False) in asked and (7, 1, False) in asked and (7, 1, True) in asked


def test_an_error_in_an_answer_is_waited_for_like_a_failed_page(
    tmp_path: Path, monkeypatch: pytest.MonkeyPatch
) -> None:
    # Paris Musées 2026-12-16: an "Internal server error" in a 200 answer
    # ended the reading for an hour.
    from frame_server.library import hosts, paged_index

    monkeypatch.setattr(paris_index, "PAGE", 2)
    monkeypatch.setattr(paris_index, "_failed", {})
    monkeypatch.setattr(paris_index, "_step", [0, 0])
    monkeypatch.setattr(hosts.guard, "resting", lambda host: 0.0)
    works = [_paris_work(3), _paris_work(7)]
    failed = [True]

    def answer(request: httpx.Request) -> httpx.Response:
        if failed[0]:
            failed[0] = False
            return httpx.Response(200, json={"errors": [{"message": "Internal server error"}]})
        query = json.loads(request.content)["query"]
        after = int(query.split('operator: GREATER_THAN, value: "')[1].split('"')[0])
        page = [w for w in works if int(w["entityId"]) > after]
        return httpx.Response(
            200, json={"data": {"nodeQuery": {"count": len(page), "entities": page}}}
        )

    waited: list[float] = []
    paris_index._token_value[0] = "t"
    http = httpx.Client(transport=httpx.MockTransport(answer))
    read = paris_index.INDEX.read(
        tmp_path, lambda: True, lambda s: waited.append(s) or True, seconds=600, http=http
    )
    assert read == 1 and waited[0] == paged_index.FAILED_WAIT + 1.0
    assert paris_index.local_index(tmp_path) is not None
