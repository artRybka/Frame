# Polityka prywatności aplikacji Frame

*Obowiązuje od 10 grudnia 2026 r.*

Frame to prywatna, domowa aplikacja do sterowania ramką z e-papierem
(Samsung EM32DX). Aplikacja nie ma żadnego serwera twórcy: łączy się
wyłącznie z serwerem Frame, który właściciel ramki uruchamia u siebie
(na domowym NAS-ie albo w Home Assistant).

## Jakie dane i dokąd trafiają

- **Twórca aplikacji nie zbiera żadnych danych.** Aplikacja nie wysyła
  niczego do twórcy, nie ma kont w chmurze twórcy, analityki, śledzenia
  ani reklam i nie udostępnia danych reklamodawcom ani brokerom danych.
- **Serwer domowy.** Wszystko, co robisz w aplikacji (wybór dzieł,
  ulubione, playlisty, ustawienia, zdjęcia zrobione aparatem do
  wyszukiwania podobnych dzieł albo do skanu własnych prac), trafia
  tylko na serwer Frame właściciela ramki i tam zostaje. Połączenie idzie
  przez sieć domową albo, jeśli właściciel tak to ustawi, przez jego
  prywatną sieć Tailscale.
- **Domownicy.** Właściciel serwera może zaprosić domowników. Ich
  ulubione i ustawienia są przechowywane na tym samym serwerze domowym.
- **Usługi zewnętrzne włączane przez właściciela.** Serwer pobiera
  publiczne obrazy i opisy dzieł z otwartych zbiorów muzeów. Jeśli
  właściciel wpisze w Konfiguracji własne klucze API (np. Anthropic
  Claude, Google Gemini), serwer wysyła do tych usług obrazy dzieł
  i teksty potrzebne do opisów, studiów i restauracji dzieł, na koncie
  i zgodnie z warunkami właściciela klucza. Aplikacja na telefonie nie
  łączy się z tymi usługami bezpośrednio.
- **Uprawnienia telefonu.** Aparat służy tylko do zdjęć dzieł, sieć
  lokalna do znalezienia serwera ramki, a dostęp do Zdjęć tylko do
  zapisania wybranego dzieła na Twoje życzenie.
- **TestFlight i App Store.** Apple może zbierać raporty o awariach
  i opinie testerów zgodnie z własną polityką prywatności; twórca widzi
  je tylko w App Store Connect.

## Usunięcie danych

Dane są na serwerze właściciela ramki. Aby je usunąć, poproś właściciela
albo usuń aplikację i dane serwera Frame.

## Kontakt

Pytania o prywatność: zgłoszenie w repozytorium
<https://github.com/artRybka/Frame/issues>.

---

# Frame privacy policy (English)

*Effective 10 December 2026.*

Frame is a private, home app for an e-paper picture frame. It has no
developer-run backend: it talks only to the Frame server that the frame's
owner runs at home (a NAS or Home Assistant).

- **The developer collects no data.** No analytics, tracking or ads; no
  data is sent to the developer or shared with advertisers or brokers.
- **Home server.** Everything you do in the app, including photos taken
  with the camera to search for similar works or to scan your own works,
  goes only to the owner's Frame server, over the home network or the
  owner's private Tailscale network.
- **Third parties chosen by the owner.** The server fetches public images
  and data from open museum collections. If the owner enters their own
  API keys (e.g. Anthropic Claude, Google Gemini), the server sends
  artwork images and text to those services under the owner's account.
  The phone app does not contact them directly.
- **Permissions.** Camera for photographing artworks, local network to
  reach the frame server, Photos only to save a work you choose.
- **TestFlight / App Store.** Apple may collect crash reports and tester
  feedback under Apple's own privacy policy.
- **Deletion and contact.** Data lives on the owner's server; ask the
  owner to delete it. Questions: <https://github.com/artRybka/Frame/issues>.
