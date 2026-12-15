# Сводка для новой сессии

## Старт новой сессии (точка остановки 2026-12-14, ночь 2)
main = PR #28 (реклама ADS-1/2/3 + FIX/FIX2), #29 (ENT-ON: проверка Pro в агенте, ключи ent-2026-12/ent-spare-a/ent-spare-b, iss nexus-pc-entitlements; CHANGELOG 0.4.0, SECURITY.md, iOS-подсказка «обновите агент»), #30 (iOS «Настройки → О приложении → Диагностика рекламы»). План/аудит/решения ENT-ON — .claude/handoff/ENT-ON-PLAN.md.
Сделано владельцем: AdMob (App ID ca-app-pub-6167246263410094~4667390660, баннер …/4890897730; секреты NEXUS_ADMOB_* в окружении testflight; платёжный профиль; GDPR-сообщение опубликовано, 198 партнёров; iPhone добавлен как тестовое устройство по IDFA); секреты Edge ENT_ISS/ENT_KID/ENT_SIGNING_KEY_PKCS8_B64 + Backend deploy; e2e проверки Pro с тестовым агентом из PR #29 — работает. Ключи — офлайн у владельца. TestFlight с ADS-DIAG загружен (run 49380502225).
ОТКРЫТО: баннер не появляется (ATT-запрос есть, Free, отслеживание разрешено, тестовое устройство добавлено). Ждём отчёт владельца из «Ad diagnostics» (Copy report; lastBanner, mobileAdsReady) и скриншот Ad Inspector → разбор причины.
DSA: справка о регистрации + паспорт Lusine Vardanyan, перевод справки в PDF сделан в чате; владелец подаёт «I'm a trader» в ASC → Business → Compliance → Digital Services Act; страны ЕС сняты до подтверждения. Уточнить: аккаунт Apple Developer оформлен на это имя?
Дальше: агент 0.4.0 публикуется (pages.yml version=0.4.0) только вместе с выходом iOS в App Store; App Privacy (Device ID, Advertising Data, Product Interaction, Coarse Location — tracking); после выхода — «Добавить магазин» в AdMob + app-ads.txt (google.com, pub-6167246263410094, DIRECT, f08c47fec0942fa0) в репо narek814.github.io; карточка App Store; сценарии подписок E7-APPSTORE.md р.2; обновить actions/checkout (Node 20). macOS-раннеры GitHub часто не находятся — rerun-failed-jobs (CI) или новый Run workflow (TestFlight).

## Старт новой сессии (точка остановки 2026-12-14, день)
Рабочая ветка claude/wonderful-hawking-irkyaw = claude/cool-feynman-s8rvmb (черновой PR #28, CI зелёный на 1bcbc51; iOS-раннер macOS один раз не нашёлся — помог rerun-failed-jobs). Приняты QA: ADS-1, ADS-2 (раздел «Реклама» в политике EN/RU, PRIVACY_REVISION 2026-12-14), ADS-3 (testflight.yml: секреты NEXUS_ADMOB_APP_ID/BANNER_ID, проверка формата, пусто → сборка без рекламы), ADS-1-FIX/FIX2. Решения владельца 2026-12-14: UMP/ATT только после закрытия окна Pro при запуске; Pro ТОЛЬКО по аккаунту (локальный StoreKit рекламу не отключает); без входа при локальной подписке — подсказка pro.existingSubscription.signIn над кнопкой входа; покупка только после входа (так и было). DSA: «not a trader», страны ЕС снять с продажи до документа с адресом (прописка/коммунальный счёт + нотариальный перевод или банковская справка EN), затем trader и вернуть ЕС.
Дальше: владелец — AdMob (App ID, баннер, GDPR-сообщение, секреты testflight, строка app-ads.txt → репо narek814.github.io), App Privacy в ASC; слить PR #28 после «готово»; TestFlight и проверка на iPhone (окно Pro → UMP → ATT; подсказка после выхода; Pro без рекламы; Release без ID не падает). Хвост: localPro-подсказка обновляется в loadProducts/покупке/восстановлении.

## Старт новой сессии (точка остановки 2026-12-14, ночь)
Ветка claude/cool-feynman-s8rvmb; влиты PR #23 (E7-6: testflight.yml, entitlement SIWA, ITSAppUsesNonExemptEncryption=NO; CI зелёный), #24 (backend-deploy: + appstore-notify, appstore-verify), #25 (diag-строка перед каждым 503 в appstore-verify), #26 (Sandbox после 401 от Production при APPSTORE_ALLOW_SANDBOX=true; Production отвечает 401, пока приложение не выпущено). Тесты backend 160/160, QA принял. Backend deploy run 2026-12-13 20:21Z — success.
App Store Connect (владелец, 2026-12-13): Paid/Free Apps Agreement — Active (W-8BEN ×2, банк). DSA — «not a trader» (в ЕС не продаём; нужна справка из банка на английском с адресом, тогда сменить на trader). Team ID B58RX3322F. App IDs: io.github.narek814.nexuspc (SIWA primary, IAP), .widgets. Устройство iPhone зарегистрировано (нужно для облачной подписи). Запись приложения «Nexus PC», Apple ID 6846792326, SKU nexuspc-ios. Ключи: ASC API «GitHub TestFlight» (Admin) → окружение GitHub testflight (ASC_API_KEY_ID, ASC_API_ISSUER_ID, ASC_API_PRIVATE_KEY_P8, APPLE_TEAM_ID; Required reviewers, ветка main); In-App Purchase «Nexus Server IAP» (Key ID 4FJ53SXPZM) и «Nexus SIWA» → секреты Supabase Edge (ASC_*, APPLE_SIWA_*, APPLE_TEAM_ID, APPLE_BUNDLE_ID, APPLE_APP_APPLE_ID, APPSTORE_ALLOW_SANDBOX=true). Supabase Apple provider включён (Client ID = Bundle ID). Уведомления v2 Production/Sandbox → appstore-notify. Подписки: группа Nexus Pro; pro.monthly $3.99, pro.yearly $29.99; без Family Sharing, без multiseat, только App Store, Китай исключён; EN/RU, скриншот ревью загружен.
Проверено на iPhone (TestFlight, сборка через testflight.yml без Mac): установка, вход через Apple, загрузка подписок, sandbox-покупка monthly → SUBSCRIBED (appstore-notify 200, subscriptions active), Restore → appstore-verify 200.
Дальше: сценарии из docs/releases/E7-APPSTORE.md раздел 2 (восстановление, monthly→yearly, отмена, refund, удаление Apple-аккаунта); новая иконка (владелец прислал, 1024 RGB сделана в чате — ждёт «да» на замену AppIcon); карточка App Store (скриншоты, описание EN/RU, App Privacy, исключить Китай в Pricing and Availability); жёлтое «App Store is not available» на экране Pro после успешного verify — проверить, что исчезает. Решение владельца 2026-12-13: сайт пока на GitHub Pages; переезд — перед публичным релизом вместе со своим доменом (Vercel Hobby запрещает коммерцию; Pro $20/мес или Cloudflare Pages), установщик — через GitHub Releases/CDN, подпись установщика. Деплой: запускать НОВЫЙ run «Run workflow» с main, не Re-run старого.

Реклама (2026-12-14, ночь). Решения владельца: AdMob (GMA 13.13.0 + UMP 3.1.0, exact), режим С ATT и персонализацией; баннер только на «Главной» (не в LaunchPaywallView); app-ads.txt — репо narek814/narek814.github.io; Pro — без баннера, UMP и ATT (рекомендация security-auditor, принята). security-auditor: можно с условиями (PrivacyInfo наш не трогать — трекинг объявляет манифест SDK; App Privacy: Device ID, Advertising Data, Product Interaction, Coarse Location — Used to Track; проверить codesign/Privacy Report). ADS-1 сделан ios-developer, черновой PR #28 — НЕ собирался локально, ждёт CI ios.yml и QA. Дальше: починить CI при ошибках; QA; ADS-2 web-developer (раздел «Реклама» в политике EN/RU, с отслеживанием); release-manager — секреты NEXUS_ADMOB_APP_ID / NEXUS_ADMOB_BANNER_ID в testflight.yml; владелец — аккаунт AdMob, App ID, баннерный unit, GDPR-сообщение, app-ads.txt, App Privacy в ASC. Открытые вопросы: UMP/ATT поверх окна Pro при запуске; Pro без аккаунта видит рекламу (общая логика isPro). Иконка: PR #27 влит, TestFlight #2 (0.1.0 (2)) загружен, ждал обработки Apple. Предупреждения у сборки (1) («Complete» с жёлтым значком) — посмотреть.

## Старт новой сессии (точка остановки 2026-12-05, день)
PR #21 влит в main (Privacy Manifest, Google G-1…G-4, кнопка Google, тексты сайта). G-0 выполнен владельцем: Google Cloud (External, testing; scopes openid+email; test users; Web client с redirect https://uiaqkoqpubbudjnuhkvk.supabase.co/auth/v1/callback), Supabase (Google provider, nexuspc://auth-callback, Confirm email). Backend deploy run #3 — success (Edge Functions, в т.ч. delete-account); секрет SUPABASE_ACCESS_TOKEN в окружении production; лишнее окружение SUPABASE_ACCESS_TOKEN в GitHub удалить. Миграции 000016–000018 применены владельцем-согласованно через Supabase MCP 2026-12-05 (в schema_migrations под датой применения). Вход через Google на iPhone (Sideloadly, бесплатная подпись) работает. PR #22: свежесть Google в delete-account по max(last_sign_in_at, updated_at) — после слияния нужен Backend deploy, затем повторить удаление через Google (G-5 п.4–6).
Дальше: G-5 (вход/удаление через Google на iPhone) — после Apple Developer Program или установки из Xcode; проверить identity_data на имя/фото и при необходимости поправить privacy; индикатор загрузки на кнопке Google (флаг в AccountModel); перед публикацией — Publish app и верификация брендинга Google.

## Старт новой сессии (точка остановки 2026-12-05)
Ветка claude/cool-feynman-s8rvmb, черновой PR #21 (CI зелёный на G-2). Google: G-1 backend, G-2 iOS, G-3 сайт — приняты; G-4 аудит: critical/high нет, medium — scopes (profile убран из G-0) и автосвязывание (настройки Confirm email; ручной QA-сценарий: неподтверждённый парольный аккаунт + вход Google → пароль не работает). Спецификация кнопки docs/design/GOOGLE_SIGN_IN.md — ждёт официальный знак «G» (developers.google.com закрыт в среде; владелец решает: разрешить хост или загрузить signin-assets.zip), затем задание ios-developer из раздела 6.
Ждёт владельца: G-0 (шаги в NP-G-PLAN.md, обновлены после G-4); затем G-5 на устройстве.

## Старт новой сессии (точка остановки 2026-12-03)
Рабочая ветка claude/cool-feynman-s8rvmb (от admiring-gates). Сделано и принято QA: ios/NexusPC/PrivacyInfo.xcprivacy (без трекинга; UserDefaults CA92.1, FileTimestamp 3B52.1; собираемые: EmailAddress, UserID, PurchaseHistory, OtherUserContent — Linked, AppFunctionality) и InfoPlist.xcstrings (EN/RU тексты камеры и локальной сети), в project.yml тексты английские.
Решено: DeviceID не указывать (на сервер уходят только pc_id/ключ ПК, ID iPhone не уходит); IP не указывать (rate_limits хранит только HMAC IP с секретом, удаляется через сутки, ratelimit.ts:1-3).
Проверить: сборка в CI ios.yml; русские тексты разрешений на iPhone владельца.

## Старт новой сессии (точка остановки 2026-12-02, утро)
Рабочая ветка claude/admiring-gates-0tyfvv = main (PR #19 пауза скачивания, PR #20 0.3.3).
PawnIO: автор (namazso/PawnIO.Modules#165) — официальные сборки PawnIO проприетарные, с OpenRGB (GPLv2+) вместе распространять нельзя. Сделано и ПРИНЯТО (QA + security NP-4): 0.3.3 без PawnIO_setup.exe (NP-1…NP-3, NP-4-FIX), мастер проверяет HKLM Uninstall\PawnIO и копирует ссылку https://pawnio.eu; исходники third-party-sources-v3 (PawnIOLib aef64eb, PawnIO.Modules 0.2.11, LGPL-2.1-or-later); сайт 0.3.3 опубликован, пауза снята (run 46881879670). Планы — .claude/handoff/NP-G-PLAN.md.
Ждёт владельца: ручная проверка 0.3.3 на ПК — обновление поверх 0.3.2 с PawnIO (драйвер остаётся, температура CPU работает), «Драйвер PawnIO найден» в мастере; ответить в issue #165 (поблагодарить, сообщить об удалении PawnIO из установщика); Apple Developer Program (блокер E7-6/TestFlight).
Хвосты: docs/SETUP.md (строки 5, 468, 476) и docs/TESTING.md:108 — тексты про PawnIO (предложены в отчёте NP-2); пробелы QA: CI-тест обновления/удаления с фиктивным ключом PawnIO, тест мастера с PawnIoInstalled=true; тексты сайта pawnioNote/faqInstallsA — на вычитку ui-ux-designer.
Дальше: вход через Google (G-0 шаги владельца → G-1 backend → G-2 iOS → G-3 сайт → G-4 аудит → G-5 QA; блоки в NP-G-PLAN.md); E7-6 после Developer Program; деплой миграций 000016–000018 и Edge — только с «да».
Владелец просил: остановить работу, когда недельный лимит дойдёт до 96% (сам сообщит «стоп»; у сессии нет доступа к счётчику).

Следующий шаг (предложен, ждёт «да» владельца): PrivacyInfo.xcprivacy и EN/RU локализация NSCameraUsageDescription / NSLocalNetworkUsageDescription (InfoPlist.xcstrings) — ios-developer → QA; не зависит от Developer Program. Готовность к App Store (2026-12-02): 4/15 требований готовы, 3 — код готов без проверки с Apple, 8 — нет (5 ждут Developer Program).
Владелец 2026-12-02: ответил в issue #165; ручную проверку 0.3.3 поверх 0.3.2 выполнил (результаты пп. 5–7 уточнить, если не записаны ниже). Выдана инструкция: оформление Apple Developer Program (Individual, $99, приложение Apple Developer).
## Старт новой сессии (точка остановки 2026-12-02)
Рабочая ветка: claude/admiring-gates-0tyfvv → слита в main через PR #17 (окно подписки, Pro без рекламы, Terms/Support/Security, сайт 0.3.2 опубликован) и PR #18 (E7). PR #10 закрыт.
Сделано и ПРИНЯТО (QA + security): окно подписки при запуске (лист, крестик сразу, раз в 24 ч, не при онбординге/pair/auth, не для Pro; слот рекламы 50 pt, скрыт для Pro); E7-1 (миграция 000016 App Store), E7-2 (+FIX: Edge appstore-notify/appstore-verify, миграция 000017, verify не понижает статус), E7-3 (+FIX: delete-account для Apple: свежий вход через Apple ≤300 с, код Apple привязан к sub, отзыв токена, миграция 000018), E7-4 (StoreKit 2: покупка/восстановление/управление, Terms/Privacy URL), E7-5 (+FIX, +SEC: удаление Apple-аккаунта в iOS, TOTP→aal2 до кода Apple, только тот же Apple ID). План и блоки — .claude/handoff/E7-PLAN.md. Аудит готовности 2026-12-01 — в истории чата (P0: Developer Program, IAP, Apple-удаление, юр.страницы).
НЕ ЗАДЕПЛОЕНО: миграции 000016–000018 и Edge appstore-notify, appstore-verify, delete-account (v4) — только с «да» владельца; до этого E7-6.
Ждёт владельца: Apple Developer Program (БЛОКЕР TestFlight/E7-6); сверка SHA-256 AppleRootCA-G3.cer; включить Private vulnerability reporting; лицензия dxil.dll, ответ PawnIO.Modules; домен — отложен.
Дальше: E7-6 (release-manager, чек-лист ASC/ключей/секретов/URL уведомлений; включить 4 переменные SIWA + 6 App Store в чек-лист деплоя); план входа через Google (code-architect); реклама — позже отдельно (SDK, ATT, privacy).
Решения владельца 2026-12-01/02: пустой аккаунт при удалении другим Apple ID — принят; вход через Google — после E7 (план у code-architect); .env.example дополнен (7ba8c60); Bundle ID io.github.narek814.nexuspc; продукты .pro.monthly/.pro.yearly; без семейного доступа и пробного периода; sandbox разрешён до релиза; Pro остаётся у первого покупателя; refresh token Apple не хранится; адрес связи nhakobyan989@gmail.com (vars.CONTACT_EMAIL); юр. тексты без юриста (Draft).
Правила: коммит — после QA (push до QA ради CI разрешён); деплой/облако/публикация — только с «да»; слияние в main — разрешено после зелёного CI; агенты с правом записи — по одному.

## Старт новой сессии (точка остановки 2026-12-01, вечер)
Рабочая ветка: claude/zen-cannon-99wpp1 (вся работа слита в main через PR #13–#16; PR #11/#12 закрыты). Сайт опубликован: https://narek814.github.io/nexus-pc/ (Pages, запуск вручную, version 0.3.0; перезапуск 0.3.1 с тарифами — run 46702999626, проверить итог).
Сделано и ПРИНЯТО (QA): REL-PAGES-1/2 (pages.yml, third-party-sources.yml, sources.lock → Release third-party-sources-v2, PawnIO.Modules 0.2.11 по коммиту OpenRGB e2d0bee), W-NOTICES (THIRD-PARTY-NOTICES.txt в установщике), SITE-LIC (лицензии), SITE-UX-2 + SITE-2 (тарифы: Pro $3.99/мес или $29.99/год, обе кнопки — скачивание), W-FILE-LIMIT (Free: 500 МиБ/сутки UTC на ПК, оба направления; действует только при закреплённых ключах прав).
Ждёт QA: IOS-PRO-NAMES (c3d8f37, только в ветке): pro.feature.rgb/automations.title как на сайте, limit.files.* «в день», ByteCountFormatter .binary. iOS CI на push не запустился — запустить ios.yml вручную (workflow_dispatch) на ветке, потом qa-engineer, потом PR в main.
Ждёт владельца: ручная проверка мастера по списку (скачать с сайта 0.3.1); ответ автора PawnIO (issue в namazso/PawnIO.Modules) — модули внутри PawnIO_setup 2.2.0; решение: добавить профили и видео экрана на экран Pro в iOS (ui-ux-designer → ios), рек. да.
Хвосты: лицензия Microsoft для dxil.dll (сейчас DXIL-LICENSE-PENDING.txt); CI-проверка, что THIRD-PARTY-NOTICES.txt ставится; тесты W-FILE-LIMIT от QA (grace, сквозной plan.limit, Enforced=false в EntitlementIntegrationTests); site: подпись dxil «Лицензия» вместо «Исходный код», висящая точка на мобильном, privPermP без фото (сверить с NS…UsageDescription), тест дословности pr*; OpenRGB-служба в предупреждении установщика; SEC-CODES-REVOKE (b) — решено «нет». Apple-reauth — после Apple Developer Program (БЛОКЕР РЕЛИЗА).
Правила: коммит — после QA (push до QA ради CI разрешён); деплой/облако/публикация — только с «да»; слияние рабочей ветки в main — разрешено владельцем (после зелёного CI); агенты с правом записи — по одному.

## Старт новой сессии (точка остановки 2026-12-01, день)
Рабочая ветка: claude/youthful-hamilton-ac78vb (продолжение claude/sweet-bardeen-169fay). PR Narek814/nexus-pc#12 — черновой, только для CI, НЕ сливать; PR #11 — не сливать.
Сделано и ПРИНЯТО: BE-AAL2/2b (delete-account aal2, задеплоено, проверено владельцем с TOTP и без), логотип iOS+Windows, RGB по устройствам (RGB-IOS-1), мастер установки SETUP-W1/W2/SEC1/SEC2 (QA + security, аудит без замечаний), сайт SITE-1 (QA). Подробно — E6-PLAN.md, разделы с «BE-AAL2 + BE-AAL2b» и ниже.
Ждёт владельца: ручная проверка мастера (артефакт CI run 46524952922); «да» на публикацию сайта (GitHub Pages) → release-manager: workflow сборки site/ + NexusPC-Setup.exe + SHA-256; подтвердить код 1602 и 5 решений по сайту (site.md §7); подпись кода — позже.
Дальше (без владельца): SEC-CODES-REVOKE (backend), хвосты backend/release-manager/windows (OpenRGB-служба в предупреждении), ios — 2 неиспользуемые строки rgb.applied*. Apple-reauth — после Apple Developer Program (БЛОКЕР РЕЛИЗА).
Правила: коммит — после QA (push до QA ради CI разрешён); деплой/облако/публикация — только с «да»; агенты с правом записи — по одному.

## Старт новой сессии (точка остановки 2026-11-30, вечер)
Рабочая ветка: claude/sweet-bardeen-169fay (продолжение claude/ecstatic-galileo-ocu7yc; PR Narek814/nexus-pc#11 — только CI, не сливать). iOS CI на этой ветке — ручной запуск ios.yml (workflow_dispatch).
Сделано и ПРИНЯТО в этой сессии (QA; security где нужно): E6-ACC-2b + 2c (Мои устройства, PCL-1/2, дефис XXXX-XXXX), E6-ACC-EVENTS + EVENTS-2 (уведомления pc.rebound, SHA-256(sub)), E6-ACC-3 + 3b (удаление аккаунта A9, каркас Pro A10). Последний CI: 260 тестов, Debug/Release. Подробно — E6-PLAN.md (разделы с «E6-ACC-2b — ПРИНЯТО»), планы — E6-ACC-2-PLAN.md, E6-ACC-3-PLAN.md.
Дальше:
1. BE-AAL2 (backend-developer): delete-account требует aal2, если у пользователя есть проверенный TOTP-фактор (сейчас не проверяет; клиент уже проходит TOTP). Блок задания — у code-architect (кратко: backend/supabase/functions/delete-account/index.ts, проверка aal в JWT + факторы из GoTrue /user, код reauth.required или новый, тесты TS). → QA → security-auditor → деплой только с «да» владельца.
2. Apple-reauth для удаления (BE+iOS) — БЛОКЕР РЕЛИЗА (App Review 5.1.1(v)); решение владельца: принимать свежий вход Apple ≤300 с; после Apple Developer Program. Сейчас временный текст account.delete.apple.unavailable.
3. Хвосты release-manager/backend-developer — E6-PLAN.md; pc-login-reject — позже.
Ручная проверка на iPhone — списки сценариев в E6-PLAN.md (2b, EVENTS, 3/3b, L2).
Правила: коммит — после QA (push до QA ради CI разрешён); деплой/облако — только с «да».

## Старт новой сессии (точка остановки 2026-11-30, день)
Рабочая ветка: claude/ecstatic-galileo-ocu7yc. PR Narek814/nexus-pc#11 — черновой, только для CI, НЕ сливать.
Сделано и ПРИНЯТО: REL-BE-CI (PG17, секреты аккаунта в CI, backend-deploy.yml), W-ENT-KEY (ключ ent-2026-11 только в Debug-агенте), пробный вход ПК в облако (успешно), UX-REBIND, E6-ACC-2a (iOS «Войти на ПК»; QA + security). Подробно — E6-PLAN.md, разделы с 575 строки; план E6-ACC-2 — E6-ACC-2-PLAN.md.
Облако: Supabase «Nexus PC» (uiaqkoqpubbudjnuhkvk) развёрнут, 7 функций, секреты; секреты GitHub NEXUS_ACCOUNT_URL/ANON_KEY + environment production (SUPABASE_ACCESS_TOKEN).
На ПК владельца стоят Debug-агент и Debug-трей (Program Files; копии релиза — Agent.release/Tray.release). Ключи брать только через Get-Clipboard (чат маскирует).
Дальше: E6-ACC-2b/2c ПРИНЯТЫ (QA + security), ветка claude/sweet-bardeen-169fay; следующее — экран account_events (ui-ux-designer → ios), хвосты release-manager/backend-developer — E6-PLAN.md.
Правила: коммит — после QA (push до QA ради CI разрешён); деплой/облако — только с «да»; ios.yml идёт и на PR #11.


Рабочая ветка `claude/vigilant-gauss-za72xl` (утверждена владельцем). PR Narek814/nexus-pc#9 — черновик, НЕ сливать и не закрывать. PR Narek814/nexus-pc#10 — только для Windows CI, не сливать. Правила — `CLAUDE.md`, `.claude/AGENT_RULES.md`. К каждому вопросу давать рекомендацию.

## E5 завершён
- E5-0 (21dfec8): account.dat > 8 КБ удаляется без чтения + audit; отказ доступа — audit account.accessDenied без удаления; «Отменено» только при UAC 1223. QA ПРИНЯТО (1270/1270 Linux), security-auditor без замечаний (2 низкие → W-ACC). Windows CI на PR #10 — проверить.
- E5-1…E5-4 + E5-3a: спецификации в docs/design/** (README, navigation, foundations, ios-screens, error-texts, ios-account, windows). QA ПРИНЯТО.
- E5-5: сверка с протоколом и план дальше — `.claude/handoff/E6-PLAN.md`.

## Решения владельца (действуют)
Отвязка локальная; почту аккаунта на ПК не показывать; без постоянной фоновой задачи входа; userCode — обычное окно «Аккаунт», повышенный процесс без UI, отказ UAC = «Отменено»; план E5 утверждён.

## Дальше
Владелец утверждает E6-PLAN.md и решения из его раздела «НУЖНО РЕШЕНИЕ» → W-ACC (windows-developer).

## Ручная проверка владельцем на Windows
«Войти» → UAC «Да» показывает код; UAC «Нет» → «Отменено»; login.start из неповышенной консоли → admin.required; окно «Аккаунт» EN/RU, отвязка, перезапуск трея.

## Ждёт владельца
Домен и `iss`, проект Supabase, anon-ключ, TLS pinning; функции Free/Pro, LICENSE, юрлицо, оплата, цены; повторный вход Apple для удаления аккаунта; слияние PR #9.

## 2026-11-25 (вечер)
- W-ACC готово (967f23a + 66bd3fd): QA ПРИНЯТО 1276/1276 Linux; security-auditor без замечаний (WACC-1 Low: нет сводки повторных отказов accessDenied; WACC-2/3 Info). Windows CI на PR #10 — проверить.
- П.5 W-ACC (docs/API.md: раздел «Коды канала администратора и трея» + опечатка confirm.required) НЕ внесён: охранник запретил windows-developer. Текст — в отчёте исполнителя; ждёт решения владельца, кто вносит.
- Для W-TRAY добавить: тест аудита после FileNotFound, вынос проверки пути повышенного процесса в Core (QA), WACC-3 (в tray.log не писать ex.Message). Пункт «Проверить обновления» теперь решён: открывать {DOWNLOAD_URL}.
- W-TRAY принято QA (1299/1299 Linux). Хвосты → W-TRAY-2 после ручной проверки владельца: AppsForm ex.Message; фикс. размеры Label (DPI 200%); «Повторить» в Устройствах; лог при !owned && restarting (Program.cs:24-36); WindowsDesktop.cs:38 шлёт ex.Message на телефон (передать security-auditor); хрупкая проверка message.contains("разрешения:") в ios AutomationsView.swift:668. Дальше: W-PROTO.
- Владелец 2026-11-28: {DOWNLOAD_URL} = страница релизов GitHub до домена; W-TRAY-2 — после ручной проверки владельца на Windows.
- W-PROTO принято QA (1327/1327, фикстуры 29/29); docs/API.md внесла главная сессия. Дальше BE-1.
- BE-1 принято QA (SQL 290, TS 83/83); миграция 20261128000011 не применена на стенде. Вне списка файлов: _shared/db.ts:159 (PRO_FEATURES) — QA: нужна; ждёт подтверждения владельца. Пробелы: параллельный тест approve‖insert; approve чужого ПК при 20. Дальше E6-DS.

## Старт новой сессии (точка остановки 2026-11-29, ночь-2)
Рабочая ветка: claude/trusting-cerf-6ilw2d (продолжение claude/stoic-babbage-rvubpd).
Сделано и ПРИНЯТО: E5-3 + FIX (74e8f42, a10f3e8; QA + security), E6-NAV-2 (af26e7f; QA), BE-DEPLOY-PREP (fc45b87; QA). Подробно — E6-PLAN.md, разделы «E5-3 — ПРИНЯТО», «E6-NAV-2 — ПРИНЯТО», «BE-DEPLOY-PREP — ПРИНЯТО».
Облако: Supabase «Nexus PC», ref uiaqkoqpubbudjnuhkvk, eu-west-1, пусто. Redirect URL nexuspc://auth/* добавлен; Confirm email / TOTP / пароль ≥8 — уточнить у владельца.
Дальше: E5-3-SEC (M1, M2 через TOTP-код, L1, L2, I3 + RootTabView.swift:55 + возврат онбординга после выхода без ПК) → QA → деплой backend по шагам (каждый с «да» владельца) → E6-ACC-2 (describe.rebind) → QA. Позже: release-manager — ci.yml backend-sql на PG17; strings Release без FakeAccountService в ios.yml; секреты CI NEXUS_ACCOUNT_URL/ANON_KEY.
Правила владельца: коммит — после приёмки QA; деплой/изменения облака — только с отдельного «да».

## Старт новой сессии (точка остановки 2026-11-29, вечер-2)
Рабочая ветка: claude/stoic-babbage-rvubpd (продолжение claude/great-hopper-dlax3b). Агенты backend-developer и web-developer теперь в main (78b63eb).
Сделано и ПРИНЯТО: BE-4 (cf53966; QA + security, замечаний нет), W-REBIND-WARN (9043fdf; QA), docs/API.md (rebind в start, account_events).
Дальше: E5-3 (iOS-аккаунт) → E6-NAV-2 (полный блок у code-architect, учесть барьер аккаунта) → E6-ACC-2 (describe.rebind на телефоне); показ account_events в iOS — после экрана ui-ux-designer.
Ручная проверка на Windows: окно «Аккаунт» → «Войти» на уже привязанном ПК, EN/RU — помещается ли предупреждение в метку 440x44 (иначе высота 48).
Ограничения релиза: ENT-2 не включать до релиза iOS с E6-SCREENS-2 п.10; миграции 000012–000014 деплоить вместе с Edge describe и pc-login-start.

## Старт новой сессии (точка остановки 2026-11-28)
1. Проверить Windows CI на PR #10 для b978900 (W-TRAY), 7b3539d (W-PROTO), af7257a (BE-1); падения — через qa-engineer.
2. Ждут решения владельца (рекомендации: да/да/да): принять _shared/db.ts вне списка BE-1; два теста-пробела QA добавить в BE-2; запуск E6-DS (ios-developer, сборка только в ios.yml).
3. Порядок дальше: E6-DS → QA → E6-NAV → QA → E6-SCREENS → QA → E6-ACC-1 → QA → SEC-REBIND → BE-2 → QA → E6-ACC-2 → … Блоки — .claude/handoff/E6-PLAN.md (SEC-REBIND/BE-2 — в кратком виде; полный текст при необходимости запросить у code-architect заново).
4. docs/API.md правит главная сессия по готовому тексту исполнителя (охранник не пускает windows-/backend-developer).

## 2026-11-28 (новая сессия)
- Windows CI на PR #10 (69a9767, включает W-TRAY/W-PROTO/BE-1) — всё зелёное.
- Владелец: _shared/db.ts вне списка BE-1 ПРИНЯТ; два теста-пробела (approve‖insert, approve чужого ПК при 20) — в BE-2; E6-DS запущен.
- E6-DS выполнен ios-developer; отклонения: Theme.Palette вместо Theme.Color, DS.StatusPill/DS.PowerTile (конфликт имён со старыми в экранах), ключи в ios/NexusPC/Siri/Localizable.xcstrings (Resources/ не существует), 4 доп. ключа (common.inProgress/unavailable/seeAll, status.a11y %@). Ждёт QA + CI ios.yml.
- E6-DS ПРИНЯТО QA (96dd6c1; ios.yml и ci.yml зелёные; Release). Открыто для владельца: шаг Debug в ios.yml (рек.: release-manager отдельно); принять отклонения E6-DS (рек.: да). Дальше E6-NAV.
- Владелец 2026-11-28: E6-NAV разбит (вариант A). E6-NAV-1 сделан (3c771b3), ждёт QA. Решения: History гейтится по .monitoring (как агент); подтверждение «Забыть этот ПК» — добавить в E6-SCREENS; шаг Debug в ios.yml — release-manager отдельной задачей; отклонения E6-DS приняты.
- CI-IOS-DEBUG: шаг Debug в ios.yml внесён главной сессией по разрешению владельца.
- Владелец: офлайн-карточка при любой потере связи — в E6-SCREENS; нестабильный DataDirectoryHardeningTests — windows-developer (W-FLAKY); подпись tab.automations — по проверке на iPhone.
- CI-IOS-DEBUG ПРИНЯТО (Debug 109 с, прогон 5:22). W-FLAKY ПРИНЯТО (adfcf01, windows-latest зелёный). Дальше E6-SCREENS (блок обновить у code-architect: подтверждение «Забыть ПК», OfflineCard при любой потере связи, can() внутри RgbView/FilesView).
- E6-SCREENS-1 сделан (be65338), ждёт CI/QA. Владелец 2026-11-28: тексты pc.forget.confirm.* и monitor.reason.* (11 кодов) — ui-ux-designer одним заданием; «Подробнее» на ProCard скрыть до экрана Pro; язык — системная настройка приложения (без своего переключателя); строка «Файлы» — раздельные PermissionCard для files и clipboard (E6-SCREENS-2). В E6-SCREENS-2 также: ключи pro.feature.*, rgb conflict → rgb.busy.
- E6-SCREENS-1 ПРИНЯТО QA (be65338, CI зелёный). Дальше: UX-TEXTS (ui-ux-designer) → E6-SCREENS-2.

## Старт новой сессии (точка остановки 2026-11-28, вечер)
Сделано и ПРИНЯТО QA в этой сессии: E6-DS (96dd6c1), E6-NAV-1 (3c771b3), CI-IOS-DEBUG (550ef7f), W-FLAKY (adfcf01), E6-SCREENS-1 (be65338), UX-TEXTS (944be40), E6-SCREENS-2 (7f48365; CI полностью зелёный: Debug, Release, swift test, .NET win/ubuntu, Installer, Backend).
Приняты главной сессией: LimitNotice/ProCard без «Подробнее» (решение владельца «скрыть везде»).

Дальше по порядку:
1. E6-SCREENS-3 — полный блок запросить у code-architect (краткий — E6-PLAN.md, раздел «E6-SCREENS разбит на три»). Учесть: язык = системная настройка приложения (решение владельца); PCController: очистка lastError plan.limit (LimitNotice не должен висеть), bannerText для .pro → pro.feature.<f>.body; ключи вместо литералов в AutomationsView/ScreenView/TouchpadView/KeyboardView/AppsView/ThisPCView/PCController. После — QA, затем security-auditor (экспорт «Диагностики», журнал ошибок).
2. UX-VERIFY (ui-ux-designer): вычитка ~60 EN-ключей от исполнителя E6-SCREENS-2 (список в его отчёте: monitor.*, rgb.*, files.*, clipboard.*, common.save) + ключи E6-SCREENS-3; привести имена pro.feature.* в docs/design/ios-screens.md:262-267 к коду (pro.feature.<featureId>.body). Рек. владельца: после E6-SCREENS-3 одним заданием.
3. E6-ACC-1 → QA → SEC-REBIND (полный блок у code-architect) → BE-2 (полный блок у code-architect; добавить 2 теста: параллельно approve‖insert ПК; approve чужого ПК при 20) → QA → E6-NAV-2 (после E5-3 iOS-аккаунта; полный блок у code-architect) → E6-ACC-2 → …
4. Ограничение релиза: ENT-2 не включать до релиза iOS с E6-SCREENS-2 п.10.

Ручная проверка владельцем на iPhone (накоплено): 5 вкладок, EmptyState/Offline/Permission, deep links и виджет «Выключить» с подтверждением, «Этот ПК» и диалог «Забыть», «Автоматизации» на iPhone SE (иначе «Сценарии»), Free/Pro/expired/без маркера, Files без clipboard, RGB conflict, AX5, исчезновение LimitNotice, мигание offline при коротком обрыве.
Охранник: правки workflow с флагами подписи агентам не разрешает и окна подтверждения не показывает — такие правки по разрешению владельца вносит главная сессия.


## Старт новой сессии (точка остановки 2026-11-29, ночь)
Ветка claude/vigilant-gauss-za72xl, PR Narek814/nexus-pc#10 (не сливать), PR #9 — черновик.
Сделано и ПРИНЯТО (QA + security): E6-SCREENS-3 (fa80d52), UX-VERIFY (a1561a7, docs/design), E6-STRINGS-FIX + FIX-2 (8ce7b53, a8c72c0; S3-1..S3-3 закрыты), E6-ACC-1 (eac5b7f + часть в a82708d). CI зелёный на всех.
Решения владельца 2026-11-29 — E6-PLAN.md «### Решения владельца 2026-11-29» (барьер аккаунта, свой GoTrue-клиент, Apple в конце, files.send.hint).
Хвосты — E6-PLAN.md «### E6-ACC-1 — ПРИНЯТО».

Дальше по порядку:
1. SEC-REBIND — полный блок запросить у code-architect (анализ, security-auditor).
2. BE-2 — полный блок у code-architect; добавить 2 теста: параллельно approve‖insert ПК; approve чужого ПК при 20. → QA.
3. E6-NAV-2 (после E5-3 iOS-аккаунта; полный блок у code-architect; учесть решение о барьере) → E6-ACC-2 → …
4. Ограничение релиза: ENT-2 не включать до релиза iOS с E6-SCREENS-2 п.10.

Ручная проверка владельцем на iPhone (добавлено к прежнему списку): системный язык RU/EN и кнопка в Настройки; экспорт Диагностики в «Файлы»; статьи Help при AX5; rgb.applied при 1/2/5; исчезновение LimitNotice после plan.limit; Account (Debug): сценарии через меню, AX5, VoiceOver A1, лист Apple → account.error.apple.
Главная сессия: коммитить handoff только по имени файла (не -a), пока работает исполнитель.

## Старт новой сессии (точка остановки 2026-11-29, ночь)
Рабочая ветка с последним состоянием: claude/great-hopper-dlax3b (продолжение claude/compassionate-mendel-iqg1id).
W-REBIND-WARN спланирован, решения владельца приняты (вариант A; describe.rebind — в E6-ACC-2) — E6-PLAN.md, раздел «W-REBIND-WARN — план».
Дальше: BE-4 (backend-developer) → QA → security-auditor → W-REBIND-WARN (windows-developer) → QA → docs/API.md; затем E5-3 → E6-NAV-2 → E6-ACC-2.
Причина перезапуска: агент backend-developer не загрузился в прошлой сессии (её ветка без .claude/agents/backend-developer.md).

## Старт новой сессии (точка остановки 2026-11-29, вечер)
Рабочая ветка: claude/compassionate-mendel-iqg1id (продолжение claude/vigilant-gauss-za72xl; PR #10 — не сливать).
Сделано и ПРИНЯТО: SEC-REBIND (вариант A), BE-2 (rebind в describe + тесты лимита ПК), BE-3 + BE-3-FIX (аннулирование прочих кодов при consume), docs/API.md обновлён. Подробно — E6-PLAN.md, разделы от «SEC-REBIND — ВЕРДИКТ» до «BE-3 … ПРИНЯТО».
Дальше по порядку:
1. W-REBIND-WARN — полный блок у code-architect (предупреждение в Tray перед перепривязкой + уведомление прежнего владельца; способ уведомления — НУЖНО РЕШЕНИЕ владельца).
2. E5-3 (iOS-аккаунт) → E6-NAV-2 (полный блок у code-architect, учесть барьер аккаунта) → E6-ACC-2 (учесть поле rebind) → …
3. Ограничение релиза: ENT-2 не включать до релиза iOS с E6-SCREENS-2 п.10. Миграции 000012–000013 деплоить вместе с Edge describe.

## Точка остановки 2026-12-15/16, ночь

Сделано:
- app-ads.txt в публичном репо Narek814.github.io (Pages включён, файл отдаётся).
- PR #32 слит: «Включить ПК» убрано из iOS UI, Siri, сайта, README, USER_GUIDE (WakeService и docs/REMOTE.md оставлены).
- Сервер: ENT_SIGNING_KEY_PKCS8_B64 был в неверном формате (500 у appstore-verify/notify) — владелец заменил; покупка → verify 200 → pc-token работает (ПК перепривязан к аккаунту с подпиской).
- CFG-DIAG: строка {"fn","diag":"config","missing":[...]} перед 500 «not configured» (только имена). Задеплоено из рабочей ветки (run 49624451859). Владелец: оставить насовсем. НЕ в main.
- docs/design/app-store-listing.md — тексты EN/RU + Review Notes (в рабочей ветке).
- AdMob: платёжный профиль + W-8BEN одобрена; ждём проверку аккаунта. «Добавить магазин» — после релиза.
- Скриншоты App Store: 6 загружены (1206×2622, слот 6.1/6.3″); файлы в scratchpad (не в репо).

Осталось / решения владельца:
- PR рабочей ветки → main (CFG-DIAG + app-store-listing) + абзац о диагностике в docs/BACKEND.md.
- Новая сборка TestFlight из main (без «Turn on PC»).
- Карточка ASC: Name (Windows Remote или коротко), видео для ревью, тестовый аккаунт, Terms/Privacy «Draft» → доработать и опубликовать сайт, убрать China mainland, Copyright, Support/Marketing URL = https://narek814.github.io/nexus-pc/, Manual release.
- Ждём: AdMob аккаунт, DSA Apple (потом вернуть ЕС).
- Мелочь UI: в автоматизациях цвет показывается кодом «lighting #FF4245».
