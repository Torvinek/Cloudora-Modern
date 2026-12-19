# Historia zmian

## Rozwój po 0.1.0

- Podstawowe operacje plikowe Nextcloud przechodzą przez StorageProvider. Zdjęcia, ulubione i linki publiczne zachowują własną integrację.
- Menu pliku i folderu zawiera szczegóły. Pola zależne od serwera pojawiają się po udostępnieniu ich przez WebDAV.
- Pliki można sprawdzić strumieniowo za pomocą SHA-256, SHA-512, SHA-1 i MD5. Porównanie przyjmuje sumę użytkownika lub zgodną sumę zwróconą przez serwer.

## 0.1.0

- Dodano logowanie przez przeglądarkę i hasła aplikacji, wiele kont i Keychain.
- Dodano operacje WebDAV, zdjęcia, ulubione, linki OCS, informacje o limicie i kopie offline.
- Dodano polski i angielski interfejs, projekt Xcode, testy Swift oraz pakowanie IPA i źródła AltStore.
