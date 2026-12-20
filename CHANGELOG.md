# Historia zmian

## 2.0.0

- Dodano konta SMB3 z wymaganym szyfrowaniem oraz SFTP z przypiętym kluczem hosta.
- Dodano pomiar próbek pobierania z Nextcloud i WebDAV oraz profile kolejki LAN i WAN.
- Kolejka przywraca przerwane wysyłanie, pobieranie i zapisy offline. Użytkownik może rozpocząć wybrany transfer od początku.
- Skonfigurowano systemowy tryb odtwarzania dźwięku w tle.

## 1.9.1-alpha

- Ustawienia pokazują osobne wyniki diagnostyki Nextcloud, OCS i WebDAV, w tym stan instalacji, wersję serwera i przyczynę błędu.

## 0.1.9-alpha

- Dodano osobny tryb WebDAV przez HTTPS, także dla adresów z własnym portem i folderem. Dotychczasowe konta otwierają się jako Nextcloud.

- Cloudora Player układa kolejkę z plików audio z bieżącej listy i zachowuje ich kolejność. Po skończeniu utworu automatycznie odtwarza następny.
- W odtwarzaczu można przejrzeć kolejkę, wybrać utwór i przejść do następnego lub poprzedniego. Ręczne pobranie utworu do odtworzenia zachowuje kolejkę.

## 0.1.8-alpha

- Ustawienia mają sześć motywów kolorystycznych z podglądem. Indigo, Błękit, Mięta, Ametyst, Koral i Bursztyn współpracują z jasnym, ciemnym i systemowym wyglądem.
- Wybrany motyw zmienia akcenty interfejsu, ikony plików i ekran odblokowania. Cloudora zapamiętuje wybór.

## 0.1.7-alpha

- Ustawianie i wpisywanie PIN-u używa klawiatury numerycznej wbudowanej w Cloudorę. Działa bez klawiatury systemowej.
- Po sześciu cyfrach konfigurator przechodzi do następnego pola. Wpisane cyfry są osłonięte kropkami.
- Ustawienia pokazują limit przypisany do konta w jednostkach Nextcloud. Limit ustawiony na 250 GB jest wyświetlany jako 250 GB.

## 0.1.6-alpha

- Ustawianie PIN-u zajmuje pełny ekran nawigacji bez dolnego paska. Pola pokazują, że potrzebne są dwie zgodne wartości po sześć cyfr.
- Ekran biometrii wyświetla nazwę Face ID lub Touch ID, instrukcję konfiguracji przed zapisaniem PIN-u oraz komunikaty o braku konfiguracji, uprawnienia lub blokadzie po stronie iOS.
- Na iOS 18+ aplikacja obsługuje aktualny stan biometrii z LocalAuthentication. Maskowanie podglądu nie przejmuje aktywnego okna podczas komunikatu systemowego.

## 0.1.5-alpha

- Odświeżono ekran blokady Cloudory. Przy włączonej biometrii systemowy monit pojawia się automatycznie, a pole PIN po nieudanej lub anulowanej próbie.

- Dodano Cloudora Player z natywnymi kontrolkami, odtwarzaniem plików lokalnych i strumieniowaniem plików z Nextcloud po HTTPS.
- Dodano wybór prędkości, wybór wyjścia AirPlay, zapisywanie pozycji i sekcję Kontynuuj oglądanie.
- Jeśli serwer lub format nie pozwala na strumieniowanie, z menu Playera można pobrać plik albo otworzyć go w innej aplikacji.

## 0.1.4-alpha

- Dolny pasek ma własne miejsce pod nawigacją. Formularz Ustawień i listy plików przewijają się w całości nad nim.

## 0.1.3-alpha

- Połączono transfery, operacje plikowe, ZIP i sumy kontrolne w jednej kolejce.
- W ustawieniach można wybrać 1, 2 lub 3 jednoczesne transfery. Operacje ingerujące w te same ścieżki są wykonywane pojedynczo.
- Dodano procent i szacowany czas dla transferów o znanej długości, pauzę kolejki oraz wznawianie aktywnego zadania, jeśli sesja wciąż trwa.
- Przeniesiono blokadę PIN na początek Ustawień.

## 0.1.2-alpha

- Dodano skaner dokumentów z importem zdjęć, kadrowaniem, obracaniem, zmianą kolejności i eksportem PDF.
- Dodano lokalny 6-cyfrowy PIN Cloudory i opcjonalne odblokowywanie przez Touch ID lub Face ID.
- Rozbudowano ustawienia układu, sortowania, miniatur i jakości PDF.

## 0.1.1-alpha

- Dodano kosz Nextcloud z wyborem wielu pozycji, przywracaniem oraz potwierdzanym usuwaniem i opróżnianiem. Dostępność akcji zależy od możliwości serwera.
- Dodano historię wersji z rozmiarem i datą wersji, eksportem i potwierdzanym przywracaniem.

## 0.1.0-alpha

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
