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

## Публикация сайта и установщика (GitHub Pages)

Подробно — `docs/SITE.md`, раздел «Публикация».

| # | Шаг | Кто |
|---|-----|-----|
| 1 | Последний CI на `main` зелёный (включая job `installer`) | владелец |
| 2 | Settings → Pages → Source = GitHub Actions (один раз) | владелец |
| 3 | Actions → «Pages (site + installer)» → Run workflow, `version` = `X.Y.Z` выше всех `0.2.<run_number>` | владелец |
| 4 | Все job'ы зелёные; в Summary job `site` — SHA-256 и размер | владелец |
| 5 | На сайте: версия, размер, SHA-256 совпадают; `downloads/NexusPC-Setup.exe.sha256` открывается; `Get-FileHash` скачанного файла совпадает | владелец |
| 6 | Скачанный установщик ставится на чистом ПК (SmartScreen: файл не подписан — ожидаемо) | владелец |
| 7 | Страница лицензий: ссылки «исходники» ведут на `downloads/third-party-sources/`, тексты лицензий открываются | владелец |
