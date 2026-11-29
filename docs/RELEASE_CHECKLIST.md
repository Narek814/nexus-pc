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
