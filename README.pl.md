<div align="center">

[English](README.md) · **Polski**

# ClaudeRotate

**Wszystkie Twoje konta Claude pod jednym kliknięciem. Za darmo, otwarty kod, 100% lokalnie.**

[![Build](https://github.com/mateuszcopik7/ClaudeRotate/actions/workflows/build.yml/badge.svg)](https://github.com/mateuszcopik7/ClaudeRotate/actions/workflows/build.yml)
[![Licencja: MIT](https://img.shields.io/badge/licencja-MIT-blue.svg)](LICENSE)

[**Pobierz na Maca**](https://github.com/mateuszcopik7/ClaudeRotate/releases/latest) · [**Pobierz na Windows (beta)**](https://github.com/mateuszcopik7/ClaudeRotate/releases/latest)

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/panel-dark.png">
  <img src="docs/panel-light.png" width="340" alt="Panel ClaudeRotate z trzema przykładowymi kontami i limitami">
</picture>

<sub>Dane przykładowe. Program jest po angielsku.</sub>

</div>

> Projekt nieoficjalny. Anthropic go nie stworzył, nie zatwierdził i nie wspiera. „Claude” to znak towarowy Anthropic.

## Wszystko zostaje na Twoim komputerze

- **ClaudeRotate nie łączy się z siecią.** Bez serwera, konta, śledzenia i sprawdzania aktualizacji.
- **Nie odszyfrowuje logowań.** Przenosi je jako zamknięte pliki, które umie otworzyć tylko Claude.
- **Limity czyta z plików, które Claude już zapisał na dysku.** O nic nie pyta w internecie.
- **Możesz to sprawdzić.** [`scripts/check-local.sh`](scripts/check-local.sh) przerywa budowanie, gdy pojawi się kod sieciowy. Testy na Macu działają też z zablokowaną siecią.

Sam Claude nadal łączy się z Anthropic, tak jak zawsze.

## Co robi

| | Mac | Windows (beta) |
|---|:---:|:---:|
| Konta Claude Desktop bez limitu | ✓ | ✓ |
| Profile Claude Code bez limitu, kilka naraz | ✓ | ✓ |
| Zmiana konta z paska menu lub zasobnika | ✓ | ✓ |
| Limit 5-godzinny i tygodniowy każdego konta | ✓ | ✓ |
| Sprzątanie cache i zakończonych worktree | ✓ | ✓ |
| Zamykanie zapomnianych serwerów | ✓ | – |
| Import z Multi Claude i folderów `Claude-*` | ✓ | – |
| Import profili CLI `claude-switch` | ✓ | ✓ |

Claude Desktop działa na jednym koncie naraz. Sesje Code i ustawienia na dysku zostają, zmienia się tylko login.

## Instalacja

**Mac** (macOS 14 lub nowszy, Apple silicon albo Intel)

1. Pobierz `ClaudeRotate-mac.zip`, rozpakuj i przenieś aplikację do Programów.
2. Otwórz ją. macOS ją zablokuje, bo Apple jej nie sprawdziło.
3. Wejdź w **Ustawienia systemowe → Prywatność i ochrona** i kliknij **Otwórz mimo to**.

Wersja na Maca też jest wczesna. Samą metodę sprawdzono na dwóch prawdziwych kontach, ale to wydanie przeszło tylko testy automatyczne.

**Windows 10 lub 11 (beta)**

1. Pobierz i uruchom `ClaudeRotate-windows-beta.exe`.
2. SmartScreen może ostrzec, bo plik nie jest podpisany. Wybierz **Więcej informacji → Uruchom mimo to**.

> **Beta znaczy:** wersja Windows przeszła testy na sztucznych danych, ale nie sprawdzono jej z prawdziwym logowaniem. Nieudana zmiana konta cofa się sama. Mimo to może być trzeba zalogować się ponownie. [Napisz, jak poszło.](https://github.com/mateuszcopik7/ClaudeRotate/issues)

Pliki możesz porównać z `SHA256SUMS.txt` albo zbudować program samodzielnie.

## Jak używać

1. Zaloguj się do Claude. Konto samo pojawi się w ClaudeRotate.
2. Wybierz **Add → Claude account**. Claude otworzy ekran logowania. Zaloguj się na kolejne konto.
3. Kliknij konto, żeby się przełączyć. Claude otworzy się już zalogowany.

**Zmiana konta zamyka Claude, więc najpierw dokończ działające sesje Code.**

Nie używaj **Log out** w Claude do zmiany konta. To kończy zapisane logowanie.

## Warto wiedzieć

- **Limity bywają stare.** Panel pokazuje, kiedy Claude je zapisał. Z naszych obserwacji robi to co około 15 minut i przestaje, gdy przez dobę nie otworzysz jego własnej ikony w pasku menu.
- **`?` znaczy, że Claude nie zapisał jeszcze limitów tego konta.** Gdy dwa konta mają wspólny zespół, limity może pokazać tylko jedno.
- **Sprzątanie niczego samo nie zaznacza.** Foldery trafiają do Kosza. Worktree z niezapisanymi zmianami lub commitami, których nie ma nigdzie indziej, nie są proponowane.
- **Claude może zmienić format plików** w każdej aktualizacji. Gdy coś się nie zgadza, ClaudeRotate przerywa i przywraca login.
- **Używaj tylko własnych kont** i przestrzegaj [regulaminu Anthropic](https://www.anthropic.com/legal/consumer-terms).

## Gdzie są dane

| | Mac | Windows |
|---|---|---|
| Zapisane logowania | `~/Library/Application Support/ClaudeRotate` | `%LOCALAPPDATA%\ClaudeRotate` |
| Profile Claude Code | `~/.claude-rotate` | `%USERPROFILE%\.claude-rotate` |

**Usuwanie:** zamknij i skasuj aplikację, potem te foldery. Skasowanie folderów usuwa zapisane logowania. Nikomu ich nie wysyłaj.

## Budowanie

```bash
./mac/build.sh
```

```powershell
dotnet publish windows -c Release -o build
```

## Licencja

[MIT](LICENSE)
