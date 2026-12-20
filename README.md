# PortConnect

Запуск Windows-игр и программ на macOS: аналог PortProton, только для Mac.
Нативное приложение на SwiftUI поверх Wine, Rosetta 2 и слоёв DirectX → Metal.

```
┌──────────────────────── PortConnect.app (SwiftUI) ─────────────────────────┐
│ Бутылки · Программы · Магазины · Настройки · Журнал · Среды Wine            │
└───────────────┬────────────────────────────────────────────────────────────┘
                │ PortConnectCore (Swift)          portconnect-cli (ярлыки, CI)
┌───────────────▼────────────────────────────────────────────────────────────┐
│ Wine (сборки Gcenx: CrossOver / Stable / Devel / Staging) под Rosetta 2     │
│ DirectX: WineD3D (OpenGL) · DXVK-macOS → MoltenVK · D3DMetal из Apple GPTK  │
└────────────────────────────────────────────────────────────────────────────┘
```

## Что умеет прототип

- **Среды Wine.** Сборки Wine для macOS скачиваются из GitHub-релизов Gcenx
  (`Gcenx/game-porting-toolkit`, `Gcenx/macOS_Wine_builds`). Wine, уже установленный через
  Homebrew (`wine-stable`, `game-porting-toolkit`), подхватывается сам.
- **D3DMetal.** Рекомендуемая среда «Game Porting Toolkit» (сборка Gcenx на основе
  CrossOver) уже содержит D3DMetal. В любую другую скачанную среду D3DMetal можно
  импортировать из официального образа Apple GPTK: создаётся APFS-клон среды
  с D3DMetal, исходная среда не меняется.
- **DXVK.** Загрузка DXVK-macOS, копирование DLL в префикс и нужные `WINEDLLOVERRIDES`.
- **Бутылки** (отдельные префиксы): версия Windows, графический слой, MSync/ESync,
  Retina с DPI 192, ⌘ работает как Ctrl, Metal HUD и DXVK HUD, AVX для Rosetta,
  DLL overrides, переменные окружения.
- **Программы.** Ярлыки из меню «Пуск» находятся сами. Программы можно закреплять,
  задавать им аргументы и переменные, создавать ярлыки в `~/Applications/PortConnect`
  (видны в Launchpad).
- **Магазины в один клик:** Steam (тихая установка), Epic Games Store (MSI, тихая),
  GOG Galaxy, Battle.net.
- **Запуск .exe, .msi, .bat и .lnk:** кнопкой, перетаскиванием в окно или через
  «Открыть с помощью → PortConnect» в Finder.
- **Журнал** каждого запуска, инструменты Wine (winecfg, regedit, taskmgr…),
  «Завершить все процессы».
- **Rosetta 2:** проверка и установка из приложения.

## Установка

Готовая сборка: релиз **latest** в этом репозитории, файл `PortConnect.dmg`.
Приложение не подписано, поэтому при первом запуске: правый клик → «Открыть».

Сборка из исходников (нужны Xcode 15+ и macOS 14+):

```bash
./scripts/build_app.sh && open build/PortConnect.app
```

## CLI

`portconnect-cli` лежит внутри приложения: `PortConnect.app/Contents/MacOS/portconnect-cli`.

```bash
portconnect-cli runtime-install gptk
portconnect-cli create "Игры"
portconnect-cli store-install igry steam
portconnect-cli run igry ~/Downloads/setup.exe
```

## Ограничения

- Игры с анти-читом уровня ядра (Vanguard, часть EAC/BattlEye) под Wine не работают.
- D3DMetal работает только со сборками Wine на основе CrossOver (канал «Game Porting Toolkit»).
- Wine для macOS собран под x86-64 и идёт через Rosetta 2. По планам Apple,
  после macOS 27 Rosetta останется только в урезанном виде, для игр.

## CI

`.github/workflows/build.yml`:
- `app`: юнит-тесты, сборка `.app` и `.dmg`, публикация в релиз `latest`;
- `wine-smoke`: на чистом macOS-раннере скачивает Wine, создаёт бутылку, выполняет
  Windows-команды, включает DXVK и пробует поставить Steam. Журнал выкладывается
  в релиз `ci-logs`.
