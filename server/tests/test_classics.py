"""The classics: paintings the world knows, brought in at night (classics.py)."""

from __future__ import annotations

from test_pools import museums as museums

from frame_server import classics as classics_module
from frame_server.classics import KEY, Classics
from frame_server.library import Item, ItemKind


def _commons(n: int) -> Item:
    url = f"https://wmc.invalid/{n % 4}.jpg"
    return Item(
        id=f"wmc:{1000 + n}",
        kind=ItemKind.ARTWORK,
        source="wmc",
        source_id=str(1000 + n),
        title=f"Famous painting {n}",
        artist=f"Famous Painter {n}",
        classification="Painting",
        image_url=url,
        thumb_url=url,
        width=3200,
        height=2400,
        year=1500 + n,
    )


def test_classics_come_in_the_most_known_first_and_known_ones_are_marked(
    museums,
    monkeypatch,
) -> None:
    service = museums
    library = service.library
    have = library.upsert(
        Item(
            id="met:1",
            kind=ItemKind.ARTWORK,
            source="met",
            source_id="1",
            title="The Harvesters",
            artist="Pieter Bruegel the Elder",
            classification="Painting",
            work_qid="Q1",
            pooled=True,
        )
    )
    listed = {
        "Q1": (40, "Bruegel Harvesters.jpg"),
        "Q2": (90, "Famous 2.jpg"),
        "Q3": (12, "Famous 3.jpg"),
        "Q4": (30, ""),  # no picture on Commons
    }
    monkeypatch.setattr(classics_module, "shipped", lambda: listed)
    asked: list[list[str]] = []

    def files(self, names: dict[str, str]) -> dict[str, Item]:
        asked.append(list(names))
        return {q: _commons(int(q[1:])) for q in names}

    monkeypatch.setattr(Classics, "_files", files)
    monkeypatch.setattr(classics_module, "A_NIGHT", 1)
    classics = Classics(library, service.importer)

    marked, brought = classics.at_night()
    assert (marked, brought) == (1, 1)
    assert library.get(have.id).highlight
    assert asked == [["Q2"]]  # the most known first, a night's share
    taken = library.get("wmc:1002")
    assert taken is not None and taken.highlight and taken.work_qid == "Q2" and taken.pooled

    assert classics.at_night() == (0, 1)  # the next night the next one
    assert asked[-1] == ["Q3"]
    assert classics.at_night() == (0, 0)  # Q4 has no picture: left out
    assert sorted(library.get_state(KEY)["done"]) == ["Q1", "Q2", "Q3"]


def test_a_full_catalogue_takes_no_classics(museums, monkeypatch) -> None:
    monkeypatch.setattr(classics_module, "shipped", lambda: {"Q2": (90, "x.jpg")})
    classics = Classics(museums.library, museums.importer, full=lambda: True)
    assert classics.at_night() == (0, 0)
    assert museums.library.get_state(KEY) is None


def test_a_part_of_the_list_cut_off_is_asked_again() -> None:
    import httpx

    from frame_server.classics import QUERIES, read

    whole = (
        "?w\t?n\t?img\n"
        "<http://www.wikidata.org/entity/Q12418>\t146\t"
        "<http://commons.wikimedia.org/wiki/Special:FilePath/Mona%20Lisa.jpg>\n"
        "<http://www.wikidata.org/entity/Q9>\t9\t\n"
    )
    answers = iter([whole[:60], *[whole] * len(QUERIES)])
    asked: list[str] = []

    def handler(request: httpx.Request) -> httpx.Response:
        asked.append(request.url.params["query"])
        return httpx.Response(200, text=next(answers))

    with httpx.Client(transport=httpx.MockTransport(handler)) as http:
        works = read(http, sleep=lambda s: None)
    assert len(asked) == len(QUERIES) + 1 and asked[0] == asked[1]
    assert works == {"Q12418": (146, "Mona Lisa.jpg"), "Q9": (9, "")}


def test_the_list_comes_with_the_server() -> None:
    works = classics_module.shipped()
    assert len(works) > 4000
    assert works["Q12418"][0] > 100 and works["Q12418"][1]  # the Mona Lisa


def test_a_list_wikidata_does_not_give_keeps_the_one_there_is(museums, monkeypatch) -> None:
    import httpx

    listed = {"Q2": (90, "x.jpg")}
    monkeypatch.setattr(classics_module, "shipped", lambda: listed)
    asked: list[int] = []

    def timed_out(http: httpx.Client) -> dict[str, tuple[int, str]]:
        asked.append(1)
        request = httpx.Request("GET", classics_module.SPARQL)
        raise httpx.HTTPStatusError(
            "504", request=request, response=httpx.Response(504, request=request)
        )

    monkeypatch.setattr(classics_module, "read", timed_out)
    now = [classics_module.SHIPPED_AT + 1.0]
    classics = Classics(museums.library, museums.importer, clock=lambda: now[0])
    assert classics._read_again()["works"] == {"Q2": [90, "x.jpg"]}
    assert asked == []  # the list that came is new enough
    now[0] += classics_module.READ_EVERY
    assert classics._read_again()["works"] == {"Q2": [90, "x.jpg"]}
    assert asked == [1]  # asked, failed, kept
    now[0] += 3600.0
    classics._read_again()
    assert asked == [1]  # not asked again the next hour
    now[0] += classics_module.READ_AGAIN_AFTER
    classics._read_again()
    assert asked == [1, 1]


def test_a_new_round_asks_again_for_the_classics_not_in_the_catalogue(museums, monkeypatch) -> None:
    library = museums.library
    listed = {"Q1": (40, "a.jpg"), "Q2": (30, "b.jpg")}
    monkeypatch.setattr(classics_module, "shipped", lambda: listed)
    library.set_state(
        KEY,
        {
            "at": classics_module.SHIPPED_AT,
            "works": {q: [n, f] for q, (n, f) in listed.items()},
            "done": ["Q1", "Q2"],
        },
    )
    library.upsert(Item(id="met:1", source="met", source_id="1", title="A", work_qid="Q1"))
    asked: list[list[str]] = []

    def files(self, names: dict[str, str]) -> dict[str, Item]:
        asked.append(list(names))
        return {}

    monkeypatch.setattr(Classics, "_files", files)
    classics = Classics(library, museums.importer, clock=lambda: classics_module.SHIPPED_AT)
    classics.at_night()
    assert asked == [["Q2"]]  # Q1 is in the catalogue
    classics.at_night()
    assert asked == [["Q2"]]  # once
