# Prywatność

Cloudora nie zawiera reklam, telemetrii, subskrypcji ani zewnętrznych usług analitycznych. Żądania API trafiają do serwera wskazanego przez użytkownika. Przy logowaniu w przeglądarce obowiązują też zasady operatora serwera i dostawcy tożsamości.

Dane kont trafiają do Keychain na urządzeniu. Wybór wyglądu jest zapisany w UserDefaults. Miniatury pozostają w pamięci, a podglądy i transfery używają plików tymczasowych. Kopie offline trafiają do chronionego katalogu aplikacji wyłączonego z kopii zapasowej. Usunięcie konta usuwa jego lokalne kopie. Pliki wcześniej wyeksportowane do innych aplikacji pozostają w nich.

Systemowy selektor przekazuje wybrane zdjęcia. Skaner używa aparatu na żądanie, a obrazy robocze i PDF-y są przetwarzane lokalnie. Dane PIN-u i konfiguracja biometrii są przechowywane w pęku kluczy. System udostępnia aplikacji wynik rozpoznania biometrycznego, a nie odcisk palca ani obraz twarzy. Udostępnienie linkiem tworzy publiczny odnośnik po potwierdzeniu. Można go odwołać na serwerze Nextcloud.
