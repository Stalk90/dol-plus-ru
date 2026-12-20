# DoL+ RU для iOS — Q&A по решениям сессии

Краткий справочник: какие проблемы возникали и что реально помогло.
Актуальная версия на момент записи: **1.9.1 (build 11)**.

> **Это пользовательская русская копия.** Английский канонический справочник:
> `docs/ai/TROUBLESHOOTING.md`. Обновляй этот файл, когда меняется
> пользовательская информация или нужен новый раздел.
>
> **Это основной источник по проблемам iOS-приложения.**
> Если возникла новая проблема — сначала проверь этот файл.
> После решения допиши новый раздел в формате
> «Проблема / Причина / Решение / Файл». Старые решения не удаляй:
> если подход перестал работать, пометь его как устаревший.

Постоянные ссылки:

```
Приложение: https://github.com/Stalk90/dol-plus-ru/releases/latest/download/DoLPlusLauncher.ipa
Игра:       https://github.com/Stalk90/dol-plus-ru/releases/latest/download/DoLPlus_iOS_RU.zip
Источник:   https://raw.githubusercontent.com/Stalk90/dol-plus-ru/QoL-apps/source.json
```

---

## 1. Масштаб игры

### 1.1. `pageZoom` уменьшал картинки, но текст и блоки оставались большими

**Проблема:** при `WKWebView.pageZoom < 1` страница перестраивалась, картинки
с `max-width: 100%` ужимались, а шрифты и блоки визуально оставались крупными.
На 60% было невозможно открыть вкладку сохранений.

**Что не сработало:** `pageZoom` (версии 1.5–1.6, 1.8). На iOS он ведёт себя
не как полноценный браузерный зум и меняет раскладку неравномерно.

**Решение:** отказаться от `pageZoom` для масштаба.

### 1.2. Нативный zoom `scrollView` давал чёрные поля

**Проблема:** `webView.scrollView.setZoomScale(0.6)` уменьшал всю страницу,
но она занимала только часть экрана, вокруг были чёрные полосы. В портрете
смена масштаба иногда не давала эффекта, в ландшафте экран обрезался.

**Что не сработало:** `scrollView.zoomScale`, `minimumZoomScale`/`maximumZoomScale`
(версии 1.7 и 1.9 build 10). Это визуальное уменьшение готовой картинки,
а не перестройка страницы.

**Решение:** не использовать scroll-zoom для меню масштаба.

### 1.3. Рабочий масштаб: виртуальный размер WebView + `CGAffineTransform`

**Решение (версия 1.9.1):**

- WebView кладётся в контейнер `GameContainerView`;
- контейнер задаёт WebView размер `bounds / zoom` (то есть при 0.6 — шире экрана);
- сверху применяется `CGAffineTransform(scaleX: zoom, y: zoom)`;
- `anchorPoint = (0, 0)`, `position = .zero` — масштаб идёт от левого верхнего угла;
- страница перестраивается под виртуальную ширину, поэтому **заполняет экран
  и не оставляет чёрных полос**;
- при повороте контейнер пересчитывает размер — обрезки нет.

Файл: `D:\Games\DoLPlus\DoLPlusLauncher\Sources\GameWebView.swift`.

Ключевая формула:

```swift
let layoutSize = CGSize(width: bounds.width / zoom, height: bounds.height / zoom)
webView.layer.anchorPoint = CGPoint(x: 0, y: 0)
webView.layer.position = .zero
webView.bounds = CGRect(origin: .zero, size: layoutSize)
webView.transform = CGAffineTransform(scaleX: zoom, y: zoom)
```

### 1.4. Pinch и меню масштаба

- `UIPinchGestureRecognizer` навешен на контейнер, меняет тот же `zoom`;
- меню: **50 / 60 / 70 / 80 / 90 / 100 / 110%** и «Сбросить»;
- **100% = 0.6** (прежний удачный вид 60%);
- диапазон: 0.3…1.0;
- выбранный масштаб хранится в `UserDefaults` под ключом `gameZoomScale`
  и восстанавливается при запуске.

### 1.5. Как проверить, какая версия установлена

В приложении:

- лаунчер → раздел **«О приложении»** → `Версия 1.9.1 (11)`;
- в игре → меню **⋯** → первый пункт `Версия 1.9.1 (11)`.

Версия читается из `Info.plist` (`CFBundleShortVersionString` +
`CFBundleVersion`) через `AppInfo.version`.

---

## 2. SideStore и источник

### 2.1. В «About» источника не менялся текст и не было ссылок

**Причина:** SideStore показывает в About **верхнеуровневое поле `description`**
источника, а не `localizedDescription` приложения. В коде SideStore:
`Source.swift` декодирует ключ `description` в `localizedDescription`,
а `SourceDetailContentViewController` выводит его в ячейке About.

**Решение:** ссылки нужно добавлять в оба места:

- верхний `"description"` — то, что видно в About источника;
- `apps[0].localizedDescription` — описание приложения;
- `apps[0].versions[0].localizedDescription` — описание версии.

Ссылки оформляются обычным Markdown:

```json
"description": "Русская версия DoL+ для iOS.\n\n**Скачать игру вручную:** [DoLPlus_iOS_RU.zip](https://github.com/Stalk90/dol-plus-ru/releases/latest/download/DoLPlus_iOS_RU.zip)\n\n**Скачать IPA вручную:** [DoLPlusLauncher.ipa](https://github.com/Stalk90/dol-plus-ru/releases/latest/download/DoLPlusLauncher.ipa)"
```

SideStore рендерит Markdown и открывает ссылки по тапу
(`CollapsingMarkdownView` включает `.link`, `UITextViewDelegate` вызывает
`UIApplication.shared.open`).

### 2.2. Ссылки появились не сразу

**Причина:** `raw.githubusercontent.com` кэширует файл на 5 минут
(`Cache-Control: max-age=300`). Плюс сам SideStore кэширует источник у себя.

**Решение:**

1. подождать ~5 минут после пуша;
2. в SideStore: **Sources → DoL+ RU → Refresh** (потянуть вниз);
3. если не помогло — удалить источник и добавить заново:
   `https://raw.githubusercontent.com/Stalk90/dol-plus-ru/QoL-apps/source.json`.

Проверить содержимое без кэша можно через GitHub API:

```powershell
gh api -H "Accept: application/vnd.github.raw" "repos/Stalk90/dol-plus-ru/contents/source.json?ref=QoL-apps"
```

### 2.3. SideStore не предлагает обновление приложения

**Причина:** обновления через источник работают для приложений, установленных
**из источника**. Если IPA ставился вручную, SideStore не связывает его
с источником и не показывает кнопку Update.

**Решение:**

- либо переустановить приложение из Source (тогда обновления будут приходить);
- либо обновлять вручную: скачать IPA по постоянной ссылке и поставить поверх
  старой версии. Bundle ID не меняется, данные и сохранения остаются.

### 2.4. Ошибка входа SideStore / pairing

**Что помогло в этой сессии:**

- pairing через **`idevice_pair` → Remote pairing**;
- в поле Client Info при входе: **`Mac OS X;`** (без лишнего текста).

Это обходные шаги для окружения без Mac; при обновлении SideStore поведение
может отличаться.

---

## 3. Сборка и релиз

### 3.1. Где собирается IPA

- репозиторий: `Stalk90/dol-plus-ru`, ветка `QoL-apps`;
- workflow: `.github/workflows/build-ios.yml`;
- раннер: `macos-15-intel` (на `macos-15` бывали долгие очереди);
- артефакт: `DoLPlusLauncher-ipa` (внутри `DoLPlusLauncher.ipa`);
- типичное время: 2–14 минут.

Запуск:

```powershell
gh workflow run build-ios.yml --repo Stalk90/dol-plus-ru --ref QoL-apps
gh run list --repo Stalk90/dol-plus-ru --limit 1
```

Отмена застрявшей сборки:

```powershell
gh run cancel <RUN_ID> --repo Stalk90/dol-plus-ru
```

### 3.2. Скачать IPA из Actions

```powershell
$dir="D:\Games\DoLPlus\ipa_out"
gh run download <RUN_ID> --repo Stalk90/dol-plus-ru --name DoLPlusLauncher-ipa --dir $dir
```

Проверка версии внутри IPA (PowerShell + Python):

```powershell
Copy-Item "$dir\DoLPlusLauncher.ipa" "$dir\app.zip" -Force
Expand-Archive "$dir\app.zip" "$dir\ex" -Force
python -c "import plistlib,glob; p=glob.glob(r'$dir\ex\Payload\*.app\Info.plist')[0]; d=plistlib.load(open(p,'rb')); print(d['CFBundleShortVersionString'], d['CFBundleVersion'])"
```

### 3.3. Выложить IPA в релиз

```powershell
gh release upload v1 "$dir\DoLPlusLauncher.ipa" --repo Stalk90/dol-plus-ru --clobber
```

Релиз `v1` — текущий latest. В нём должны лежать **оба** файла:

- `DoLPlusLauncher.ipa`;
- `DoLPlus_iOS_RU.zip`.

### 3.4. Обновить `source.json`

После каждой сборки:

1. узнать фактический размер IPA;
2. заменить `size` в двух местах (приложение и версия);
3. обновить `version` и `versions[0].version`;
4. закоммитить и запушить в `QoL-apps`.

Если `size` не совпадает с реальным файлом, SideStore может отказаться
скачивать/ставить приложение.

### 3.5. Почему версия в меню важна

До 1.9 версия нигде не отображалась, поэтому нельзя было понять, какой IPA
реально установлен. Теперь `Версия X (build Y)` видна в лаунчере и в меню игры.

### 3.6. Раздельные ассеты игры и автопроверка обновлений

С 1.9.2 игра ставится из двух частей по `manifest.json`:
`DoLPlus_RU_html.zip` (~11 МБ) и `DoLPlus_img.zip` (~130 МБ). Лаунчер сверяет
SHA-256 с установленным и качает только изменившееся. С 1.9.3 HTML качается
чанками по 256 КБ через Range-запросы к `DoLPlus_RU.html`, поэтому текстовый
релиз — это десятки килобайт. Старый полный `DoLPlus_iOS_RU.zip` остаётся
в релизе для лаунчеров ≤ 1.9.1.

Проверка обновлений идёт автоматически при запуске, при возврате в приложение
и каждые 15 минут (не чаще раза в 10 минут). Ручная проверка — в лаунчере и
в меню **⋯** игры.

Файлы: `Sources/GameManifest.swift`, `Sources/GameInstaller.swift`,
`Sources/FileDownloader.swift`; сборка ассетов — `E:\AI_projects\dol+\build_game_packs.py`.

### 3.7. Версия перевода и «Что нового»

Версия перевода приходит в `manifest.json` (блок `translation`) и не зависит
от версии приложения:

- в списке «Версии игры» — строка `Перевод: 0.5.12.11-r74`;
- в разделе «О приложении» — `Перевод: …` и кнопка «Что нового в переводе»;
- в меню **⋯** игры — `Перевод …`, пункт «Что нового в переводе» и ручная
  проверка обновлений.

Ченджлог берётся из `E:\AI_projects\dol+\data\translation_notes.json` (сборка кладёт его в
манифест) и кэшируется на устройстве, поэтому виден без сети. Чтобы выпустить
новую сборку перевода, добавь запись в этот файл и выполни
`python build_game_packs.py --upload`.

Фиксированные чанки по 256 КБ не подошли: любая вставка текста сдвигает все
последующие байты, и «менялись» 256 из 258 чанков (99,2% файла). Сейчас
используется content-defined chunking (gear hash, 16–128 КБ): та же правка
затрагивает 3 чанка из 640 (~71 КБ в gzip).

---

## 4. Игра и сохранения

### 4.1. Куда ставится игра

`Documents/game/DoLPlus_RU.html` + папка `img` рядом. Путь фиксированный.

### 4.2. Почему сохранения не теряются при обновлении

Обновление игры распаковывает ZIP и заменяет файлы в том же
`Documents/game`. `localStorage` WebView привязан к контейнеру приложения
и адресу файла, поэтому сохранения остаются.

### 4.3. Быстрые сохранения и импорт/экспорт

Меню **⋯** в правом нижнем углу игры:

- «Быстрое сохранение» — `Save.serialize()` → `Documents/QuickSave.save`;
- «Быстрая загрузка» — читает этот файл;
- «Экспорт в файл…» — share sheet, имя `DoLPlus-YYYY-MM-DD-HH-mm.save`;
- «Импорт из файла…» — `UIDocumentPicker`, затем `DoLSave.import` или
  `DeserializeGame`.

Сохранение DoL нельзя получить вызовом `Save.serialize()` из приложения: в DoL
`Save` — не глобальная переменная страницы (SugarCube держит её в своём
замыкании, наружу игра выставляет только `window.SerializeGame`). Поэтому
`SaveReader` (`Sources/GameSave.swift`) берёт `window.SerializeGame`, а текст
сохранения складывает в `window.__dolLauncherSave` и забирает кусками по
128 КиБ, сверяя длину: сохранение весит мегабайты, и одна огромная строка
может не дойти.

Если сохранить нельзя, приложение пишет конкретную причину:

- «Игра ещё загружается…» — страница не догрузилась, `Save` ещё нет;
- «В этой сцене игра запрещает сохранение…» —
  `Config.saves.isAllowed()` вернул `false` (сцена с тегом `nosave` или
  просмотр сцены);
- «В режиме Железного Человека…» — `$ironmanmode`;
- «Игра не смогла подготовить сохранение: …» — исключение внутри игры.

Файлы: `D:\Games\DoLPlus\DoLPlusLauncher\Sources\GameWebView.swift`,
`Sources\GameSave.swift`.

### 4.4. Первый запуск и автоскачивание

Если игры нет, приложение скачивает по манифесту HTML-пак и пак графики,
проверяет SHA-256, распаковывает их в `Documents/game` и запоминает хеши.
Обновления проверяются автоматически при запуске, при возврате в приложение
и каждые 15 минут, плюс вручную из лаунчера и меню игры.
Файл: `Sources/GameInstaller.swift`.

---

## 5. Оформление и поведение приложения

### 5.1. Полноэкранный режим без рамок safe-area

- `GameWebView(...).ignoresSafeArea()`;
- `statusBarHidden(true)`;
- в `Info.plist`: `UIRequiresFullScreen`, `UIStatusBarHidden`.

Рамки safe-area, которые добавлялись в одной из версий, убраны — они мешали
игре занимать весь экран.

### 5.2. Иконка приложения

Лежит в `Sources/Assets.xcassets/AppIcon.appiconset`, подключена через
`project.yml` (`AppIcon`). В собранном IPA внутри `Payload/*.app` есть
`AppIcon60x60@2x.png` и `AppIcon76x76@2x~ipad.png`.

### 5.3. Файловый доступ

В `Info.plist` включены:

- `UIFileSharingEnabled`;
- `LSSupportsOpeningDocumentsInPlace`.

Поэтому папка приложения видна в «Файлы» → «На моём iPhone» → DoL Plus.

---

## 6. Быстрый чек-лист после новой сборки

1. `Info.plist`: версия и build увеличены.
2. `source.json`: `version`, `versions[0].version`, оба `size`.
3. Сборка в Actions завершилась успешно.
4. IPA скачан, версия внутри проверена.
5. `gh release upload v1 ... --clobber`.
6. `source.json` закоммичен и запушен.
7. Через ~5 минут raw-источник отдаёт новую версию.
8. В приложении видно `Версия X (build Y)`.
9. Проверены pinch, меню масштаба, поворот экрана.
10. Сохранения на месте (быстрое сохранение + импорт/экспорт).

---

## 7. Что не повторять

| Подход | Симптом |
|---|---|
| `WKWebView.pageZoom` | картинки ужимаются, текст/блоки остаются крупными; ломается раскладка |
| `scrollView.setZoomScale` | страница уменьшается целиком, вокруг чёрные поля; в ландшафте обрезка |
| `minimumZoomScale = maximumZoomScale` | масштаб «залипает», смена пункта не даёт эффекта |
| Меню масштаба без запоминания | после перезапуска всё сбрасывается |
| Ссылки только в `localizedDescription` приложения | в About источника их не видно |

**Рабочий вариант:** виртуальный размер WebView + `CGAffineTransform`
(раздел 1.3), плюс меню и pinch, которые меняют один и тот же `zoom`.

---

## 8. Как дополнять этот файл

Новую проблему оформляй отдельным подразделом в подходящем разделе:

```markdown
### N.M. Короткое название проблемы

**Проблема:** что наблюдалось.

**Причина:** почему это происходило (если известна).

**Что не сработало:** какие варианты проверены и почему отброшены.

**Решение:** что именно помогло, с путями к файлам и командами.

**Проверка:** как убедиться, что решение работает.
```

Правила:

- не удаляй старые решения — помечай их как устаревшие;
- указывай версию приложения, в которой решение проверено;
- если решение зависит от iOS/SideStore, указывай это;
- пути к файлам пиши полные, чтобы следующий сеанс мог их сразу открыть.
