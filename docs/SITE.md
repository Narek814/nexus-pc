# Сайт Nexus PC

Статический сайт EN/RU (`site/`), спецификация — `docs/design/site.md`. Хостинг — GitHub Pages, все ссылки относительные. Без внешних зависимостей: сборка — `python3` (только стандартная библиотека).

## Структура

| Путь | Что |
|------|-----|
| `site/build.py` | генератор страниц + проверки (плейсхолдеры, ссылки, внешние ресурсы, inline-скрипты/стили, CSP) |
| `site/i18n/en.json`, `ru.json` | тексты (ключи из `docs/design/site.md` §4) |
| `site/static/` | CSS, JS (только улучшения), логотип, favicon (копия `NexusPC.ico`), тексты лицензий |
| `site/config.example.json` | значения **только для предпросмотра** |
| `site/test_build.py` | тесты сборки |
| `site/dist/` | результат (в `.gitignore`) |

Страницы (EN `/x/`, RU `/ru/x/`): главная, `privacy`, `licenses`, `terms`, `support`, `security`, плюс `404.html`. Текстовые страницы `terms`/`support`/`security` описаны в `DOC_PAGES` (`build.py`); в текстах i18n ссылки пишутся как `[текст](@цель)` (`@terms`, `@privacy`, `@security`, `@support`, `@licenses`, `@download`, `@repoSecurity`, `@eula`), `{CONTACT_EMAIL}` превращается в `mailto:`; при пустом `CONTACT_EMAIL` вместо адреса — `docContactPending`. Подвал всех страниц — `FOOTER_PAGES` + «Исходный код». Тексты этих страниц (SITE-LEGAL-1) написаны разработчиком сайта, не взяты из `docs/design/site.md`; `terms` и `privacy` утверждены владельцем к публикации (без пометки «Черновик»). В `privacy` (ADS-2) есть раздел о рекламе в iPhone-приложении (`privAds*`: AdMob/UMP/ATT, полноэкранная реклама после некоторых действий (без чисел), собираемые SDK данные, основание — согласие, отказ, Pro без рекламы, ссылки `@googlePrivacy`/`@googlePartners`); даты редакции политики и условий — константы `PRIVACY_REVISION` и `TERMS_REVISION` в `build.py` (не `RELEASE_DATE`). Разделы GDPR (`privController*`, `privBasis*`, `privTransfer*`, `privRights*`): оператор — Lusine Vardanyan; адрес для обращений берётся из `CONTACT_EMAIL` (nexuspc.support@gmail.com), при пустом — `docContactPending`.

## Сборка

```
python3 -I site/build.py --config release.json [--out site/dist] [--artifacts DIR]
python3 -I site/test_build.py
```

`release.json`: `VERSION`, `SIZE_MB`, `SHA256` (64 hex), `DOWNLOAD_URL` (только установщик из GitHub Releases этого репозитория: `…/releases/download/installer-vX.Y.Z-N/NexusPC-Setup.exe`), `THIRD_PARTY_SOURCES_PATH` (путь от корня сайта, без `/` в начале), `RELEASE_DATE`, `YEAR` — обязательны; `CONTACT_EMAIL` — пусто → блок «Связь» скрыт.
`DOWNLOADS_PAUSED` (`"true"`/пусто) — пауза скачивания: `DOWNLOAD_URL`, `SIZE_MB`, `SHA256` необязательны, кнопки «Скачать» (герой, Free/Pro, Support) заменены текстом `downloadPaused`, блок версии/SHA-256 скрыт, файл установщика в `--artifacts` не нужен; ссылки на исходники сторонних компонентов и страницу лицензий остаются.
Сборка падает (код 1): пустое обязательное значение, оставшийся `{…}`, битая ссылка или якорь, внешняя загрузка, inline-скрипт/стиль, нет CSP. С `--artifacts DIR` дополнительно проверяется, что исходники лежат по указанному пути; без него — предупреждение.
Версия OpenRGB берётся из `windows/ThirdParty/README.md`. Драйвер PawnIO в установщик не входит (с 0.3.3): на сайте его нет на странице лицензий, а FAQ и шаг «Установка» (`pawnioNote`, ссылка на https://pawnio.eu/, показывается и в режиме паузы) говорят, что его ставят отдельно. Версии PawnIOLib (commit aef64eb) и PawnIO.Modules (0.2.11) зафиксированы в `licenses_page` в `site/build.py` по `windows/ThirdParty/sources.lock` — при их обновлении правятся вручную.

Установщик и архивы исходников в репозиторий не кладутся: исходники релизный процесс добавляет рядом с `dist/`, установщик выкладывает в GitHub Releases.

## Публикация (GitHub Pages)

Адрес сайта: https://narek814.github.io/nexus-pc/.

- Запуск только вручную: `.github/workflows/pages.yml` (Actions → «Pages (site + installer)», ветка `main`, параметр `version` X.Y.Z — выше любой 0.2.N, напр. `0.3.0`). Секреты не используются.
- Один раз: Settings → Pages → Source = GitHub Actions (сделано владельцем).
- Jobs: `check-version`, `ci` (весь `ci.yml`), `site`, `release`, `deploy`.
- Установщик и `NexusPC-Setup.exe.sha256` отдаются из GitHub Releases, а не из Pages (там кэш 10 минут и заметная пауза перед скачиванием). Job `release` (права `contents: write`) создаёт релиз и тег `installer-v<версия>-<номер запуска>` до публикации сайта.
- Пауза скачивания не убирает уже выложенные релизы: чтобы файл перестал скачиваться, удалите релизы `installer-v*` вручную.
- В `downloads/`: `third-party-sources/` (из `tools/pages/third-party-sources/`; исходники по `sources.lock` из GitHub Release, наполняется `.github/workflows/third-party-sources.yml`).
- Публикация падает, пока в `sources.lock` есть `PENDING`.
- Установщик не подписан: SmartScreen → «Подробнее» → «Выполнить в любом случае». SHA-256 сверять: `Get-FileHash .\NexusPC-Setup.exe -Algorithm SHA256`.

## Тарифы (`#pricing`)

Раздел между `#features` и `#security` (спецификация §4.11): карточки Free / Pro, тексты `pr*` в i18n. Обе кнопки — скачивание установщика (`{DOWNLOAD_URL}`); оплаты и входа на сайте нет, JS не нужен. Слово «Pricing»/«Тарифы» в `featuresNote` — ссылка на `#pricing` (сборка падает, если слово не найдено). Тест — `test_pricing_section`.

## Ограничения

- `404.html` использует пути от корня сайта: при 404 на вложенном URL (`/ru/xxx/`) стили не загрузятся, текст и ссылки «на главную» остаются (без inline-стилей из-за CSP иначе не решить).
- Язык по умолчанию — EN, без автоперенаправления (спецификация §2.1).
