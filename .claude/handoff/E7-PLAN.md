# E7-PLAN (code-architect, 2026-12-01) — ждёт решений владельца

E7-PLAN: продажа Pro через App Store и удаление аккаунта Apple (5.1.1(v))

## 1. Рекомендация
Делать E7 в 4 потока, по одному исполнителю за раз: (A) миграция и Edge Functions App Store, (B) StoreKit 2 в iOS, (C) Sign in with Apple с отзывом токена и повторным входом перед удалением, (D) документы и QA/Security. Протокол v1 и агент **не меняются**: агент уже получает подписанный токен прав `plan:"pro"|"free"` от `pc-token`, а план вычисляется через `entitlement_for_user`. Окно подписки «5 секунд без закрытия» **не делать**. Рекомендация: закрываемый пейвол сразу, показывать не чаще раза в сутки и только пользователю без Pro (подробно в разделе 4).

Что есть в коде (проверено):
- `backend/supabase/migrations/20261123000003_entitlements.sql:3-35`: в `subscriptions` нет `original_transaction_id`, `environment`, `app_account_token`, `auto_renew`, а в `status` нет grace и billing retry. В `payment_events` только `(provider, event_id)`. Нужна новая миграция.
- `20261128000011_approve_limit_video.sql:74-95` (текущая `entitlement_for_user`): Pro дают статусы `active` и `canceled` при `current_period_end > now()`. Grace период Apple в этом случае покрывается, если писать `current_period_end = gracePeriodExpiresDate`. Billing retry без grace означает «нет Pro».
- `backend/supabase/functions/delete-account/index.ts:6,23,134,188`: свежесть входа проверяется только по `amr` password/otp. У входа через Apple по `id_token` метод в `amr` другой, поэтому повторный вход Apple сейчас всегда даст `reauth.required`. Это нужно расширить.
- `ios/NexusKit/Sources/NexusKit/GoTrueAccountService.swift:126`: `signInWithApple(identityToken:nonce:)` уже есть.
- `ios/NexusPC/Views/Account/DeleteAccountView.swift:80-93`: временная заглушка `account.delete.apple.unavailable`.

## 2. Что затрагивается
- backend: новая миграция `backend/supabase/migrations/2026120x000016_appstore.sql`. Новые функции `backend/supabase/functions/appstore-notify/`, `appstore-verify/`, `_shared/appstore.ts` (проверка JWS и x5c, JWT для API), `_shared/apple_auth.ts` (client secret и revoke). Изменения в `delete-account/index.ts` и `docs/BACKEND.md`.
- iOS: `NexusKit` получает `StoreService` (протокол поверх StoreKit 2, тестируемый мок) и `EntitlementClient.verifyTransaction`. В приложении меняются `ProView.swift`, `ProContent`, `LaunchPaywallView`, `AccountModel.swift`, `DeleteAccountView.swift`, `Localizable` EN/RU. Добавляется новый файл `ios/NexusPC/NexusPC.storekit`.
- Протокол и `shared/schemas`: без изменений. Windows: без изменений.

## 3. План (задания, в порядке выполнения)

### Можно делать ДО активации Developer Program
E7-1, E7-2, E7-3, E7-4, E7-5: весь код, StoreKit Configuration file, моки JWS с самоподписанной тестовой цепочкой, юнит-тесты.

### Только ПОСЛЕ активации
- Продукты в App Store Connect, Shared Secret не нужен.
- Ключ API (In-App Purchase key, .p8) и Sign in with Apple key.
- Services ID для Apple-провайдера Supabase.
- URL уведомлений v2 для sandbox и production.
- Sandbox-тестеры, TestFlight. Это E7-6.

```
ЗАДАНИЕ E7-1: Миграция App Store для subscriptions и payment_events
Исполнитель: backend-developer
Файлы: backend/supabase/migrations/<следующий номер>_appstore.sql (новый), backend/supabase/tests/** (pgTAP или существующий формат тестов), docs/BACKEND.md
Сделать:
1. В public.subscriptions добавить столбцы: original_transaction_id text, environment text check in ('Sandbox','Production'), app_account_token uuid, auto_renew boolean, last_transaction_id text, last_event_at timestamptz (время signedDate последнего применённого события). Уникальный индекс (source, original_transaction_id) where original_transaction_id is not null.
2. Расширить check status: добавить 'grace' и 'billing_retry'. Семантика: active = оплачено; canceled = автопродление выключено, период идёт; grace = льготный период, current_period_end = gracePeriodExpiresDate; billing_retry = нет Pro; expired, refunded, revoked без изменений.
3. Пересоздать entitlement_for_user (взять тело из 20261128000011_approve_limit_video.sql), чтобы Pro давали статусы 'active','canceled','grace' при current_period_end > now(). Фичи и сигнатуру не менять. Если есть entitlement_for_pc, сделать то же самое.
4. В payment_events добавить nullable столбцы notification_type text и environment text. Без user_id и email (решение E3-8).
5. Функция public.apply_appstore_event(p_event_id text, p_env text, p_type text, p_user uuid, p_otid text, p_product text, p_status text, p_period_end timestamptz, p_revoked_at timestamptz, p_auto_renew boolean, p_signed_at timestamptz) returns text ('applied'|'duplicate'|'stale'), security definer, set search_path = '', execute только для service_role. В одной транзакции: insert в payment_events (provider='appstore'); при конфликте вернуть 'duplicate'. Затем upsert subscriptions по (source='appstore', original_transaction_id); если p_signed_at < last_event_at, вернуть 'stale' (защита от событий не по порядку). p_user null допускается только для обновления уже существующей строки, новую строку без user не создавать.
6. account_delete не трогать: строки subscriptions удаляются, как и сейчас.
Не трогать: существующие миграции, сигнатуры entitlement_for_user/entitlement_for_pc, RLS-политики (запись только service_role).
Критерии приёмки: миграция применяется на чистую базу поверх 14 существующих; повторный event_id возвращает 'duplicate' без изменений; устаревшее событие возвращает 'stale'; grace с будущим period_end даёт plan pro; billing_retry даёт free; refunded/revoked без активной подписки дают state revoked; у authenticated нет execute на apply_appstore_event.
Тесты: SQL-тесты на все 7 веток выше и на RLS (authenticated не может писать). Запуск локально (supabase db reset + тесты), если есть CLI; иначе указать, что не запускалось.
Зависит от: нет
```

```
ЗАДАНИЕ E7-2: Edge Functions appstore-notify и appstore-verify
Исполнитель: backend-developer
Файлы: backend/supabase/functions/_shared/appstore.ts (новый), backend/supabase/functions/appstore-notify/index.ts (новый), backend/supabase/functions/appstore-verify/index.ts (новый), тесты рядом (*_test.ts, deno test), backend/supabase/config.toml (verify_jwt для функций), docs/BACKEND.md
Сделать:
1. _shared/appstore.ts: проверка JWS (ES256) по цепочке x5c из заголовка. Лист → промежуточный (OID 1.2.840.113635.100.6.2.1) → корень Apple Root CA G3. Отпечаток SHA-256 корня закреплён в коде константой, проверяются сроки сертификатов. Только WebCrypto и встроенный разбор X.509; новую зависимость не добавлять без согласования (если без библиотеки X.509 не обойтись, остановиться и описать варианты). Проверить bundleId == APPLE_BUNDLE_ID и environment в списке разрешённых.
2. Генерация JWT для App Store Server API: ES256, kid = ASC_KEY_ID, iss = ASC_ISSUER_ID, aud "appstoreconnect-v1", bid, срок жизни ≤ 5 минут. Секреты читать только из env: ASC_ISSUER_ID, ASC_KEY_ID, ASC_PRIVATE_KEY_P8, APPLE_BUNDLE_ID, APPLE_APP_APPLE_ID (нужен для production). Значения не логировать.
3. appstore-notify (verify_jwt=false, вызывает Apple): разобрать signedPayload, проверить JWS, затем signedTransactionInfo и signedRenewalInfo. event_id = notificationUUID. user = appAccountToken; если его нет, искать по original_transaction_id. Сопоставить notificationType/subtype со статусом: SUBSCRIBED/DID_RENEW → active; DID_CHANGE_RENEWAL_STATUS AUTO_RENEW_DISABLED → canceled (и обратно active); DID_FAIL_TO_RENEW + GRACE_PERIOD → grace с period_end = gracePeriodExpiresDate; DID_FAIL_TO_RENEW без grace → billing_retry; GRACE_PERIOD_EXPIRED / EXPIRED → expired; REFUND → refunded; REVOKE → revoked; TEST → только записать. productId сопоставлять со справочником (pro_monthly/pro_yearly), неизвестный продукт → 200 и игнорировать. Вызвать apply_appstore_event. Ответ 200 на applied, duplicate, stale и игнорируемые события; 4xx/5xx только на неверную подпись (400) или сбой базы (500), чтобы Apple повторил. Тело ответа без деталей.
4. appstore-verify (с JWT пользователя, через существующий _shared/auth.ts и ratelimit.ts): тело {transactionId}. Запрос Get Transaction Info в App Store Server API. Сначала production, при 4040010 sandbox (только если разрешён env APPSTORE_ALLOW_SANDBOX=true). Проверить JWS ответа, затем appAccountToken == uid вызывающего, иначе 403 appstore.account_mismatch. Применить через apply_appstore_event с event_id = 'verify:'+transactionId+':'+signedDate. Вернуть {plan, state, expires}, вычисленные из entitlement_for_user.
5. Добавить коды ошибок в стиле существующих (bad.request, rate.limited, appstore.account_mismatch, appstore.unavailable) и задокументировать в docs/BACKEND.md.
Не трогать: pc-token, pc-login-*, delete-account, _shared/entitlement.ts (подпись токена ПК), формат токена прав.
Критерии приёмки: подделанная подпись, чужой корень, неверный bundleId → 400 без записи; дубль notificationUUID → 200 без изменений; transaction с чужим appAccountToken → 403; sandbox-транзакция отклоняется при APPSTORE_ALLOW_SANDBOX≠true; секреты не попадают в логи и ответы; после REFUND следующий pc-token выдаёт state revoked (через entitlement_for_user).
Тесты: deno test с тестовой цепочкой (самоподписанный корень, отпечаток подменяется только в тестах через параметр, не через env прода) — валидный и невалидный JWS, неверный OID, истёкший сертификат; маппинг всех типов уведомлений; идемпотентность (мок db); verify с моком fetch (production 200, 4040010 → sandbox, mismatch).
Зависит от: E7-1
```

```
ЗАДАНИЕ E7-3: Удаление Apple-аккаунта: повторный вход и отзыв токена Apple
Исполнитель: backend-developer
Файлы: backend/supabase/functions/_shared/apple_auth.ts (новый), backend/supabase/functions/delete-account/index.ts, тесты delete-account, docs/BACKEND.md
Сделать:
1. delete-account: признавать свежим и вход через Apple. В freshAmr допустить метод, который GoTrue пишет для входа по id_token (проверить фактическое значение amr method у Supabase для provider apple, например "oauth"/"id_token"), с тем же лимитом REAUTH_MAX_AGE_SEC=300, плюс проверки iat и last_sign_in_at как сейчас. Только если у пользователя есть identity provider=apple.
2. Тело запроса delete-account: необязательное поле apple_authorization_code (одноразовый code из ASAuthorizationAppleIDCredential, полученный при повторном входе). Если пользователь Apple: обменять code на токены (POST https://appleid.apple.com/auth/token, client_id = APPLE_BUNDLE_ID, client_secret = JWT ES256: iss=APPLE_TEAM_ID, sub=client_id, aud=https://appleid.apple.com, kid=APPLE_SIWA_KEY_ID, срок жизни ≤ 5 мин). Затем POST /auth/revoke с refresh_token (если его нет, то access_token), token_type_hint. Секреты (только имена): APPLE_TEAM_ID, APPLE_SIWA_KEY_ID, APPLE_SIWA_PRIVATE_KEY_P8. Refresh token Apple нигде не сохранять.
3. Порядок: проверка свежести → revoke у Apple → account_delete. Если revoke не удался (сеть/5xx Apple): удаление всё равно выполнить, в ответе вернуть флаг apple_revoke:"failed", ошибку залогировать без токенов. Если code отсутствует у Apple-пользователя: 400 apple.code_required.
4. При активной подписке appstore (status active/canceled/grace, period_end > now) удаление не блокировать. В ответ добавить subscription_active:true, чтобы клиент показал ссылку на управление подписками Apple. Отменить подписку Apple с сервера нельзя.
Не трогать: порог 300 с, логику для password/otp, account_delete SQL, payment_events (без user_id).
Критерии приёмки: Apple-пользователь с входом старше 300 с → 401 reauth.required; свежий вход без code → 400 apple.code_required; со свежим входом и code → вызваны token и revoke (мок), аккаунт удалён; сбой revoke → удалён и apple_revoke:"failed"; пользователь с паролем ведёт себя как раньше; секреты и токены не в логах.
Тесты: deno test с моком fetch к appleid.apple.com; проверка claims client secret JWT; все ветки выше; регресс существующих тестов delete-account.
Зависит от: нет (параллельно с E7-1/E7-2 нельзя, тот же исполнитель — после E7-2)
```

```
ЗАДАНИЕ E7-4: StoreKit 2: покупка, восстановление, управление подпиской
Исполнитель: ios-developer
Файлы: ios/NexusKit/Sources/NexusKit/StoreService.swift (новый: протокол + реализация StoreKit 2), ios/NexusKit/Sources/NexusKit/ (клиент appstore-verify рядом с GoTrueAccountService), ios/NexusKit/Tests/** , ios/NexusPC/NexusPC.storekit (новый), ios/NexusPC/Views/Account/ProView.swift, ProContent, LaunchPaywallView, ios/NexusPC/ViewModels/AccountModel.swift, Localizable EN/RU, схема Xcode (StoreKit Configuration только для Debug)
Сделать:
1. Продукты: группа "Nexus Pro"; ID io.github.narek814.nexuspc.pro.monthly ($3.99) и io.github.narek814.nexuspc.pro.yearly ($29.99). Префикс заменить на финальный Bundle ID, если он поменяется (решение владельца по Bundle ID). Справочник ID → pro_monthly/pro_yearly держать в одном месте.
2. Цены и период брать только из Product.displayPrice и subscription.subscriptionPeriod. Никаких захардкоженных цен. Если продукты не загрузились, показать состояние ошибки с повтором, кнопки покупки неактивны.
3. Покупка: product.purchase(options: [.appAccountToken(UUID(uuidString: userId))]). Покупка доступна только залогиненному: без аккаунта вместо кнопки «Подписаться» показать «Войти, чтобы оформить Pro» → экран входа. Обработать .success(verified) → вызвать appstore-verify с transactionId → обновить entitlement с сервера → transaction.finish() только после успешного ответа сервера (иначе finish при следующем запуске через Transaction.updates/unfinished). .success(unverified) → ошибка, finish. .pending (Ask to Buy, SCA) → текст «Ожидает подтверждения», без выдачи Pro. .userCancelled → тихо.
4. Слушатель Transaction.updates с запуска приложения: отправлять каждую подтверждённую транзакцию в appstore-verify. Pro в UI показывать только по ответу сервера (entitlement), а не по локальному StoreKit. Локальный Transaction.currentEntitlements используется лишь как подсказка «обновляется».
5. «Восстановить покупки»: AppStore.sync(), затем отправить currentEntitlements в verify. Если appAccountToken транзакции ≠ текущий пользователь (сервер вернул appstore.account_mismatch), показать понятный текст «Подписка привязана к другому аккаунту Nexus».
6. «Управление подпиской»: .manageSubscriptionsSheet (iOS 15+). Ссылка видна при активной подписке appstore.
7. Тексты 3.1.2 рядом с кнопкой покупки (EN/RU): название, длительность, цена из StoreKit, «Подписка продлевается автоматически, если не отключить автопродление минимум за 24 часа до конца периода. Оплата списывается с Apple ID. Управлять и отменить — в настройках App Store». Ссылки на Условия (EULA) и Политику конфиденциальности, кликабельные.
8. Включить ранее отключённые кнопки в ProView/ProContent. LaunchPaywallView: кнопка закрытия видна и активна сразу; показ не чаще раза в 24 ч и никогда пользователю с Pro.
9. Конфигурация StoreKit (.storekit) с обоими продуктами для Debug и тестов StoreKitTest (SKTestSession): покупка, ask-to-buy, refund, expire.
Не трогать: протокол, NexusKit transport/pairing, DeleteAccountView (отдельное задание), Tailscale-ограничения App Store-сборки.
Критерии приёмки: нет захардкоженных цен (grep "\$3.99|29.99" в ios/ пусто, кроме .storekit); покупка без аккаунта невозможна; finish только после ответа сервера; pending не даёт Pro; тексты автопродления и ссылки есть в EN и RU; закрытие пейвола доступно сразу.
Тесты: юнит-тесты NexusKit с моком StoreService (success/pending/cancel/unverified/mismatch, finish-порядок); StoreKitTest на macOS runner CI (Mac нет). Если в CI нет macOS-джоба, указать, что не запускалось.
Зависит от: E7-2 (контракт appstore-verify)
```

```
ЗАДАНИЕ E7-5: Удаление аккаунта Apple в iOS
Исполнитель: ios-developer
Файлы: ios/NexusPC/Views/Account/DeleteAccountView.swift, ios/NexusPC/ViewModels/AccountModel.swift, ios/NexusKit/Sources/NexusKit/GoTrueAccountService.swift, Localizable EN/RU, тесты NexusKit
Сделать:
1. Убрать заглушку account.delete.apple.unavailable (DeleteAccountView.swift около строки 82). Для isAppleUser на шаге 2 показать кнопку SignInWithAppleButton (повторный вход): nonce → signInWithApple(identityToken:nonce:) (уже есть, GoTrueAccountService.swift:126) → сохранить authorizationCode только в памяти → сразу вызвать delete-account с apple_authorization_code. code одноразовый и короткоживущий: не хранить и не логировать.
2. Ответ subscription_active:true показать до подтверждения (предупреждение и кнопка «Управление подписками Apple» через manageSubscriptionsSheet) и после удаления. Предупреждение показывать до удаления по данным entitlement.
3. Обработать 401 reauth.required (предложить войти снова), 400 apple.code_required, apple_revoke:"failed" (аккаунт удалён; текст о том, что доступ можно отозвать в настройках Apple ID).
Не трогать: путь удаления с паролем, StoreKit-код.
Критерии приёмки: Apple-пользователь может удалить аккаунт полностью из приложения; заглушки нет; code не попадает в логи и хранилище.
Тесты: юнит-тесты AccountModel с моком сервиса на все ветки ответа.
Зависит от: E7-3
```

```
ЗАДАНИЕ E7-6: Настройка после активации Developer Program и деплой (только подготовка, без публикации)
Исполнитель: release-manager
Файлы: docs/ (чек-лист релиза E7), tools/** при необходимости
Сделать: чек-лист для владельца:
- App Store Connect: группа подписок, 2 продукта с ID из E7-4, локализации EN/RU, скриншот для ревью.
- Ключ In-App Purchase (.p8) и Sign in with Apple key, Services ID, Return URL Supabase.
- Supabase Auth → провайдер Apple: client IDs = Bundle ID (+ Services ID для веба E8).
- Секреты Edge (только имена): ASC_ISSUER_ID, ASC_KEY_ID, ASC_PRIVATE_KEY_P8, APPLE_BUNDLE_ID, APPLE_APP_APPLE_ID, APPLE_TEAM_ID, APPLE_SIWA_KEY_ID, APPLE_SIWA_PRIVATE_KEY_P8, APPSTORE_ALLOW_SANDBOX.
- URL уведомлений v2: production и sandbox → appstore-notify; проверка через Request a Test Notification.
- Sandbox-тестеры; прогон в TestFlight: покупка, Ask to Buy, ускоренное продление, refund, удаление Apple-аккаунта.
- Paid Apps Agreement, налоги и банк (без них продукты не загрузятся).
Не трогать: код приложения и backend.
Критерии приёмки: чек-лист покрывает все пункты; ни одного значения секрета в репозитории.
Тесты: нет.
Зависит от: E7-1..E7-5, активация Developer Program
```

Передача в QA, общий шаблон для каждого задания:
```
ПЕРЕДАЧА В QA <E7-n>
Изменённые файлы: <пути>
Что проверить: <критерии приёмки из задания>
Запущено: <deno test / supabase db reset + SQL-тесты / swift test / xcodebuild test — результат> / Не запускалось: <StoreKitTest без macOS, sandbox без Developer Program>
```

security-auditor обязателен после QA для E7-2 (цепочка x5c, закреплённый корень, идемпотентность, mismatch appAccountToken, секреты), E7-3 (client secret, revoke, свежесть 300 с для Apple amr), E7-1 (security definer, гранты), а также точечно для E7-5 (обращение с code).

## 4. Риски и App Review
- **Окно «5 секунд без закрытия» раз в сутки.** Высокий риск отказа. Принудительная задержка закрытия пейвола расходится с 3.1.2 (ясность и отсутствие давления при покупке) и 5.6 / 5.6.3 (манипулятивные практики). При ревью это часто отмечают как мешающий интерфейс, особенно при показе на каждом запуске. К тому же 4.2.7 требует, чтобы основная функция (управление своим ПК) работала. Рекомендация: закрываемый пейвол сразу, не чаще раза в 24 ч, не на первом запуске до первого подключения, никогда пользователю с Pro, плюс пейвол в контексте при нажатии на Pro-функцию. Таймер, если очень нужен, допустим только как анимация без блокировки закрытия.
- **3.1.2(a)**: на экране покупки должны быть цена из StoreKit, период, текст автопродления, ссылки на EULA и Политику. Ссылки нужны и в метаданных App Store Connect. Это закрывает E7-4.
- **3.1.1**: все Pro-функции на iOS продаются только через IAP. Ссылок на оплату на сайте (E8) из приложения нет. Pro, купленный на сайте, распознаётся (разрешено «multiplatform»), но в приложении нельзя призывать покупать вне IAP.
- **5.1.1(v)**: удаление внутри приложения с отзывом токена Apple закрывается в E7-3/E7-5.
- **Покупка без аккаунта.** Требование «аккаунт перед покупкой» допустимо, потому что права привязаны к аккаунту и нужны на ПК (5.1.1). Ревьюеру нужен демо-аккаунт.
- **«Права по аккаунту владельца ПК»**: подписчик, подключившийся к чужому ПК, Pro там не получит. Это нужно явно написать на пейволе, иначе будут жалобы и возможные претензии по 3.1.2 («что вы получаете»).
- **Регион RU**: оплата в российском App Store может быть недоступна (COMMERCIAL_PLAN:73). StoreKit в этом случае вернёт пустой список продуктов, а UI покажет ошибку с повтором. Пункт уже в задании.
- **Технические**: нет Mac, поэтому StoreKitTest и подпись идут только через macOS runner GitHub Actions (минуты бесплатны для публичного репозитория, для приватного лимит). Самописная проверка X.509 в Deno заметно сложнее и рискованнее, чем кажется.
- **Совместимость**: протокол v1, агент, `capabilities` и токен прав не меняются. Старые и новые клиенты совместимы. Android позже будет использовать тот же сервер через свой источник `play` (потребуется расширить check source, это не в E7).

## НУЖНО РЕШЕНИЕ
1. **Окно 5 с без закрытия**: рекомендую отказаться (закрытие сразу, раз в 24 ч, без Pro).
2. **Bundle ID и префикс product ID** (COMMERCIAL_PLAN:288): финальный ID задать до создания продуктов, после создания их не переименовать. Рекомендую решить до E7-6.
3. **Зависимость для X.509/JWS в Deno** (D10): рекомендую сначала попробовать без зависимости (WebCrypto и минимальный разбор DER). Если не получится, допустить одну проверенную библиотеку (например, `@peculiar/x509` или официальную `app-store-server-library` для Node) после аудита лицензии security-auditor.
4. **Refresh token Apple**: рекомендую **не хранить**. Отзыв делать одноразовым authorization code при обязательном повторном входе перед удалением (≤300 с, как вы решили). Хранение (pgsodium/Vault, шифрование) ни к чему.
5. **Удаление при активной подписке**: рекомендую не блокировать, а предупреждать и вести на управление подписками Apple (с сервера её не отменить). `payment_events` остаётся без user_id.
6. **Sandbox в production-проекте Supabase**: рекомендую `APPSTORE_ALLOW_SANDBOX=true` до релиза (нужен для TestFlight и ревьюеров, ревью идёт в sandbox!) и отдельно разделять строки по `environment`. Важно: ревью Apple покупает в sandbox на production-сборке, поэтому полностью отключать sandbox нельзя. Pro из sandbox получают только тестеры и ревьюеры.
7. **Семейный доступ (Family Sharing)**: рекомендую выключить. appAccountToken привязан к одному аккаунту, а участники семьи получили бы транзакции без своего токена.
8. **Пробный период / вводное предложение**: не входит в решения. Рекомендую без пробного периода в E7.

## 5. Проверенные источники
`.claude/AGENT_RULES.md` (разд. 8), `backend/supabase/migrations/20261123000003_entitlements.sql`, `20261128000011_approve_limit_video.sql`, список миграций и функций, `backend/supabase/functions/delete-account/index.ts`, `_shared/` (список, `entitlement.ts` TTL), `ios/NexusKit/Sources/NexusKit/GoTrueAccountService.swift:125-145`, `ios/NexusPC/Views/Account/DeleteAccountView.swift:70-95`, `docs/COMMERCIAL_PLAN.md` (строки 40-73, 105-111, 204-288). Правила App Review 3.1.1/3.1.2/5.1.1(v)/5.6 и маппинг уведомлений v2 приведены по памяти, в сети не проверялись. Тип `amr` для входа Apple в GoTrue нужно проверить в E7-3.