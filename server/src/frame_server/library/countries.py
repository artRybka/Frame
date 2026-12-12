"""Where a work comes from, as a country: Szukaj's "Kraj" (Mateusz 2026-12-12:
"Wpisując »Włoch«, »Włochy« pojawiłyby się dzieła z tego kraju").

A work's country is its author's nationality, as museums write it before
the life years ("Dutch, Delft 1632–1675"), since that is how art history
speaks of "malarstwo włoskie". A work without such a line takes its
author's from another of their works that has one (a Commons or WikiArt
copy of a Met painter), and only then the culture or place the museum
gives the work itself (Japanese prints by nobody named): AIC writes the
place a work was made there, and has Teniers, a Fleming, from "Italy".

Old lands go to the country they are in today (Venice and Florence to
Italy, Bavaria and Prussia to Germany, Bohemia to the Czech Republic);
the old Low Countries ("Netherlandish": Bosch, Bruegel) are a country of
their own, under the flags of both their heirs, and Flanders is Belgium.
"""

from __future__ import annotations

import re
from collections import Counter
from dataclasses import dataclass
from functools import cache, lru_cache

from .models import Item
from .nationality import NATIONALITIES
from .phrases import fold

#: The term of a country is ``country:<key>``.
PREFIX = "country:"
#: Letters typed before a country is suggested ("hol" is Holandia).
TYPED_LEAST = 3


@dataclass(frozen=True)
class Country:
    #: ISO 3166 code where there is one ("it"), else a name ("low-countries").
    key: str
    #: Its Polish name, as the app shows it.
    name: str
    #: Its people, for the suggestion's line ("Włosi").
    people: str
    #: The flag the app draws: a flag's code, two joined by "|" (the Low
    #: Countries'), or "" for a land with no flag of its own today.
    flag: str
    #: The English adjectives museums write before the life years
    #: (:data:`.nationality.NATIONALITIES` keys).
    nationalities: tuple[str, ...]
    #: Names of the country in a work's culture or place ("Italy",
    #: "Japonia"), and other names it is typed by.
    names: tuple[str, ...] = ()

    @property
    def term(self) -> str:
        return PREFIX + self.key

    @property
    def asked(self) -> str:
        """The word museums are asked with."""
        return self.nationalities[0]


def _c(key: str, name: str, people: str, flag: str, nationalities: str, names: str = "") -> Country:
    return Country(
        key,
        name,
        people,
        flag,
        tuple(nationalities.split()),
        tuple(names.split(",")) if names else (),
    )


COUNTRIES: tuple[Country, ...] = (
    _c("it", "Włochy", "Włosi", "it", "italian florentine venetian",
       "Italy,Italia,Wenecja,Florencja,Venice,Florence,Lombardia,Toskania,Sienna,Neapol"),
    _c("nl", "Holandia", "Holendrzy", "nl", "dutch",
       "Netherlands,Holland,Niderlandy,The Netherlands"),
    _c("low-countries", "Niderlandy", "Niderlandczycy", "nl|be", "netherlandish",
       "Low Countries"),
    _c("be", "Belgia", "Belgowie i Flamandowie", "be", "belgian flemish",
       "Belgium,Flanders,Flandria"),
    _c("fr", "Francja", "Francuzi", "fr", "french", "France,Francja"),
    _c("de", "Niemcy", "Niemcy", "de", "german bavarian prussian",
       "Germany,Deutschland,Bawaria,Prusy,Bavaria,Prussia"),
    _c("at", "Austria", "Austriacy", "at", "austrian", "Austria,Wiedeń,Vienna"),
    _c("ch", "Szwajcaria", "Szwajcarzy", "ch", "swiss", "Switzerland,Szwajcaria"),
    _c("es", "Hiszpania", "Hiszpanie", "es", "spanish", "Spain,España,Hiszpania"),
    _c("pt", "Portugalia", "Portugalczycy", "pt", "portuguese", "Portugal,Portugalia"),
    _c("gb", "Wielka Brytania", "Brytyjczycy", "gb", "british english scottish welsh",
       "Britain,Great Britain,United Kingdom,England,Scotland,Wales,Anglia,Szkocja,Walia,Brytania"),
    _c("ie", "Irlandia", "Irlandczycy", "ie", "irish", "Ireland,Irlandia"),
    _c("us", "Stany Zjednoczone", "Amerykanie", "us", "american",
       "United States,USA,America,Ameryka,Stany,Native American"),
    _c("ca", "Kanada", "Kanadyjczycy", "ca", "canadian", "Canada,Kanada"),
    _c("mx", "Meksyk", "Meksykanie", "mx", "mexican", "Mexico,Meksyk"),
    _c("ar", "Argentyna", "Argentyńczycy", "ar", "argentine argentinian", "Argentina,Argentyna"),
    _c("br", "Brazylia", "Brazylijczycy", "br", "brazilian", "Brazil,Brazylia"),
    _c("cl", "Chile", "Chilijczycy", "cl", "chilean", "Chile"),
    _c("co", "Kolumbia", "Kolumbijczycy", "co", "colombian", "Colombia,Kolumbia"),
    _c("cu", "Kuba", "Kubańczycy", "cu", "cuban", "Cuba,Kuba"),
    _c("pe", "Peru", "Peruwiańczycy", "pe", "peruvian", "Peru"),
    _c("pl", "Polska", "Polacy", "pl", "polish", "Poland,Polska,Polen"),
    _c("cz", "Czechy", "Czesi", "cz", "czech bohemian",
       "Czech Republic,Bohemia,Czechy,Czechia,Praga,Prague"),
    _c("sk", "Słowacja", "Słowacy", "sk", "slovak", "Slovakia,Słowacja"),
    _c("hu", "Węgry", "Węgrzy", "hu", "hungarian", "Hungary,Węgry"),
    _c("ro", "Rumunia", "Rumuni", "ro", "romanian", "Romania,Rumunia"),
    _c("bg", "Bułgaria", "Bułgarzy", "bg", "bulgarian", "Bulgaria,Bułgaria"),
    _c("hr", "Chorwacja", "Chorwaci", "hr", "croatian", "Croatia,Chorwacja"),
    _c("rs", "Serbia", "Serbowie", "rs", "serbian", "Serbia"),
    _c("si", "Słowenia", "Słoweńcy", "si", "slovenian", "Slovenia,Słowenia"),
    _c("gr", "Grecja", "Grecy", "gr", "greek", "Greece,Grecja"),
    _c("ru", "Rosja", "Rosjanie", "ru", "russian", "Russia,Rosja"),
    _c("ua", "Ukraina", "Ukraińcy", "ua", "ukrainian", "Ukraine,Ukraina"),
    _c("lt", "Litwa", "Litwini", "lt", "lithuanian", "Lithuania,Litwa"),
    _c("lv", "Łotwa", "Łotysze", "lv", "latvian", "Latvia,Łotwa"),
    _c("ee", "Estonia", "Estończycy", "ee", "estonian", "Estonia"),
    _c("fi", "Finlandia", "Finowie", "fi", "finnish", "Finland,Finlandia"),
    _c("se", "Szwecja", "Szwedzi", "se", "swedish", "Sweden,Szwecja"),
    _c("no", "Norwegia", "Norwegowie", "no", "norwegian", "Norway,Norwegia"),
    _c("dk", "Dania", "Duńczycy", "dk", "danish", "Denmark,Dania"),
    _c("is", "Islandia", "Islandczycy", "is", "icelandic", "Iceland,Islandia"),
    _c("ge", "Gruzja", "Gruzini", "ge", "georgian", "Gruzja"),
    _c("am", "Armenia", "Ormianie", "am", "armenian", "Armenia"),
    _c("tr", "Turcja", "Turcy", "tr", "turkish", "Turkey,Türkiye,Turcja,Ottoman,Osmańskie"),
    _c("eg", "Egipt", "Egipcjanie", "eg", "egyptian", "Egypt,Egipt"),
    _c("il", "Izrael", "Izraelczycy", "il", "israeli", "Israel,Izrael"),
    # Persian miniatures are Persia's; today's Iran flies another flag.
    _c("ir", "Persja", "Persowie i Irańczycy", "", "persian iranian", "Iran,Persia,Persja"),
    _c("in", "Indie", "Hindusi", "in", "indian", "India,Indie,Rajasthan,Mughal"),
    _c("cn", "Chiny", "Chińczycy", "cn", "chinese", "China,Chiny"),
    _c("jp", "Japonia", "Japończycy", "jp", "japanese", "Japan,Japonia,Nippon"),
    _c("kr", "Korea", "Koreańczycy", "kr", "korean", "Korea"),
    _c("th", "Tajlandia", "Tajowie", "th", "thai", "Thailand,Tajlandia,Siam"),
    _c("vn", "Wietnam", "Wietnamczycy", "vn", "vietnamese", "Vietnam,Wietnam"),
    _c("tibet", "Tybet", "Tybetańczycy", "", "tibetan", "Tibet,Tybet"),
    _c("au", "Australia", "Australijczycy", "au", "australian", "Australia"),
)  # fmt: skip

BY_KEY: dict[str, Country] = {c.key: c for c in COUNTRIES}
#: English adjective -> country key.
_BY_NATIONALITY: dict[str, str] = {n: c.key for c in COUNTRIES for n in c.nationalities}


def country(key: str) -> Country | None:
    """A country by its key or its term ("country:it")."""
    return BY_KEY.get(key.removeprefix(PREFIX))


@cache
def forms(key: str) -> tuple[str, ...]:
    """Every folded way the country is typed: its name, its man and woman
    ("Włoch", "Włoszka"), its adjective ("włoski", "włoska", "włoskie"),
    its people, its other names and the English words."""
    found = BY_KEY[key]
    out: list[str] = [found.name, found.people, *found.names, *found.nationalities]
    for nationality in found.nationalities:
        if entry := NATIONALITIES.get(nationality):
            man, woman, adjective = entry
            out += [man, woman, adjective, adjective[:-1] + "a", adjective + "e"]
    return tuple(dict.fromkeys(f for f in (fold(o) for o in out) if f))


def typed(text: str) -> list[Country]:
    """Countries ``text`` starts one of the ways of ("wloch", "Hol"),
    three letters at least; a word of a name of two counts ("brytania")."""
    wanted = fold(" ".join(text.split()))
    if len(wanted) < TYPED_LEAST:
        return []
    out = []
    for found in COUNTRIES:
        ways = forms(found.key)
        if any(
            w.startswith(wanted) or any(p.startswith(wanted) for p in w.split()[1:]) for w in ways
        ):
            out.append(found)
    # A whole way typed first ("Niemcy" before "Niemcy" as a start).
    out.sort(key=lambda c: wanted not in forms(c.key))
    return out


@lru_cache(maxsize=1 << 12)
def _of_bio(bio: str) -> str:
    """The country of an artist's line ("Dutch, Delft 1632–1675",
    "Italian (Venetian), 1696–1770", "American, born Germany"); ""."""
    head = re.split(r"[,(;:]|\d", bio, maxsplit=1)[0].strip().casefold()
    if head in _BY_NATIONALITY:
        return _BY_NATIONALITY[head]
    first = head.split(" ", 1)[0] if head else ""
    return _BY_NATIONALITY.get(first, "")


def _culture_pattern() -> list[tuple[re.Pattern[str], str]]:
    out = []
    for found in COUNTRIES:
        words = {fold(w) for w in (*found.names, *found.nationalities)}
        for nationality in found.nationalities:
            if entry := NATIONALITIES.get(nationality):
                words |= {fold(entry[2]), fold(entry[2][:-1] + "a"), fold(entry[2] + "e")}
        alternatives = "|".join(re.escape(w) for w in sorted(words, key=len, reverse=True))
        out.append((re.compile(rf"\b(?:{alternatives})\b"), found.key))
    return out


_CULTURES = _culture_pattern()


@lru_cache(maxsize=1 << 14)
def _of_culture(culture: str) -> str:
    """The country a work's culture or place names ("Edo period, Japan",
    "India (Rajasthan)", "Japonia"): the one named first; ""."""
    text = fold(culture)
    if not text:
        return ""
    best: tuple[int, str] = (len(text) + 1, "")
    for pattern, key in _CULTURES:
        match = pattern.search(text)
        if match and match.start() < best[0]:
            best = (match.start(), key)
    return best[1]


#: Each artist (``artists.name_key``): the country each of their works'
#: lines says, by the work. Their works without a line take the one most
#: of them say, under any spelling of the same person (Mateusz 2026-12-12:
#: one work saying he is German says it of the others).
_VOTES: dict[frozenset[str], dict[str, str]] = {}
#: Each Wikidata person (``artist_people``): their country, "" for none.
_PEOPLE: dict[str, str] = {}
#: What each artist's works without a line take, worked out once (cleared
#: when a line or Wikidata says more, or the artists are counted anew).
_settled: dict[frozenset[str], str] = {}
_settled_by: list[object] = [None]


def _artist_key(item: Item) -> frozenset[str] | None:
    from .artists import is_artist, name_key  # artists imports the vocabulary

    if not item.artist or not is_artist(item.artist):
        return None
    return name_key(item.artist) or None


def remember(item: Item) -> None:
    """Notes the country ``item``'s artist's line says, for their works
    with none (the catalogue's search index calls it for every work)."""
    if (found := _of_bio(item.artist_bio)) and (key := _artist_key(item)) is not None:
        votes = _VOTES.setdefault(key, {})
        if votes.get(item.id) != found:
            votes[item.id] = found
            _settled.clear()


def learn_people(people: dict[str, str]) -> None:
    """Each Wikidata person's country (``artist_people``: their citizenship,
    or where they were born)."""
    if people != _PEOPLE:
        _PEOPLE.clear()
        _PEOPLE.update(people)
        _settled.clear()


def chosen(votes: list[str], told: str = "") -> str:
    """The country most of ``votes`` say; of a tie the one Wikidata
    ``told`` if it is among them, else none."""
    counts = Counter(votes).most_common()
    if not counts:
        return told
    best = [c for c, n in counts if n == counts[0][1]]
    if len(best) == 1:
        return best[0]
    return told if told in best else ""


def _of_artist(key: frozenset[str]) -> str:
    from .artists import known_names  # artists imports the vocabulary

    names = known_names()
    if _settled_by[0] is not names:
        _settled.clear()
        _settled_by[0] = names
    if (found := _settled.get(key)) is not None:
        return found
    person = names.person_of_key(key)
    keys = names.keys_of(person) if person is not None else []
    if key not in keys:
        keys = [key, *keys]
    votes = [c for k in keys for c in _VOTES.get(k, {}).values()]
    told = _PEOPLE.get(names.items.get(person, ""), "") if person is not None else ""
    found = _settled[key] = chosen(votes, told)
    return found


def country_of(item: Item) -> str:
    """The key of the country ``item`` comes from, "" when nothing says:
    its own line, then its artist's (their other works', then Wikidata's),
    then where it was made."""
    if found := _of_bio(item.artist_bio):
        return found
    if (key := _artist_key(item)) is not None and (found := _of_artist(key)):
        return found
    return _of_culture(item.culture)


#: Wikidata's names of states of many of today's countries: who was one of
#: them is of the country they were born in.
_MANY = re.compile(
    r"holy roman|soviet|austria-hungary|austro-hungarian|ottoman|yugoslavia|"
    r"czechoslovakia|habsburg monarchy|denmark-norway|sweden-norway|"
    r"united kingdom of the netherlands|austrian empire"
)
#: States gone whose name names no country of today, or the wrong one.
_GONE: tuple[tuple[re.Pattern[str], str], ...] = (
    # Rubens and Van Dyck: Flemish, whatever Spain or Austria ruled.
    (re.compile(r"(spanish|austrian) netherlands|southern netherlands"), "be"),
    (re.compile(r"(burgundian|habsburg) netherlands|seventeen provinces"), "low-countries"),
    (re.compile(r"castile|aragon"), "es"),
    (re.compile(r"saxony|brandenburg|hanover|wurttemberg|baden|palatinate"), "de"),
)


def of_wikidata(citizen: list[tuple[str, str]], born: tuple[str, str] | None) -> str:
    """A person's country from Wikidata: their citizenships (each the
    state's ISO code, "" for a state gone, and its English name: "Dutch
    Republic", "Spanish Netherlands") and where they were born (the place's
    country, the same way). Of several, the one they were born in, else the
    one state still there (Chagall: France, not the Russian Empire); ""."""

    def key(iso: str, name: str) -> str:
        if iso:
            return iso.lower() if iso.lower() in BY_KEY else ""
        name = fold(name)
        for pattern, found in _GONE:
            if pattern.search(name):
                return found
        return "" if _MANY.search(name) else _of_culture(name)

    found = list(dict.fromkeys(k for k in (key(*c) for c in citizen) if k))
    home = key(*born) if born else ""
    if len(found) == 1:
        return found[0]
    if not found:
        return home
    if home in found:
        return home
    standing = list(dict.fromkeys(key(*c) for c in citizen if c[0] and key(*c)))
    return standing[0] if len(standing) == 1 else ""


def matches(key: str, item: Item) -> bool:
    """``item`` comes from the country of the term ``key``."""
    return country_of(item) == key.removeprefix(PREFIX)
