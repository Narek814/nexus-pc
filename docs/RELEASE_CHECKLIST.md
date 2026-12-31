# Чек-лист релиза

## Секреты GitHub Actions

Значения заводит только владелец: Settings → Secrets and variables → Actions. В репозитории и логах значений нет.

| Имя в GitHub Secrets | Где используется | Если не задано |
|----------------------|------------------|----------------|
| `NEXUS_ACCOUNT_URL` | `ios.yml`, сборка Release (build setting `NEXUS_ACCOUNT_URL`, `ios/project.yml`); `ci.yml`, job `installer`, `dotnet publish` агента (`-p:NexusAccountServerUrl`) | пустое значение: в iOS Release раздел «Аккаунт» скрыт, в агенте клиент аккаунта выключен |
| `NEXUS_ACCOUNT_ANON_KEY` | там же (`NEXUS_ACCOUNT_ANON_KEY` / `-p:NexusAccountAnonKey`) | то же |
| `SUPABASE_ACCESS_TOKEN` | `backend-deploy.yml` (ручной деплой Edge Functions в проект `uiaqkoqpubbudjnuhkvk`) | workflow падает на шаге Check token |

Примечания:
- `NEXUS_ACCOUNT_ANON_KEY` — публичный anon-ключ Supabase, он попадает в бинарники. Ключ `service_role` сюда не класть никогда.
- В тестовых job'ах (`dotnet`, `backend-sql`, сборка агента для тестов в `ios.yml`) эти значения не передаются.
- `SUPABASE_ACCESS_TOKEN` лучше хранить как секрет окружения `production`; в окружении включить Required reviewers.
- В pull request из форков секреты недоступны, сборки идут с пустыми значениями.
- Миграции `backend-deploy.yml` не применяет: нужен `supabase migration repair`, это отдельное решение владельца.
- `pages.yml` передаёт в `ci.yml` только `NEXUS_ACCOUNT_URL` и `NEXUS_ACCOUNT_ANON_KEY`: опубликованный на сайте агент собран с сервером аккаунтов. Если версия задана (публикация или ручной запуск `ci.yml`), а одно из значений пустое, сборка установщика падает.
- Адрес связи на сайте: переменная репозитория (не секрет) `CONTACT_EMAIL`; если пуста — `nexuspc.support@gmail.com`. `pages.yml` проверяет формат адреса и падает при неверном.

## Исходники сторонних компонентов (до первой публикации сайта)

Без копий исходников OpenRGB, Qt, PawnIOLib и PawnIO.Modules сайт не публикуется: `pages.yml` падает, пока в `tools/pages/third-party-sources/sources.lock` есть `PENDING`. С 0.3.3 драйвер PawnIO и `PawnIO_setup.exe` не поставляются, поэтому `PawnIO-2.2.0-src` в новых выпусках нет (он остаётся только в `third-party-sources-v1`/`v2`, их не трогать).

| # | Шаг | Кто |
|---|-----|-----|
| S1 | Тег `PawnIO.Modules` для модулей (*.bin) в архиве OpenRGB 1.1 — `0.2.11`; PawnIOLib.dll — коммит `aef64eb8810d93791dd24d8c318db2e3b119b264` (закреплён в workflow) | — |
| S2 | Actions → «Third-party sources (GitHub Release)» → Run workflow: `tag` = следующий свободный `third-party-sources-vN` (для 0.3.3 — `third-party-sources-v3`), `pawnio_modules_tag` = `0.2.11` | владелец |
| S3 | Job зелёный; в Summary — коммит PawnIOLib, коммит PawnIO.Modules, готовые строки для `sources.lock` | владелец |
| S4 | Заменить в `sources.lock` строки на строки из Summary для: OpenRGB, qtbase, qt5compat, PawnIOLib-aef64eb-src.tar.gz, PawnIO.Modules-0.2.11-src.tar.gz, sbom.spdx.json (все URL — на новый тег). Строки `PawnIO-2.2.0-src.tar.gz` быть не должно. OpenRGB, qtbase, qt5compat и PawnIO.Modules должны совпасть с прежними хешами | владелец / release-manager |
| S5 | При смене состава компонентов — новый запуск со следующим `third-party-sources-vN`, обновить все URL в `sources.lock` | владелец |
| S6 | Релиз `third-party-sources-vN` не удалять, пока на сайте предлагается установщик этой версии | владелец |
| S7 | Открыто: текст лицензии Microsoft для `dxil.dll` (`licenses/DXIL-LICENSE-PENDING.txt`) — нужен номер релиза DXC из OpenRGB 1.1 | владелец |

## Пауза скачивания

Причина: официальную (проприетарную) сборку PawnIO нельзя распространять вместе с OpenRGB (GPLv2+), а текущий установщик содержит оба. Установщик снят с сайта до версии без PawnIO.

| # | Шаг | Кто |
|---|-----|-----|
| P1 | Actions → «Pages (site + installer)» → Run workflow: `version` = любая корректная `X.Y.Z`, флажок `downloads_paused` включён. Job `CI` пропускается (skipped) | владелец |
| P2 | Summary job `site`: «downloads paused»; `release.json` содержит `"DOWNLOADS_PAUSED":"true"` без `SIZE_MB`/`SHA256`/`DOWNLOAD_URL` | владелец |
| P3 | На сайте нет ссылки на установщик; job `release` пропущен (skipped). Прежние релизы `installer-v*` остаются скачиваемыми по прямой ссылке — удалить их вручную, если нужно | владелец |
| P4 | `downloads/third-party-sources/` по-прежнему опубликован: `index.html`, `src/SHA256SUMS` (проверяется `sha256sum -c` в CI), `licenses/` — обязательство GPL за уже распространённые копии | владелец |
| P5 | Снять паузу (`DOWNLOADS_PAUSED`) — только после того, как 0.3.3 (установщик без PawnIO) принят QA (NP-5) и аудитом лицензий (NP-4): обычный запуск с `downloads_paused` выключенным и `version` = `0.3.3`, затем шаги ниже | владелец |
| P6 | Payload без `PawnIO_setup.exe`: в логе job `installer` есть «ok: payload.zip has no PawnIO/ entries», в `manifest.json` нет путей `PawnIO/` | владелец / qa-engineer |

## Публикация сайта и установщика (GitHub Pages)

Подробно — `docs/SITE.md`, раздел «Публикация». Перед шагом 3 выполнены S1–S4.

| # | Шаг | Кто |
|---|-----|-----|
| 1 | Последний CI на `main` зелёный (включая job `installer`) | владелец |
| 2 | Settings → Pages → Source = GitHub Actions (один раз) | владелец |
| 3 | Actions → «Pages (site + installer)» → Run workflow, `version` = `X.Y.Z` выше всех `0.2.<run_number>` | владелец |
| 4 | Все job'ы зелёные; в Summary job `site` — SHA-256 и размер | владелец |
| 5 | На сайте: версия, размер, SHA-256 совпадают; кнопка «Скачать» ведёт в GitHub Releases, там же лежит `NexusPC-Setup.exe.sha256`; `Get-FileHash` скачанного файла совпадает | владелец |
| 6 | Скачанный установщик ставится на чистом ПК (SmartScreen: файл не подписан — ожидаемо) | владелец |
| 7 | Страница лицензий: ссылки «исходники» ведут на `downloads/third-party-sources/`, тексты лицензий открываются; `downloads/third-party-sources/src/SHA256SUMS` открывается, все ссылки на копии исходников рабочие | владелец |
