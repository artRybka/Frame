"""Rests of the hosts that turned us away, after the NAS's log of 2026-11-07:
kept across restarts, longer for a wall that comes back, and a break for a
host answering only server errors."""

from __future__ import annotations

import json
from pathlib import Path

import httpx
import pytest

from frame_server.library import loc_index
from frame_server.library.hosts import (
    ASKED_NOW,
    FAIL_STREAK,
    FAILING_MAX,
    FAILING_REST,
    PROBE_EVERY,
    REST,
    SILENT_STREAK,
    HostGuard,
    Resting,
    asking_for,
    read_json,
)
from frame_server.library.policy import DAY

CHALLENGE = httpx.Headers({"server": "cloudflare", "cf-mitigated": "challenge"})
LOC = "https://www.loc.gov/collections/prokudin-gorskii/?fo=json"
SMK = "https://api.smk.dk/api/v1/art/search/?keys=x"
MNK = "https://cdn-zbiory.mnk.pl/upload/cache/multimedia_big/1.jpg"
MNK_ORIGINAL = "https://cdn-zbiory.mnk.pl/upload/multimedia/1.jpg"
LUX = "https://lux.collections.yale.edu/api/search/item?q=x"


class Clocks:
    """A monotonic clock and a wall clock moving together."""

    def __init__(self) -> None:
        self.now = 1000.0
        self.day = 1_800_000_000.0

    def tick(self, seconds: float) -> None:
        self.now += seconds
        self.day += seconds


def _guard(clocks: Clocks, pace: dict[str, float]) -> HostGuard:
    guard = HostGuard(pace)
    guard.clock = lambda: clocks.now
    guard.wall = lambda: clocks.day
    guard.sleep = clocks.tick
    return guard


def _client(guard: HostGuard, answer: list[httpx.Response], sent: list[str]) -> httpx.Client:
    def handler(request: httpx.Request) -> httpx.Response:
        sent.append(str(request.url))
        resp = answer[0]
        return httpx.Response(resp.status_code, headers=resp.headers, content=resp.content)

    return httpx.Client(transport=httpx.MockTransport(handler), event_hooks=guard.hooks())


def test_a_rest_outlives_a_restart(tmp_path: Path) -> None:
    """Each update of the server asked the LoC at once, and each request
    during its block started the hour again (2026-11-07)."""
    clocks = Clocks()
    path = tmp_path / "rests.json"
    guard = _guard(clocks, {"www.loc.gov": 0.0})
    guard.keep_rests(path)
    sent: list[str] = []
    walled = [httpx.Response(403, headers=CHALLENGE)]
    with _client(guard, walled, sent) as http, pytest.raises(Resting):
        http.get(LOC)
    assert guard.resting("www.loc.gov") == pytest.approx(DAY)
    # Ten minutes on the server starts again, with another monotonic clock.
    clocks.tick(600)
    clocks.now = 5.0
    again = _guard(clocks, {"www.loc.gov": 0.0})
    again.keep_rests(path)
    assert again.resting("www.loc.gov") == pytest.approx(DAY - 600)
    with _client(again, [httpx.Response(200)], sent) as http:
        with pytest.raises(Resting):
            http.get(LOC)
        # No request a minute to see either: the LoC's block is fixed.
        clocks.tick(PROBE_EVERY)
        with pytest.raises(Resting):
            http.get(LOC)
    assert len(sent) == 1


def test_a_wall_soon_after_the_last_rests_twice_as_long(tmp_path: Path) -> None:
    """The AIC let us in after each rest and turned us away again within
    minutes, eight times in a day: the rest started afresh every time."""
    clocks = Clocks()
    guard = _guard(clocks, {"api.smk.dk": 0.0})
    guard.keep_rests(tmp_path / "rests.json")
    answer = [httpx.Response(403, headers=CHALLENGE)]
    sent: list[str] = []
    with _client(guard, answer, sent) as http:
        with pytest.raises(Resting):
            http.get(SMK)
        assert guard.resting("api.smk.dk") == pytest.approx(REST)
        clocks.tick(REST + 1)
        answer[0] = httpx.Response(200)
        assert http.get(SMK).status_code == 200
        assert guard.resting("api.smk.dk") == 0
        # Walled again ten minutes later: half an hour.
        clocks.tick(600)
        answer[0] = httpx.Response(403, headers=CHALLENGE)
        with pytest.raises(Resting):
            http.get(SMK)
        assert guard.resting("api.smk.dk") == pytest.approx(2 * REST)
        # A wall a day later starts from a quarter of an hour again.
        clocks.tick(24 * 3600)
        answer[0] = httpx.Response(200)
        assert http.get(SMK).status_code == 200
        answer[0] = httpx.Response(403, headers=CHALLENGE)
        with pytest.raises(Resting):
            http.get(SMK)
        assert guard.resting("api.smk.dk") == pytest.approx(REST)


def test_a_host_answering_only_errors_gets_a_break() -> None:
    """MNK's picture server answered 502 to two requests in three and was
    asked on and on (2026-11-07)."""
    clocks = Clocks()
    guard = _guard(clocks, {})
    answer = [httpx.Response(502)]
    sent: list[str] = []
    with _client(guard, answer, sent) as http:
        for _ in range(FAIL_STREAK):
            assert http.get(MNK).status_code == 502
        with pytest.raises(Resting):
            http.get(MNK)
        assert len(sent) == FAIL_STREAK
        assert guard.resting("cdn-zbiory.mnk.pl/upload/cache") == pytest.approx(FAILING_REST)
        # Not asked during the break; after it, it answers, and the break ends.
        clocks.tick(FAILING_REST - 1)
        with pytest.raises(Resting):
            http.get(MNK)
        clocks.tick(1)
        answer[0] = httpx.Response(200)
        assert http.get(MNK).status_code == 200
        assert guard.resting("cdn-zbiory.mnk.pl/upload/cache") == 0
        # Errors here and there don't add up to a break.
        for n in range(3 * FAIL_STREAK):
            answer[0] = httpx.Response(502 if n % 2 else 200)
            http.get(MNK)
        assert guard.resting("cdn-zbiory.mnk.pl/upload/cache") == 0


def test_a_museum_answering_no_json_gets_a_break_too() -> None:
    """Yale's LUX answered its searches with something that was no JSON,
    under a status that said all was well, 1 100 times in eight days
    (2026-11-23…30): each a warning, and the next page asked all the same.
    What an answer holds counts, not its status alone."""
    clocks = Clocks()
    guard = _guard(clocks, {})
    page = httpx.Response(200, headers={"content-type": "text/html"}, content=b"<html>Soon</html>")
    answer = [page]
    sent: list[str] = []
    part = "lux.collections.yale.edu/api/search"
    with _client(guard, answer, sent) as http:
        for _ in range(FAIL_STREAK):
            with pytest.raises(httpx.DecodingError, match="answered 200 with no JSON") as told:
                read_json(http.get(LUX), guard)
            assert "text/html" in str(told.value) and "Soon" in str(told.value)
        with pytest.raises(Resting):  # left alone: nothing is sent
            http.get(LUX)
        assert len(sent) == FAIL_STREAK
        assert guard.resting(part) == pytest.approx(FAILING_REST)
        # Still no JSON at the first request after the break: twice as long.
        clocks.tick(FAILING_REST)
        with pytest.raises(httpx.DecodingError):
            read_json(http.get(LUX), guard)
        assert guard.resting(part) == pytest.approx(2 * FAILING_REST)
        # Its JSON again: read, and asked as before.
        clocks.tick(2 * FAILING_REST)
        answer[0] = httpx.Response(200, json={"orderedItems": []})
        assert read_json(http.get(LUX), guard) == {"orderedItems": []}
        assert guard.resting(part) == 0
        # A page now and then among its answers adds up to no break.
        for n in range(3 * FAIL_STREAK):
            answer[0] = page if n % 2 else httpx.Response(200, json={})
            try:
                read_json(http.get(LUX), guard)
            except httpx.DecodingError:
                continue
        assert guard.resting(part) == 0 and len(sent) == 4 * FAIL_STREAK + 2


def test_failing_originals_rest_longer_each_time_and_spare_the_thumbnails() -> None:
    """MNK's originals answered only 502 for three days from 2026-11-07,
    its thumbnails mostly came: each thumbnail ended the originals' break,
    and ten more 502s started the next (~1600 in three days)."""
    clocks = Clocks()
    guard = _guard(clocks, {})
    sent: list[str] = []

    def answer(request: httpx.Request) -> httpx.Response:
        sent.append(str(request.url))
        return httpx.Response(502 if "/upload/multimedia/" in request.url.path else 200)

    client = httpx.Client(transport=httpx.MockTransport(answer), event_hooks=guard.hooks())
    with client as http:
        for _ in range(FAIL_STREAK):
            assert http.get(MNK_ORIGINAL).status_code == 502
        # The originals rest; the thumbnails come as before.
        with pytest.raises(Resting):
            http.get(MNK_ORIGINAL)
        assert http.get(MNK).status_code == 200
        with pytest.raises(Resting):
            http.get(MNK_ORIGINAL)
        rests = [FAILING_REST]
        # The first original after each break fails: twice as long at once.
        for _ in range(6):
            clocks.tick(rests[-1])
            asked = len(sent)
            assert http.get(MNK_ORIGINAL).status_code == 502
            assert len(sent) == asked + 1
            rests.append(guard.resting("cdn-zbiory.mnk.pl/upload/multimedia"))
        assert rests == [600, 1200, 2400, 4800, 9600, FAILING_MAX, FAILING_MAX]
        # Sixteen requests to the originals in nine hours, not hundreds.
        assert sum("/upload/multimedia/" in u for u in sent) == FAIL_STREAK + 6
        # Once an original comes again, the breaks start afresh.
        assert guard.resting("cdn-zbiory.mnk.pl") == 0


def test_the_loc_rests_days_and_longer_each_wall(tmp_path: Path) -> None:
    """The LoC's challenge answered every request from 2026-11-07 07:35 for
    two days; our rests of one to four hours were forgotten after six, so
    each wall asked it again within hours (Mateusz 2026-11-09: "dużo
    dłuższy odpoczynek")."""
    clocks = Clocks()
    path = tmp_path / "rests.json"
    # As the NAS kept it: two hours' rest, walled at 02:00, now 07:00.
    kept = {"until": clocks.day - 3 * 3600, "rest": 7200, "last_wall": clocks.day - 5 * 3600}
    path.write_text(json.dumps({"www.loc.gov": kept}))
    guard = _guard(clocks, {"www.loc.gov": 0.0})
    guard.keep_rests(path)
    sent: list[str] = []
    walled = [httpx.Response(403, headers=CHALLENGE)]
    rests = []
    with _client(guard, walled, sent) as http:
        for _ in range(6):
            with pytest.raises(Resting):
                http.get(LOC)
            rests.append(guard.resting("www.loc.gov"))
            # Not even what the app asks for goes meanwhile.
            clocks.tick(rests[-1] - 1)
            with pytest.raises(Resting):
                http.get(LOC)
            clocks.tick(1)
    assert [r / DAY for r in rests] == [1, 2, 4, 8, 14, 14]
    assert len(sent) == 6  # in four weeks


def test_the_loc_s_collections_are_built_only_at_night(tmp_path: Path, monkeypatch) -> None:
    """Built behind a draw, the index asked the LoC during its block twice
    on 2026-11-07."""
    built: list[Path] = []
    index = loc_index._Index()
    monkeypatch.setattr(index, "_build", built.append)
    assert index.get(tmp_path) is None
    assert built == []
    index.refresh(tmp_path)
    assert built == [loc_index.index_path(tmp_path)]


def test_a_host_that_never_answers_gets_a_break() -> None:
    """MNW's certificate ran out and Paris Musées timed out: both were asked
    at every search, each search waiting for them (2026-11-09)."""
    clocks = Clocks()
    guard = _guard(clocks, {})
    sent: list[str] = []
    answers = [True]

    def handler(request: httpx.Request) -> httpx.Response:
        sent.append(str(request.url))
        if answers[0]:
            raise httpx.ConnectError("certificate has expired", request=request)
        return httpx.Response(200)

    with guard.client(transport=httpx.MockTransport(handler)) as http:
        for _ in range(SILENT_STREAK):
            with pytest.raises(httpx.ConnectError):
                http.get(SMK)
        with pytest.raises(Resting):
            http.get(SMK)
        assert len(sent) == SILENT_STREAK
        assert guard.resting("api.smk.dk/api/v1") == pytest.approx(FAILING_REST)
        clocks.tick(FAILING_REST)
        answers[0] = False
        assert http.get(SMK).status_code == 200
        assert guard.resting("api.smk.dk/api/v1") == 0


def test_a_wait_cut_short_by_us_is_no_failure() -> None:
    clocks = Clocks()
    guard = _guard(clocks, {})

    def handler(request: httpx.Request) -> httpx.Response:
        raise httpx.ReadTimeout("slow", request=request)

    # The hint while typing: the app's own short wait.
    with (
        asking_for("Szukaj", app=True),
        guard.client(transport=httpx.MockTransport(handler), timeout=2.5) as http,
    ):
        for _ in range(2 * SILENT_STREAK):
            with pytest.raises(httpx.ReadTimeout):
                http.get(SMK)
    assert guard.resting("api.smk.dk/api/v1") == 0


def test_a_museum_slow_for_the_draws_rests() -> None:
    # The catalogue's draws wait DRAW_WAIT for a museum (Mateusz 2026-12-04:
    # „Nie czekać na wolne muzea”): one slower is slow, and rests.
    from frame_server.library.importer import DRAW_WAIT

    clocks = Clocks()
    guard = _guard(clocks, {})

    def handler(request: httpx.Request) -> httpx.Response:
        raise httpx.ReadTimeout("slow", request=request)

    for why in ("katalog", ASKED_NOW):
        with (
            asking_for(why),
            guard.client(transport=httpx.MockTransport(handler), timeout=DRAW_WAIT) as http,
        ):
            for _ in range(SILENT_STREAK):
                with pytest.raises(httpx.ReadTimeout):
                    http.get(SMK)
            with pytest.raises(Resting):
                http.get(SMK)
        clocks.tick(FAILING_MAX)
        guard = _guard(clocks, {})


def test_yale_s_waf_challenge_rests_its_search() -> None:
    """LUX answered every search with a 202 AWS WAF challenge (2026-11-29):
    it rests like any wall, instead of failing each search on its empty body."""
    clocks = Clocks()
    guard = _guard(clocks, {"lux.collections.yale.edu": 0.5})
    sent: list[str] = []
    challenge = httpx.Headers({"x-amzn-waf-action": "challenge", "server": "CloudFront"})
    lux = "https://lux.collections.yale.edu/api/search/item?q=x"
    with _client(guard, [httpx.Response(202, headers=challenge)], sent) as http:
        with pytest.raises(Resting):
            http.get(lux)
        with pytest.raises(Resting):
            http.get(lux)
    assert len(sent) == 1
    assert guard.resting("lux.collections.yale.edu") == pytest.approx(REST)


def test_a_museum_that_stops_answering_is_named_and_a_resting_one_is_no_warning(
    tmp_path: Path, monkeypatch, caplog
) -> None:
    """ "a museum stopped answering: Expecting value…" 779 times in eight
    days, and no telling which (2026-11-30); and a museum left alone says
    so at every search though nothing is sent."""
    import logging

    from frame_server.config import Settings
    from frame_server.library.importer import Job
    from frame_server.service import FrameService

    importer = FrameService(
        Settings(data_dir=tmp_path, seed_library=False, scheduler=False)
    ).importer
    request = httpx.Request("GET", LUX)
    failing: list[Exception] = [
        httpx.DecodingError("lux answered 200 with no JSON", request=request)
    ]

    def search(source: str, query: str, **asked: object) -> tuple[int, list[object]]:
        raise failing[0]

    monkeypatch.setattr(importer, "search", search)

    def take() -> None:
        job = Job(id="j", description="")
        streams = [importer.stream("yale", "Monet")]
        importer._take(streams, 2, job, before=lambda i: True, after=lambda i: True)

    caplog.set_level(logging.INFO, logger="frame_server.library.importer")
    take()
    told = [r for r in caplog.records if "stopped answering" in r.getMessage()]
    assert [r.levelno for r in told] == [logging.WARNING]
    assert told[0].getMessage().startswith("yale stopped answering: lux answered 200")
    caplog.clear()
    failing[0] = Resting("lux.collections.yale.edu turned us away; not asked", request=request)
    take()
    told = [r for r in caplog.records if "stopped answering" in r.getMessage()]
    assert [r.levelno for r in told] == [logging.INFO]
    assert told[0].getMessage().startswith("yale stopped answering")


def test_one_slow_answer_after_a_rest_is_no_rest_yet() -> None:
    # Paris Musées 2026-12-05: one timeout at 08:18 after the night's rests
    # left it alone four hours; two in a row do.
    clocks = Clocks()
    guard = _guard(clocks, {})

    def handler(request: httpx.Request) -> httpx.Response:
        raise httpx.ReadTimeout("slow", request=request)

    with guard.client(transport=httpx.MockTransport(handler), timeout=30) as http:
        for _ in range(SILENT_STREAK):
            with pytest.raises(httpx.ReadTimeout):
                http.get(SMK)
        clocks.tick(FAILING_REST)
        with pytest.raises(httpx.ReadTimeout):
            http.get(SMK)
        assert guard.resting("api.smk.dk/api/v1") == 0
        with pytest.raises(httpx.ReadTimeout):
            http.get(SMK)
        assert guard.resting("api.smk.dk/api/v1") == pytest.approx(2 * FAILING_REST)
