# DoL+ RU Launcher для iPhone

Маленькое приложение-обёртка: показывает список версий игры из своей папки и запускает выбранную версию на весь экран.

Игра в приложение **не входит**. Папку с игрой нужно один раз скопировать в `Файлы → На моём iPhone → DoL+ RU`.

## Что внутри

- `Sources/` — код приложения.
- `Support/Info.plist` — настройки приложения.
- `project.yml` — описание проекта для XcodeGen.
- `.github/workflows/build-ios.yml` — сборка IPA через GitHub Actions.

## Скачивание

Постоянные ссылки на последнюю версию:

```
https://github.com/Stalk90/dol-plus-ru/releases/latest/download/DoLPlusLauncher.ipa
https://github.com/Stalk90/dol-plus-ru/releases/latest/download/DoLPlus_iOS_RU.zip
```

Они не меняются при выпуске новых версий.

## Источник для SideStore

Добавь в SideStore → Sources:

```
https://cdn.jsdelivr.net/gh/Stalk90/dol-plus-ru@QoL-apps/source.json
```

Тогда SideStore будет видеть новые версии приложения и предлагать обновление.

## Сборка IPA на GitHub

1. Создай **публичный** репозиторий, например `dol-plus-ru`.
2. Загрузи в него все файлы проекта:
   - `project.yml`
   - папку `Sources`
   - папку `Support`
   - файл `.github/workflows/build-ios.yml`
3. Открой вкладку **Actions**.
4. Слева выбери **Build DoLPlusLauncher IPA**.
5. Нажми **Run workflow** → **Run workflow**.
6. Дождись зелёной галочки.
7. Открой завершённый запуск и скачай артефакт **DoLPlusLauncher-ipa**.
8. Распакуй его — внутри будет `DoLPlusLauncher.ipa`.

## Установка на iPhone

1. Скачай `DoLPlusLauncher.ipa` на iPhone в «Файлы».
2. Открой SideStore → **My Apps** → **+**.
3. Выбери `DoLPlusLauncher.ipa`.
4. Дождись установки и доверь сертификат в настройках iPhone.

Если SideStore не ставит IPA, используй iLoader → **Импорт IPA**.

## Добавление игры

1. Запусти приложение один раз, чтобы появилась папка `DoL+ RU` в «Файлах».
2. Открой `Файлы → На моём iPhone → DoL+ RU`.
3. Скопируй туда папку `DoLPlus_iOS_RU` целиком.
4. Внутри должны быть:
   - `DoLPlus_RU.html`
   - `img/`
5. Открой приложение, нажми **Обновить список**.
6. Выбери версию и нажми Play.

## Быстрые сохранения

В игре нажми кнопку **⋯** в правом верхнем углу:

- **Быстрое сохранение** — сохраняет в `Documents/QuickSave.save`.
- **Быстрая загрузка** — загружает этот файл.
- **Экспорт в файл…** — системное меню «Поделиться», можно сохранить в iCloud Drive.
- **Импорт из файла…** — выбрать `.save` из «Файлов».

Обычные слоты сохранений игры тоже работают и хранятся внутри приложения.

## Обновления игры

Приложение само проверяет последний релиз репозитория:

```
Stalk90/dol-plus-ru
```

Первый запуск без игры: приложение автоматически скачает последний релиз.
Если игра уже есть: при выходе новой версии появится кнопка «Обновить игру».

В релиз нужно прикреплять файл с точным именем:

```
DoLPlus_iOS_RU.zip
```

Ссылка для проверки:

```
https://github.com/Stalk90/dol-plus-ru/releases/latest/download/DoLPlus_iOS_RU.zip
```
