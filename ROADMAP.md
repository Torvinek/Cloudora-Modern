# Plan rozwoju Cloudora Modern

| Etap | Zakres | Stan |
|---|---|---|
| 1 | Wspólny StorageProvider, kontrola uprawnień i regresja Nextcloud | Wspólne operacje plikowe dla Nextcloud i WebDAV. |
| 2 | Menedżer plików | Szczegóły, sumy kontrolne, ZIP, edytor, kosz, wersje, skaner i wspólna kolejka w kodzie. Trwałe wznawianie po zamknięciu aplikacji jest osobnym zadaniem. |
| 3 | Cloudora Player | AVKit, lokalne pliki, HTTPS Range, AirPlay, zapamiętywanie pozycji i kolejka muzyki. Odtwarzanie w tle, PiP i playlisty pozostają do rozbudowy. |
| 4 | MultiServer i standardowy WebDAV | Osobne konta WebDAV przez HTTPS, wspólne operacje na plikach i diagnostyka. |
| 5 | SMB2/3 | Próba połączenia i odczytu folderu przez szyfrowane SMB3 w pakiecie Swift. Następnie integracja z aplikacją i test na urządzeniu. |
| 6 | SFTP | Walidacja adresu i przypiętego odcisku klucza hosta. Kolejny krok to podłączenie biblioteki SSH i test z OpenSSH. |
| 7 | Diagnostyka | Osobne wyniki statusu Nextcloud, OCS i WebDAV w Ustawieniach. |
| 8 | Pomiary sieci | Test transferu i zweryfikowane profile LAN/WAN. |
| 9 | Stabilizacja | Profilowanie na iPhonie 8 Plus, testy aktualizacji i podpisywania oraz kompilacja IPA. |

## Zasady kolejnych zmian

- Dodatkowe funkcje zależą od możliwości konkretnego serwera. Interfejs nie pokazuje kosza ani wersji dla protokołów bez tych funkcji.
- Edytor zapisuje warunkowo przy użyciu mocnego ETag i nagłówka If-Match, jeśli serwer daje taką gwarancję. Po wykryciu konfliktu zachowuje lokalną treść.
- Rozpakowywanie ZIP wymaga weryfikacji ścieżek, limitów rozmiaru, liczby wpisów i rozpakowywania do izolowanego katalogu roboczego przed zapisem docelowym.
- Testy obejmują Nextcloud po HTTPS z portem i podkatalogiem. Dla kolejnych protokołów dodawaj test integracyjny przed udostępnieniem ich użytkownikom.
- Trwałe wznawianie transferów, odtwarzanie w tle i wydajność na iOS 15 oraz 16 wymagają osobnej weryfikacji na urządzeniach.

## SMB

Testy połączeń korzystają z [AMSMB2 4.0.3](https://github.com/amosavian/AMSMB2/releases/tag/4.0.3), które deklaruje iOS 13+ i bibliotekę dynamiczną. Kod testów wymaga szyfrowania SMB3 i sprawdza poprawne oraz błędne logowanie do Samby. Włączenie SMB w aplikacji zależy od weryfikacji połączenia w sieci lokalnej na iOS i dołączenia informacji o licencji LGPL 2.1 oraz źródłach biblioteki przy dystrybucji. Obsługa udziałów SMB2 pozostaje osobnym krokiem.

## Weryfikacja

SwiftPM uruchamia testy protokołu, parsera i sum kontrolnych (CryptoKit na macOS). GitHub Actions sprawdza realny Nextcloud i buduje niepodpisany IPA dla iOS 15.0 oraz ARM64. Artefakt z kompilacji gałęzi jest dostępny w Actions. Tagi uruchamiają osobną ścieżkę wydania.
