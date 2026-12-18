# Cloudora Modern

Niezależny klient Nextcloud dla iPhone’a i iPada. SwiftUI, MVVM, URLSession, WebDAV i OCS. Projekt celuje w iOS 15.0 oraz ARM64. Identyfikator pakietu to `pl.torvin.cloudora`. Interfejs obsługuje polski i angielski. Wersja rozwojowa.

## Pierwsze połączenie

1. Wpisz pełny adres HTTPS własnej instalacji, np. `https://cloud.example.org/nextcloud`. Podaj adres końcowy bez przekierowania, bez `remote.php/dav` i bez adresu ekranu logowania. Serwer musi mieć certyfikat zaufany przez system.
2. Zatwierdź dostęp w przeglądarce i wróć do aplikacji. Możesz też wybrać logowanie hasłem aplikacji wygenerowanym w ustawieniach bezpieczeństwa Nextcloud.
3. Dodaj kolejne serwery w Ustawieniach. Każde konto ma oddzielny magazyn kopii offline.

## Korzystanie

- W Plikach przycisk + tworzy folder lub otwiera selektor plików i zdjęć. W menu pliku są operacje WebDAV, eksport, kopia offline i publiczny link tylko do odczytu. Link działa zgodnie z polityką serwera.
- Wyszukiwanie filtruje bieżący widok. Zdjęcia pobierają wyniki partiami przez DAV SEARCH. Ulubione używają REPORT. Quick Look otwiera obsługiwane formaty po pobraniu pliku.
- Transfery działają kolejno w aktywnej aplikacji. Można je anulować i ponawiać. Przerwanie procesu usuwa kolejkę. Przy dużych plikach potrzebne jest wolne miejsce na urządzeniu. Kopie offline są migawkami i pozostają po usunięciu oryginału z serwera.
- Aplikacja nie instaluje rozszerzenia File Provider ani usługi synchronizacji w tle. Nie wymaga grup aplikacji, push ani dodatkowych uprawnień podpisu.

## Rozwój i IPA

Na Windowsie otwórz katalog projektu w edytorze. Xcode 16 lub nowszy automatycznie rozpoznaje źródła w grupie Cloudora. Testy warstwy sieciowej są osobnym celem Swift Package Manager. Na Macu użyj `swift test`, a do uruchomienia interfejsu otwórz `Cloudora.xcodeproj` i wybierz schemat Cloudora. Do instalacji bezpośrednio z Xcode wybierz własny zespół podpisujący.

Workflow **Cloudora iOS** uruchamia się po pushu na main, pull requeście, ręcznie i dla tagów v*. Wykonuje testy, buduje wersję Release dla urządzeń i publikuje artefakt **Cloudora-Modern-unsigned**. Rozpakuj ZIP, sprawdź sumę SHA-256 i podpisz IPA samodzielnie. Repozytorium i CI nie potrzebują certyfikatu ani profilu. Sukces CI nie potwierdza działania na urządzeniu ani zgodności z konkretną wersją AltStore.

## Wydania i źródło AltStore Classic

Po weryfikacji wydania oznacz commit tagiem w formacie `vX.Y.Z`. Workflow pobiera wersję z tagu, numer kompilacji z GitHub Actions i tworzy GitHub Release z IPA, SHA-256, ikonami oraz apps.json. Metadane poprzednich wydań pochodzą z ostatniego Release. Przed pierwszym wydaniem lista aplikacji jest pusta.

Domyślny adres po publikacji publicznego wydania to `https://github.com/Torvinek/Cloudora-Modern/releases/latest/download/apps.json`. Prywatne repozytorium wymaga oddzielnego publicznego hostingu dla użytkowników AltStore. Ustaw zmienną Actions `ALTSTORE_BASE_URL` na publiczny adres HTTPS własnego źródła przed tagowaniem. Rozpakuj artefakt **AltStore-repository** do `/srv/cloudora/repository` bez usuwania poprzednich IPA. Dopasuj domenę i certyfikat w `deploy/cloudora.conf`, sprawdź `nginx -t` i przeładuj Nginx. Przy zmianie hostingu sprawdź też adresy starszych wersji.

Lokalne generowanie po pobraniu prawdziwego IPA wymaga Pythona 3.10+.

```sh
python scripts/test_source.py
python scripts/source.py Cloudora-Modern.ipa --base https://cloudora.example.org
```

[Login Flow v2](https://docs.nextcloud.com/server/latest/developer_manual/client_apis/LoginFlow/index.html) · [WebDAV](https://docs.nextcloud.com/server/latest/developer_manual/client_apis/WebDAV/basic.html) · [OCS](https://docs.nextcloud.com/server/latest/developer_manual/client_apis/OCS/ocs-share-api.html) · [Format AltStore](https://faq.altstore.io/developers/make-a-source)

Projekt nie jest oficjalną aplikacją Nextcloud. Licencja MIT.
