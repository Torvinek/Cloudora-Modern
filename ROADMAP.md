# Plan rozwoju Cloudora Modern

| Etap | Zakres | Stan |
|---|---|---|
| 1 | Wspólny StorageProvider, kontrola uprawnień i regresja Nextcloud | Podstawy w kodzie. Nextcloud pozostaje jedynym providerem. |
| 2 | Menedżer plików | Szczegóły, sumy kontrolne, ZIP, edytor, kosz, wersje, skaner i wspólna kolejka w kodzie. Trwałe wznawianie po zamknięciu aplikacji jest osobnym zadaniem. |
| 3 | Cloudora Player | Pierwszy odtwarzacz AVKit, lokalne pliki, HTTPS Range, AirPlay i zapamiętywanie pozycji w kodzie. Kolejka muzyki, odtwarzanie w tle, PiP i playlisty pozostają do rozbudowy. |
| 4 | Galeria | Grupowanie, przeglądanie pełnoekranowe i EXIF. |
| 5 | MultiServer i standardowy WebDAV | Migracja konfiguracji kont oraz niezależny provider WebDAV. |
| 6 | SMB2/3 | Wybór biblioteki i weryfikacja licencji, iOS 15, ARM64 i podpisu IPA. |
| 7 | SFTP | Provider z weryfikacją klucza hosta i uwierzytelnianiem SSH. |
| 8 | Diagnostyka | Rozbudowane wyniki połączenia i status Nextcloud. |
| 9 | Pomiary sieci | Test transferu i zweryfikowane profile LAN/WAN. |
| 10 | Stabilizacja | Profilowanie na iPhonie 8 Plus, testy aktualizacji i podpisywania oraz kompilacja IPA. |

## Zasady kolejnych zmian

- Dodatkowe funkcje zależą od możliwości konkretnego serwera. Interfejs nie pokazuje kosza ani wersji dla protokołów bez tych funkcji.
- Edytor zapisuje warunkowo przy użyciu mocnego ETag i nagłówka If-Match, jeśli serwer daje taką gwarancję. Po wykryciu konfliktu zachowuje lokalną treść.
- Rozpakowywanie ZIP wymaga weryfikacji ścieżek, limitów rozmiaru, liczby wpisów i rozpakowywania do izolowanego katalogu roboczego przed zapisem docelowym.
- Testy obejmują Nextcloud po HTTPS z portem i podkatalogiem. Dla kolejnych protokołów dodawaj test integracyjny przed udostępnieniem ich użytkownikom.
- Trwałe wznawianie transferów, odtwarzanie w tle i wydajność na iOS 15 oraz 16 wymagają osobnej weryfikacji na urządzeniach.

## Weryfikacja

SwiftPM uruchamia testy protokołu, parsera i sum kontrolnych (CryptoKit na macOS). GitHub Actions sprawdza realny Nextcloud i buduje niepodpisany IPA dla iOS 15.0 oraz ARM64. Artefakt z kompilacji gałęzi jest dostępny w Actions. Tagi uruchamiają osobną ścieżkę wydania.
