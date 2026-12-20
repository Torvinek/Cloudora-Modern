# Cloudora Modern

Niezależny klient Nextcloud i WebDAV dla iPhone’a i iPada. SwiftUI, MVVM, URLSession, WebDAV i OCS. Projekt celuje w iOS 15.0 oraz ARM64. Identyfikator pakietu to `pl.torvin.cloudora`. Interfejs obsługuje polski i angielski. Wersja rozwojowa.

## Pierwsze połączenie

1. Wpisz pełny adres HTTPS własnej instalacji, np. `https://cloud.example.org/nextcloud`. Podaj adres końcowy bez przekierowania, bez `remote.php/dav` i bez adresu ekranu logowania. Serwer musi mieć certyfikat zaufany przez system.
2. Zatwierdź dostęp w przeglądarce i wróć do aplikacji. Możesz też wybrać logowanie hasłem aplikacji wygenerowanym w ustawieniach bezpieczeństwa Nextcloud.
3. Dodaj kolejne serwery w Ustawieniach. Każde konto ma oddzielny magazyn kopii offline.

### Standardowy WebDAV w wersji rozwojowej

Wybierz **WebDAV** podczas dodawania konta. Podaj pełny adres folderu WebDAV, np. `https://files.example.org:8443/dav/projekty/`, oraz login i hasło do tego serwera. Konto korzysta z uwierzytelniania Basic przez HTTPS. W Plikach są dostępne transfery, operacje na folderach i kopie offline. Ulubione, Zdjęcia, linki publiczne, kosz i wersjonowanie są dostępne na kontach Nextcloud.

### SMB3

Wybierz **SMB3** podczas dodawania konta, wpisz adres udziału, np. `smb://nas.example.org/Pliki/Projekty`, i zaloguj się danymi z serwera. Cloudora wymaga szyfrowania SMB3. Możesz przeglądać pliki, przesyłać je i zapisywać offline. Odtwarzacz otwiera plik po pobraniu. Przy włączonej opcji wysyłania tylko przez Wi-Fi Cloudora zatrzymuje wysyłanie przez SMB.

### SFTP

Wybierz **SFTP** i wpisz adres własnego serwera, np. sftp://nas.example.org:2222/Pliki. Podaj login i hasło oraz publiczny klucz hosta w formacie OpenSSH. Klucz otrzymasz od administratora serwera. Cloudora pokaże jego odcisk SHA-256 i sprawdzi, czy serwer przedstawia ten sam klucz.

### Pomiary sieci

Na koncie Nextcloud lub WebDAV wybierz **Zmierz pobieranie** w menu pliku o rozmiarze co najmniej 1 MiB. Test pobiera próbkę do 8 MiB z tego serwera i pokazuje czas odpowiedzi oraz szybkość pobierania. W ustawieniach transferów profil LAN przewiduje dwa jednoczesne transfery, profil WAN jeden, a profil własny pozwala wybrać limit.

## Korzystanie

- W Plikach przycisk + tworzy folder lub otwiera selektor plików i zdjęć. W menu pliku są operacje WebDAV, eksport, kopia offline i publiczny link tylko do odczytu. Link działa zgodnie z polityką serwera.
- Wyszukiwanie filtruje bieżący widok. Zdjęcia pobierają wyniki partiami przez DAV SEARCH. Ulubione używają REPORT. Quick Look otwiera obsługiwane formaty po pobraniu pliku.
- Transfery działają kolejno w aktywnej aplikacji. Można je anulować i ponawiać. Po ponownym uruchomieniu Cloudora przywraca wysyłanie, pobieranie i zapisy offline w kolejce. Wznów wybraną pozycję, żeby rozpocząć jej transfer od początku. Przy dużych plikach potrzebne jest wolne miejsce na urządzeniu. Kopie offline są migawkami i pozostają po usunięciu oryginału z serwera.
- Aplikacja nie instaluje rozszerzenia File Provider ani usługi synchronizacji w tle. Nie wymaga grup aplikacji, push ani dodatkowych uprawnień podpisu.

## Pobieranie Cloudory

Pobierz niepodpisane IPA i plik SHA-256 z [listy wydań](https://github.com/Torvinek/Cloudora-Modern/releases). Na Windowsie oblicz sumę IPA poleceniem `Get-FileHash` i porównaj ją z sumą z wydania. Ten sam pakiet ARM64 dla urządzeń przyjmują narzędzia podpisujące IPA. Przy podpisie zachowaj identyfikator pl.torvin.cloudora, jeśli pozwala na to Twój profil. Certyfikat i profil obsługuje lokalny instalator.

**Feather.** W Library zaimportuj pobrany IPA z aplikacji Pliki. Wybierz Cloudorę, użyj Sign z certyfikatem i profilem obejmującym urządzenie, następnie wybierz Install przy podpisanej aplikacji. Jeśli iOS poprosi o tryb deweloperski, włącz go w ustawieniach urządzenia. Jailbreak nie jest wymagany.

**Repozytorium.** Skopiuj adres [apps.json](https://torvinek.github.io/Cloudora-Modern/apps.json). W Feather wejdź w Sources i dodaj adres przyciskiem +. W AltStore Classic otwórz Browse → Sources → + i wklej ten sam adres. W obu instalatorach wybierz Cloudora Modern. Pakiet można też samodzielnie importować do SideStore, Sideloadly i ESign.

**Nowe funkcje.** W menu sortowania przełącz listę i siatkę lub włącz zaznaczanie plików do zapisu offline. Przytrzymaj element, aby otworzyć akcje. W ustawieniach znajdziesz akcent, tryb Wi-Fi dla wysyłania i diagnostykę OCS/WebDAV. Historia obejmuje ostatnie 100 wyników dla danego konta. Tempo i ETA wymagają odpowiednio długiego transferu oraz znanego rozmiaru. Po utracie sieci możesz ponowić plik od początku.

## Archiwa ZIP

Z menu pliku lub folderu wybierz **Utwórz ZIP**. Aby spakować kilka pozycji, włącz zaznaczanie i wybierz **Działania → Utwórz ZIP**. Przy pliku ZIP wybierz **Zawartość ZIP**, żeby zobaczyć listę i rozpakować ją do nowego folderu pod wybraną lokalizacją. ZIP z kopii offline można przejrzeć bez sieci. Publikacja zawartości do folderu na serwerze wymaga połączenia.

Limit wynosi 5 000 wpisów łącznie z katalogami pośrednimi, 32 poziomy oraz 2 GiB danych. Mechanizm nie rozpakowuje dowiązań, archiwów wieloczęściowych ani archiwów wymagających hasła. Aplikacja sprawdza zawartość przed utworzeniem zdalnego katalogu. Po anulowaniu lub błędzie w trakcie wysyłania już przesłane pliki mogą zostać w nowym folderze.

Obsługa ZIP używa [ZIPFoundation 0.9.21](https://github.com/weichsel/ZIPFoundation/releases/tag/0.9.21) na licencji MIT.

## Edytor i podgląd kodu

W menu pliku wybierz **Otwórz w edytorze**. Dokument otwiera się w trybie odczytu. Polecenie **Włącz edycję** jest dostępne dla wersji z serwera z mocnym ETag. Menu zawiera też wyszukiwanie, zamianę, cofanie, ponawianie i zmianę rozmiaru czcionki. Tekst i kod są pokazywane jako tekst UTF-8, z limitem 512 KiB. Podświetlanie używa prostych reguł składni, bez uruchamiania kodu.

Przed zapisem aplikacja porównuje aktualne bajty i ETag z otwartą wersją, a potem wysyła If-Match. Jeśli wykryje zmianę, szkic pozostaje otwarty i można go skopiować. Serwer, który ponownie używa tego samego ETag, może nie wykryć zapisu wykonanego przez innego klienta między porównaniem a wysłaniem pliku. Gdy odpowiedź na zapis nie zawiera nowego mocnego ETag, otwórz plik ponownie przed następną edycją. Kopie offline są dostępne do odczytu.

## Kosz i historia wersji Nextcloud

W menu **Sortuj** w zakładce Pliki wybierz **Kosz**. Dotknij pozycji, aby je zaznaczyć, i użyj menu **Działania**. Akcje trwałego usuwania i opróżnienia pojawiają się, jeśli serwer na nie zezwala. Nextcloud odpowiada za docelową lokalizację i rozstrzyganie konfliktu nazw podczas przywracania.

Menu pliku zawiera **Historię wersji**, jeśli konto ma dostęp do wersjonowania, a plik udostępnia identyfikator WebDAV. Widok porównuje dostępne metadane bieżącej i zapisanych wersji. Przywracanie starszej wersji wymaga potwierdzenia.

## Skaner, ustawienia i blokada PIN

W menu **+** w Plikach wybierz **Skaner dokumentów**. Zeskanuj dokument lub dodaj zdjęcia. Strony można kadrować, obracać i przestawiać. PDF można wyeksportować przez systemowy arkusz lub dodać do kolejki transferów. Limit dokumentu to 24 strony.

W Ustawieniach znajdziesz domyślną jakość PDF, układ listy lub siatki, sortowanie, miniatury i blokadę PIN. PIN Cloudory ma sześć cyfr i nie zmienia danych logowania do Nextcloud. Wpisz PIN na klawiaturze Cloudory. Najpierw zapisz PIN, a potem włącz Face ID lub Touch ID w tej samej sekcji. Jeśli iOS odmawia dostępu, aplikacja pokazuje powód lub link do swoich ustawień systemowych. Wtedy systemowy monit pojawia się od razu po otwarciu zablokowanej aplikacji. Pole PIN jest dostępne po nieudanej lub anulowanej próbie. Blokada włącza się po przejściu Cloudory w tło.

## Wspólna kolejka

Zakładka **Transfery** pokazuje także kopiowanie, przenoszenie, ZIP i sumy kontrolne. Ustawienia pozwalają wybrać od jednego do trzech jednoczesnych transferów. Operacja zmieniająca nazwę lub zawartość folderu czeka na zakończenie aktywnych zadań, a równoległe operacje na tym samym pliku są rozdzielane.

Pauza działa dla zadań oczekujących i aktywnego transferu, gdy URLSession udostępniła zadanie do wstrzymania. Aktywne zadanie na pauzie zajmuje miejsce w kolejce. Po utracie sesji lub restarcie iOS nie ma gwarancji wznowienia częściowego transferu. Zakończoną sumę kontrolną można skopiować z menu zadania.

## Cloudora Player

Otwarcie pliku audio tworzy kolejkę z utworów widocznych na bieżącej liście w kolejności zgodnej z sortowaniem. Po zakończeniu utworu odtwarzacz przechodzi do następnego. Przyciski **Poprzedni**, **Kolejka muzyki** i **Następny** umożliwiają zmianę utworu w trakcie sesji. Pobranie utworu z ekranu odtwarzacza zachowuje pozycję w kolejce.

Obsługiwane typy plików otwierają się w natywnym Playerze. Rzeczywista obsługa konkretnego pliku zależy od kodeku i urządzenia. Pliki MP4, MOV i M4V można przeglądać obok typowych formatów audio, takich jak M4A, MP3, AAC i WAV. Ścieżki audio i napisy, jeśli są dostępne, prezentuje natywny odtwarzacz.

Player prosi serwer o konkretne fragmenty pliku przez HTTP Range. Jeśli serwer nie odpowiada poprawnym zakresem albo format nie działa w AVKit, dostępne są akcje **Pobierz i odtwórz** oraz **Otwórz w innej aplikacji**. Pozycja odtwarzania jest zapisywana lokalnie dla konkretnego konta i pliku. Menu plików zawiera **Kontynuuj oglądanie** po zapisaniu pozycji.

## Budowanie i publikacja

Otwórz istniejący Cloudora.xcodeproj w Xcode 16.3 lub nowszym albo skorzystaj z workflow Cloudora iOS. Opcja `tests_only` uruchamia testy bez pakowania aplikacji. W Actions pobierz artefakt Cloudora-Modern-unsigned i rozpakuj ZIP. Tag v1.9.1-alpha publikuje prerelease po przejściu testów i walidacji binarium. Numer marketingowy w Info.plist ma format Apple 1.9.1. Numer kompilacji odróżnia kolejne paczki. Tag oraz nazwa IPA opisują kanał alpha.

GitHub Pages podaje wspólny katalog AltStore i Feather, a pliki IPA pobierane są z GitHub Releases. Do Nginx rozpakuj artefakt Nginx-source, zachowaj poprzednie pliki apps/ i wygeneruj adresy dla własnego hosta:

```sh
python3 scripts/source.py Cloudora-1.9.1-alpha.ipa --label 1.9.1-alpha --base https://cloudora.example.org --notes "Diagnostyka połączeń"
```

Dopasuj domenę i certyfikaty w deploy/cloudora.conf. Pliki kluczy podpisujących aplikacje pozostają na urządzeniu użytkownika.

[Format AltStore](https://faq.altstore.io/developers/make-a-source) · [Feather](https://github.com/claration/feather) · [Login Flow v2](https://docs.nextcloud.com/server/latest/developer_manual/client_apis/LoginFlow/index.html). Projekt niezależny, licencja MIT.
