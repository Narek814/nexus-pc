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
- `pages.yml` секреты не использует и в `ci.yml` их не передаёт: опубликованный на сайте агент собран без сервера аккаунтов.
- Адрес связи на сайте: переменная репозитория (не секрет) `CONTACT_EMAIL`; если пуста — `nhakobyan989@gmail.com`. `pages.yml` проверяет формат адреса и падает при неверном.

## Исходники сторонних компонентов (до первой публикации сайта)

Без копий исходников OpenRGB, Qt, PawnIO и PawnIO.Modules сайт не публикуется: `pages.yml` падает, пока в `tools/pages/third-party-sources/sources.lock` есть `PENDING`.

| # | Шаг | Кто |
|---|-----|-----|
| S1 | Узнать у автора PawnIO тег `PawnIO.Modules`, соответствующий модулям (*.bin, PawnIOLib.dll) в архиве OpenRGB 1.1 | владелец |
| S2 | Actions → «Third-party sources (GitHub Release)» → Run workflow: `tag` = `third-party-sources-v1`, `pawnio_modules_tag` = тег из S1. Если тега нет — оставить пустым (Modules помечаются pending, сайт останется заблокирован) | владелец |
| S3 | Job зелёный; в Summary — коммит PawnIO 2.2.0, список подмодулей в логе, готовые строки для `sources.lock` | владелец |
| S4 | Заменить строки `PENDING` в `sources.lock` строками из Summary (для Modules — с реальным именем файла вместо `TAG`); OpenRGB должен совпасть с закреплённым хешем | владелец / release-manager |
| S5 | Если тег Modules появился позже — новый запуск с `tag` = `third-party-sources-v2`, обновить все URL в `sources.lock` на v2 | владелец |
| S6 | Релиз `third-party-sources-vN` не удалять, пока на сайте предлагается установщик этой версии | владелец |
| S7 | Открыто: текст лицензии Microsoft для `dxil.dll` (`licenses/DXIL-LICENSE-PENDING.txt`) — нужен номер релиза DXC из OpenRGB 1.1 | владелец |

## Пауза скачивания

Причина: официальную (проприетарную) сборку PawnIO нельзя распространять вместе с OpenRGB (GPLv2+), а текущий установщик содержит оба. Установщик снят с сайта до версии без PawnIO.

| # | Шаг | Кто |
|---|-----|-----|
| P1 | Actions → «Pages (site + installer)» → Run workflow: `version` = любая корректная `X.Y.Z`, флажок `downloads_paused` включён. Job `CI` пропускается (skipped) | владелец |
| P2 | Summary job `site`: «downloads paused»; `release.json` содержит `"DOWNLOADS_PAUSED":"true"` без `SIZE_MB`/`SHA256`/`DOWNLOAD_PATH` | владелец |
| P3 | На сайте нет ссылки на установщик; `downloads/NexusPC-Setup.exe` и `.sha256` отдают 404 (job `site` падает, если они попали в артефакт) | владелец |
| P4 | `downloads/third-party-sources/` по-прежнему опубликован: `index.html`, `src/SHA256SUMS` (проверяется `sha256sum -c` в CI), `licenses/` — обязательство GPL за уже распространённые копии | владелец |
| P5 | Снять паузу — только с установщиком без PawnIO: обычный запуск с `downloads_paused` выключенным, затем шаги ниже | владелец |

## Публикация сайта и установщика (GitHub Pages)

Подробно — `docs/SITE.md`, раздел «Публикация». Перед шагом 3 выполнены S1–S4.

| # | Шаг | Кто |
|---|-----|-----|
| 1 | Последний CI на `main` зелёный (включая job `installer`) | владелец |
| 2 | Settings → Pages → Source = GitHub Actions (один раз) | владелец |
| 3 | Actions → «Pages (site + installer)» → Run workflow, `version` = `X.Y.Z` выше всех `0.2.<run_number>` | владелец |
| 4 | Все job'ы зелёные; в Summary job `site` — SHA-256 и размер | владелец |
| 5 | На сайте: версия, размер, SHA-256 совпадают; `downloads/NexusPC-Setup.exe.sha256` открывается; `Get-FileHash` скачанного файла совпадает | владелец |
| 6 | Скачанный установщик ставится на чистом ПК (SmartScreen: файл не подписан — ожидаемо) | владелец |
| 7 | Страница лицензий: ссылки «исходники» ведут на `downloads/third-party-sources/`, тексты лицензий открываются; `downloads/third-party-sources/src/SHA256SUMS` открывается, все ссылки на копии исходников рабочие | владелец |
