# Nexus PC для Windows 0.4.0 — примечание к выпуску и чек-лист

Статус: **не выпущена**. Версия задаётся при публикации: `pages.yml`, вход `version` = `0.4.0` (в `*.csproj` остаётся `0.1.0` — только для локальных сборок; CI передаёт `-p:Version=`). Агент отдаёт в `system.hello` поле `agentVersion` = `"0.4.0"` (`windows/Nexus.Agent/Server/AgentIdentity.cs:15`, `AssemblyVersion.ToString(3)`).

## Release notes (EN)

- Pro features are now checked by the agent on the PC. They require the PC to be signed in to an account with an active Pro plan; otherwise the agent answers `plan.required` / `plan.limit`.
- Free features are unchanged and keep working without an account, server or internet.
- Automation rules are never deleted. After Pro ends they are kept and run again once Pro is back.
- Offline: Pro stays active until the entitlement token expires (24 h) plus a 7-day grace period.
- The PC now keeps its plan up to date on its own: every 10–14 hours and right after a purchase in the iPhone app. You don't need to sign in on the PC again after buying, renewing or getting a refund.

## Примечание к выпуску (RU)

- Pro-функции теперь проверяет агент на ПК. Нужен вход ПК в аккаунт с действующим Pro; иначе агент отвечает `plan.required` / `plan.limit`.
- Free-функции не меняются и работают без аккаунта, сервера и интернета.
- Правила автоматизаций не удаляются. После окончания Pro они сохраняются и снова выполняются, когда Pro вернётся.
- Без связи: Pro действует до конца срока токена (24 ч) и ещё 7 дней льготы.
- ПК сам обновляет сведения о тарифе: каждые 10–14 часов и сразу после покупки в приложении на iPhone. После покупки, продления или возврата Pro входить в аккаунт на ПК заново не нужно.

## Чек-лист выпуска (по порядку; выполняет владелец)

| # | Шаг | Статус |
|---|-----|--------|
| 1 | Ключи сгенерированы без сети: `ent-2026-12` (рабочий), `ent-spare-a`, `ent-spare-b`; запасные — офлайн, зашифрованы (age/gpg), 2 копии | требует действия владельца |
| 2 | Секреты Edge (Supabase): `ENT_ISS=nexus-pc-entitlements`, `ENT_KID=ent-2026-12`, `ENT_SIGNING_KEY_PKCS8_B64` (только рабочий ключ) | требует действия владельца |
| 3 | Backend deploy (миграции и Edge-функции) **до** публикации агента: порядок «сервер → агент» | требует действия владельца |
| 3а | Миграция `20261222000019_pc_refresh_late_retry.sql` применена на боевой базе до установки любой сборки агента 0.4.0 с расписанием, включая тестовую | требует действия владельца |
| 4 | CI на коммите выпуска зелёный, включая job `installer` (`windows-latest`) и тесты Entitlement | готово для PR #29; повторить на `main` |
| 5 | Установщик ставится поверх 0.3.x: сопряжения, автоматизации, настройки сохраняются; у опубликованной сборки `system.hello` → `agentVersion` = `0.4.0`.<br>**Как собирается.** Ручного запуска у `ci.yml` нет: он работает на PR, на push в `main` и по вызову из `pages.yml`. Тестовая сборка — артефакт `NexusPC-Setup` из запуска CI на PR или `main`; её версия `0.2.<run_number>`, не `0.4.0`, поэтому приложение покажет «обновите агент». Версию `0.4.0` ставит только `pages.yml` (`version=0.4.0`), и он сразу публикует установщик на сайте. Собрать `0.4.0` без публикации сейчас нельзя.<br>**Мешает выпуску.** `pages.yml` не передаёт в `ci.yml` секреты `NEXUS_ACCOUNT_URL` и `NEXUS_ACCOUNT_ANON_KEY`: в запуске 46927718195 (0.3.3) они пустые, в запуске CI на PR 51039533060 — заданы. Без них в агенте выключен вход в аккаунт, и Pro на ПК не включится. Исправить до строки 9 | не готово; требует решения владельца |
| 6 | e2e (`.claude/handoff/ENT-ON-PLAN.md`): 1) Free: Pro-команды → `plan.required`, файл >500 MiB → `plan.limit`, Free работает; 2) Pro проходит (токен боевого Edge принят Release-агентом); 3) refund → Free: с открытым приложением — после обновления экрана «Аккаунт», без телефона — не позже 14 часов; правила не удалены; 4) офлайн 24 ч + 7 дней → Free, сеть → Pro; 5) ПК без аккаунта: Free работает, Pro → `plan.required`; 6) автоматизации после Pro→Free не удалены и не выполняются до возврата Pro; 7) токен с `ent-2026-11` отвергается; 8) покупка Pro на привязанном ПК включает Pro без нового входа; 9) ПК работает больше суток без приложения → в Диагностике «Pro», а не «Pro, работа без связи с сервером» | не готово |
| 7 | SECURITY.md, «Аккаунты и права»: отзыв kid только после обновления агента | требует действия главной сессии |
| 8 | iOS с ENT-ON-5 («обновите агент» при `agentVersion` < `0.4.0`) готова к выходу | не готово |
| 9 | Публикация: `pages.yml`, `version=0.4.0` — **только одновременно с выходом iOS в App Store** | решение владельца принято; ждёт iOS |
