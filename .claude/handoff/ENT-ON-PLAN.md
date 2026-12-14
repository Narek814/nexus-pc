# ENT-ON — включение проверки Pro в агенте (план code-architect, 2026-12-14)

Проблема: в Release-агенте `PinnedEntitlementKeys` (windows/Nexus.Core/Entitlements/EntitlementTrust.cs) — `Keys = []`, `Issuer = UnsetIssuer` → `EntitlementTracker.Enforced = false` → все Pro-функции бесплатны. Debug: kid `ent-2026-11`, iss = URL Supabase.

Рекомендация: один выпуск агента с 3 новыми ключами P-256 (рабочий + 2 запасных) и `iss` = нейтральная строка `nexus-pc-entitlements` (агент сравнивает Ordinal, EntitlementVerifier.cs:105; переживает переезд на домен). Протокол v1 не меняется; iOS уже обрабатывает plan.required / plan.limit.

Ключи (владелец, офлайн, ×3):
```
openssl ecparam -name prime256v1 -genkey -noout -out ent-<kid>.pem
openssl pkcs8 -topk8 -nocrypt -in ent-<kid>.pem -outform DER | base64 -w0   # только рабочий → ENT_SIGNING_KEY_PKCS8_B64
openssl ec -in ent-<kid>.pem -pubout -outform DER | base64 -w0               # SPKI → в агент
```
kid: ent-2026-12, ent-spare-a, ent-spare-b; ent-2026-11 в Release не переносить. Секреты Edge: ENT_ISS, ENT_KID, ENT_SIGNING_KEY_PKCS8_B64. Порядок: сервер → агент.

Задания: ENT-ON-0 security-auditor (аудит) → ENT-ON-1 windows-developer (одна таблица ключей/iss для Debug и Release, тесты IsConfigured=true, refund-тест, кросс-фикстура Deno↔C#) → ENT-ON-2 backend-developer (docs/BACKEND.md, тест signEntitlement с новыми iss/kid, без деплоя) → ENT-ON-3 qa-engineer (CI + ручной e2e-чек-лист) → ENT-ON-4 release-manager (версия агента, примечания, чек-лист). Опц. ENT-ON-5 ios-developer: «обновите агент» при версии ниже минимальной.

НУЖНО РЕШЕНИЕ: (1) iss = `nexus-pc-entitlements` вместо `https://api.<домен>` (меняет COMMERCIAL_PLAN §0); (2) новые kid, без ent-2026-11; (3) агенты 0.3.x без ключей — принять / блокировать в iOS (ENT-ON-5) / требовать обновления; (4) снять ограничение ENT-2 «не включать до релиза iOS с E6-SCREENS-2 п.10» до публикации iOS.

Полный текст заданий — отчёт code-architect в сессии 2026-12-14; блоки «Задание» восстановить по этому файлу при передаче.

## ENT-ON-0 аудит (security-auditor, 2026-12-14): можно, с условиями
1. iss `nexus-pc-entitlements` — принять. Рабочий ключ только в боевом проекте; у dev/staging свои kid и iss (`nexus-pc-entitlements-dev`). Сейчас один проект Supabase → одна таблица ключей для Debug и Release (как в ENT-ON-1), отдельный dev-проект не нужен.
2. Генерация: `openssl genpkey -algorithm EC -pkeyopt ec_paramgen_curve:P-256 -pkeyopt ec_param_enc:named_curve`; приватный `openssl pkcs8 -topk8 -nocrypt -outform DER | base64 -w0`; открытый `openssl pkey -pubout -outform DER | base64 -w0`. Запасные — офлайн, зашифрованы (age/gpg), 2 копии; генерировать без сети. Тест: ent-2026-11 и test-/Debug-kid не в Release. Перед выпуском — e2e: токен боевого Edge принимает Release-агент.
3. RevokedKids работает только после обновления агента → записать в SECURITY.md; нужен канал обновления/уведомления.
4. Агенты 0.3.x: принять риск + мягкое «обновите агент» в iOS по agentVersion из hello (AgentHello.swift:42), без блокировки (ENT-ON-5).
5. Включать вместе с iOS-релизом E6-SCREENS-2 п.10 (EntitlementTrust.cs:66-68).

## Решения владельца 2026-12-14 (по рекомендации)
1. iss = `nexus-pc-entitlements` (меняет COMMERCIAL_PLAN §0). 2. Новые kid ent-2026-12, ent-spare-a, ent-spare-b; ent-2026-11 не в Release. 3. 0.3.x — принять, мягкое «обновите агент» в iOS (ENT-ON-5). 4. Работа сейчас; новый агент публикуется вместе с выходом iOS в App Store. 5. Ограничение отзыва — в SECURITY.md.
Следующий шаг: владелец генерирует ключи, присылает 3 открытых SPKI → ENT-ON-1.

## Статус 2026-12-14
ENT-ON-1 + ENT-ON-2 — коммит f3f4699, QA ПРИНЯТО (Linux: dotnet Debug 1502/1502, Release Entitlement* 154/154, backend 162/162). Не проверено: Windows-тесты (CI windows-latest в PR), e2e владельца.
Секреты Edge (ENT_ISS=nexus-pc-entitlements, ENT_KID=ent-2026-12, ENT_SIGNING_KEY_PKCS8_B64) можно менять в любой момент: Release 0.3.x токены не проверяет; отказ получат только старые Debug-агенты. Redeploy: все 9 функций (обязательно pc-login-poll, pc-token).
Новый агент НЕ публиковать до выхода iOS в App Store (решение 4). Слияние в main может опубликовать установщик через pages.yml — проверить перед слиянием.
e2e-чек-лист владельца: 1) Free: Pro-команды → plan.required, файл >500 MiB → plan.limit, Free-команды работают; 2) Pro: проходят; 3) refund → Free сразу, правила не удалены; 4) офлайн: 24 ч + 7 дней льготы → Free, сеть → Pro; 5) ПК без аккаунта: Free работает, Pro → plan.required; 6) автоматизации после Pro→Free не удалены, но не выполняются до возврата Pro; 7) токен со старым ent-2026-11 отвергается.
Дальше: ENT-ON-4 release-manager (версия, примечания, чек-лист), ENT-ON-5 ios-developer («обновите агент»), SECURITY.md (отзыв kid только после обновления агента).
ENT-ON-4 (CHANGELOG, docs/releases/agent-0.4.0.md, SECURITY.md) и ENT-ON-5 (iOS AgentUpdateGate + карточка на вкладке «ПК») — коммит 4f46c27, CI PR #29 зелёный (iOS 336 тестов), QA ПРИНЯТО. Дальше владелец: секреты Edge + Backend deploy; тестовый установщик ci.yml workflow_dispatch version=0.4.0; e2e по чек-листу; слить PR #29 (сам ничего не публикует). Публикация 0.4.0 (pages.yml version=0.4.0) — вместе с выходом iOS в App Store.
2026-12-14 вечер: владелец задал секреты Edge (ENT_ISS/ENT_KID/ENT_SIGNING_KEY_PKCS8_B64), Backend deploy run 49352809751 — success; e2e на ПК и iPhone с тестовым агентом из PR #29 — «всё работает» (Pro проходит, Free закрыт). Осталось: слить PR #29; публикация 0.4.0 — вместе с выходом iOS в App Store.
