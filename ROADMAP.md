# Plan rozwoju Cloudora Modern

| Etap | Zakres | Stan |
|---|---|---|
| 1 | Wspólny StorageProvider, kontrola uprawnień i regresja Nextcloud | Wspólne operacje plikowe dla Nextcloud i WebDAV. |
| 2 | Menedżer plików | Szczegóły, sumy kontrolne, ZIP, edytor, kosz, wersje, skaner i wspólna kolejka w kodzie. Kolejka przywraca wysyłanie, pobieranie i zapisy offline po zamknięciu aplikacji. |
| 3 | Cloudora Player | AVKit, lokalne pliki, HTTPS Range, AirPlay, zapamiętywanie pozycji i kolejka muzyki. Tryb audio w tle skonfigurowany. Pozostały test na urządzeniu, PiP i zapisane playlisty. |
| 4 | MultiServer i standardowy WebDAV | Osobne konta WebDAV przez HTTPS, wspólne operacje na plikach i diagnostyka. |
| 5 | SMB | Konta z szyfrowanym SMB3, operacje na plikach i transfery. Pozostały testy na fizycznym iPhonie. |
| 6 | SFTP | Konta z przypiętym publicznym kluczem hosta, operacje na plikach i transfery. Pozostały testy na fizycznym iPhonie. |
| 7 | Diagnostyka | Osobne wyniki statusu Nextcloud, OCS i WebDAV w Ustawieniach. |
| 8 | Pomiary sieci | Pomiar pobierania do 8 MiB z własnego serwera Nextcloud lub WebDAV, profile kolejki LAN i WAN. |
| 9 | Stabilizacja | Profilowanie na iPhonie 8 Plus, testy aktualizacji i podpisywania oraz kompilacja IPA. |

## Zasady kolejnych zmian

- Dodatkowe funkcje zależą od możliwości konkretnego serwera. Interfejs nie pokazuje kosza ani wersji dla protokołów bez tych funkcji.
- Edytor zapisuje warunkowo przy użyciu mocnego ETag i nagłówka If-Match, jeśli serwer daje taką gwarancję. Po wykryciu konfliktu zachowuje lokalną treść.
- Rozpakowywanie ZIP wymaga weryfikacji ścieżek, limitów rozmiaru, liczby wpisów i rozpakowywania do izolowanego katalogu roboczego przed zapisem docelowym.
- Testy obejmują Nextcloud po HTTPS z portem i podkatalogiem. Dla kolejnych protokołów dodawaj test integracyjny przed udostępnieniem ich użytkownikom.
- Wznawianie od przesłanego bajtu, odtwarzanie w tle i wydajność na iOS 15 oraz 16 wymagają osobnej weryfikacji na urządzeniach.

## SMB

Cloudora używa [AMSMB2 4.0.3](https://github.com/amosavian/AMSMB2/releases/tag/4.0.3). Test Samby wymaga szyfrowania SMB3 i obejmuje logowanie, transfery i operacje na plikach. Szczegóły licencji i instrukcję zastąpienia biblioteki opisuje plik `Cloudora/THIRD-PARTY-NOTICES.md`.

## Weryfikacja

SwiftPM uruchamia testy protokołu, parsera i sum kontrolnych (CryptoKit na macOS). GitHub Actions sprawdza realny Nextcloud i buduje niepodpisany IPA dla iOS 15.0 oraz ARM64. Artefakt z kompilacji gałęzi jest dostępny w Actions. Tagi uruchamiają osobną ścieżkę wydania.
