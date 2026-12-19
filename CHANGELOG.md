# Historia zmian

## Rozwój po 0.1.0

- Dodano edytor UTF-8 z kolorowaniem składni, numerami wierszy, wyszukiwaniem i zamianą, cofaniem, wcięciami i podglądem offline.
- Zapis do Nextcloud porównuje aktualną zawartość dokumentu i używa warunku If-Match. Po wykryciu konfliktu lokalny szkic pozostaje w edytorze.

- Dodano tworzenie ZIP z plików i folderów, podgląd zawartości oraz rozpakowanie do nowego folderu na serwerze.
- Pakowanie i rozpakowanie używa plików tymczasowych, obsługuje anulowanie i wykrywa kolizje nazw. Biblioteka ZIPFoundation 0.9.21 jest przypięta w Xcode i SwiftPM.

- Podstawowe operacje plikowe Nextcloud przechodzą przez StorageProvider. Zdjęcia, ulubione i linki publiczne zachowują własną integrację.
- Menu pliku i folderu zawiera szczegóły. Pola zależne od serwera pojawiają się po udostępnieniu ich przez WebDAV.
- Pliki można sprawdzić strumieniowo za pomocą SHA-256, SHA-512, SHA-1 i MD5. Porównanie przyjmuje sumę użytkownika lub zgodną sumę zwróconą przez serwer.

## 0.1.0

- Dodano logowanie przez przeglądarkę i hasła aplikacji, wiele kont i Keychain.
- Dodano operacje WebDAV, zdjęcia, ulubione, linki OCS, informacje o limicie i kopie offline.
- Dodano polski i angielski interfejs, projekt Xcode, testy Swift oraz pakowanie IPA i źródła AltStore.
