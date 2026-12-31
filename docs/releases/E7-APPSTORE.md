# E7-6. App Store: настройка после активации Developer Program (чек-лист владельца)

Только подготовка. Значений секретов здесь нет: только имена.

Исходные данные (из кода):
- Bundle ID приложения: `io.github.narek814.nexuspc` (`ios/project.yml`, цель NexusPC).
- Bundle ID виджета: `io.github.narek814.nexuspc.widgets` (цель NexusWidgets). Других целей нет.
- App Groups не используются, регистрировать не нужно.
- Sign in with Apple используется (`ios/NexusPC/Views/Account/SignInView.swift`, `DeleteAccountView.swift`).
- Продукты (E7-4): группа «Nexus Pro»; `io.github.narek814.nexuspc.pro.monthly` ($3.99), `io.github.narek814.nexuspc.pro.yearly` ($29.99).
- Supabase `uiaqkoqpubbudjnuhkvk`; `appstore-notify` verify_jwt=false (`backend/supabase/config.toml:35-36`).

## 0. Блокеры

| Пункт | Статус | Доказательство | Что нужно |
|---|---|---|---|
| Entitlement `com.apple.developer.applesignin` | готово 2026-12-13 | `ios/project.yml`: `entitlements:` у цели NexusPC (XcodeGen создаёт `NexusPC.entitlements`) | проверить в первой сборке TestFlight |
| `ITSAppUsesNonExemptEncryption` | готово 2026-12-13: NO (решение владельца, только стандартное шифрование iOS) | `ios/project.yml`, info.properties | — |
| `.github/workflows/testflight.yml` | одобрено владельцем 2026-12-13 | записан | первый запуск |
| Bundle ID окончательный | решено владельцем 2026-12-13: `io.github.narek814.nexuspc` | E7-PLAN, решение 2 | продукты не переименовываются |

## 1. Сделать без Mac (по порядку)

1. Соглашения: https://appstoreconnect.apple.com/agreements → Paid Apps Agreement, Tax Forms (W-8BEN), Banking → Active.
2. Team ID: https://developer.apple.com/account → Membership details.
3. Bundle ID приложения: https://developer.apple.com/account/resources/identifiers/list → App IDs → App → Explicit `io.github.narek814.nexuspc`; capabilities Sign in with Apple (primary), In-App Purchase.
4. Bundle ID виджета: Explicit `io.github.narek814.nexuspc.widgets`, без capabilities.
5. Services ID (E8, можно позже): например `io.github.narek814.nexuspc.web` [Р]; Sign in with Apple → Primary App ID из шага 3; Domain `uiaqkoqpubbudjnuhkvk.supabase.co`; Return URL `https://uiaqkoqpubbudjnuhkvk.supabase.co/auth/v1/callback`.
6. Ключ Sign in with Apple: https://developer.apple.com/account/resources/authkeys/list → Sign in with Apple → Primary App ID; `.p8` (один раз), Key ID.
7. Запись приложения: https://appstoreconnect.apple.com/apps → New App (iOS, «Nexus PC», English (U.S.), Bundle ID шага 3, SKU `nexuspc-ios`); App Information → Apple ID = `APPLE_APP_APPLE_ID`; добавить Russian.
8. Подписки: Monetization → Subscriptions → группа «Nexus Pro» (EN/RU) → monthly 1 мес $3.99, yearly 1 год $29.99; у каждого Localization EN/RU, Review Information: скриншот экрана покупки (с iPhone из TestFlight), Review Notes. Первые подписки уходят на ревью с первой версией.
9. Ключ In-App Purchase (сервер): Users and Access → Integrations → In-App Purchase → `.p8`, Key ID; Issuer ID на вкладке App Store Connect API.
10. Ключ App Store Connect API (CI, отдельный): Integrations → App Store Connect API → Team Keys → роль App Manager → `.p8`, Key ID, Issuer ID.
11. Supabase: https://supabase.com/dashboard/project/uiaqkoqpubbudjnuhkvk/auth/providers → Apple → Enable; Client IDs = Bundle ID (+ Services ID для E8). Secret Key (JWT, до 6 мес.) нужен только вебу.
12. Секреты Edge (имена): `ASC_ISSUER_ID`, `ASC_KEY_ID`, `ASC_PRIVATE_KEY_P8` (шаг 9), `APPLE_BUNDLE_ID`, `APPLE_APP_APPLE_ID`, `APPLE_TEAM_ID`, `APPLE_SIWA_KEY_ID`, `APPLE_SIWA_PRIVATE_KEY_P8` (шаг 6), `APPSTORE_ALLOW_SANDBOX` (true; владелец 2026-12-13: не выключать — ревью Apple идёт в sandbox).
13. Деплой (ПК владельца): `supabase db push`; `supabase functions deploy appstore-notify appstore-verify delete-account --project-ref uiaqkoqpubbudjnuhkvk`.
14. Уведомления v2: App Information → App Store Server Notifications → Production и Sandbox, Version 2, `https://uiaqkoqpubbudjnuhkvk.supabase.co/functions/v1/appstore-notify`. Проверка: App Store Server API `POST /inApps/v1/notifications/test` (ключ шага 9) → 200 и запись TEST в `payment_events`.
15. GitHub: https://github.com/narek814/nexus-pc/settings/environments → `testflight`, Required reviewers = владелец, ветка `main`. Секреты окружения: `ASC_API_KEY_ID`, `ASC_API_ISSUER_ID`, `ASC_API_PRIVATE_KEY_P8`, `APPLE_TEAM_ID` (`NEXUS_ACCOUNT_URL`, `NEXUS_ACCOUNT_ANON_KEY` уже есть). Реклама (ADS-1, по желанию; с 2026-12-25 — межстраничная, баннера нет): `NEXUS_ADMOB_APP_ID` (`ca-app-pub-<16 цифр>~<цифры>`) и `NEXUS_ADMOB_INTERSTITIAL_ID` (ID блока формата «Межстраничное объявление» / Interstitial в AdMob, `ca-app-pub-<16 цифр>/<цифры>`) — оба или ни одного; оба пусты → `::warning::`, сборка без рекламы; один, неверный формат или тестовые ID Google (`ca-app-pub-3940256099942544…`) → ошибка. После archive CI сверяет значения в `Info.plist` с секретами и падает, если в нём есть старый ключ `NexusAdBannerUnitID`. Старый секрет `NEXUS_ADMOB_BANNER_ID` больше не читается — удалите его из окружения после добавления нового.
16. Запуск: Actions → TestFlight upload → Run → одобрить; через 10–30 мин сборка в TestFlight; ответить про шифрование.
17. Internal Testing → добавить себя; TestFlight на iPhone.
18. Sandbox-тестер: Users and Access → Sandbox → Test Accounts; на iPhone Настройки → App Store → Sandbox Account.

## 2. Прогон в TestFlight

| Сценарий | Ожидаемо | Статус |
|---|---|---|
| Покупка monthly | active, SUBSCRIBED | [ ] |
| Восстановление | Pro возвращается | [ ] |
| monthly → yearly | одна подписка | [ ] |
| Ask to Buy | pending, Pro не выдан | [ ] |
| Ускоренное продление | DID_RENEW, после отмены EXPIRED | [ ] |
| Отмена автопродления | canceled, Pro до конца периода | [ ] |
| Billing Problem | grace / billing_retry | [ ] |
| Refund | refunded, Pro снят | [ ] |
| Удаление Apple-аккаунта | повторный вход, revoke, приложение исчезло в appleid.apple.com | [ ] |

## 3. Не проверить без запуска
Облачная выдача сертификата/профилей обеим целям ключом App Manager; перекрытие `CODE_SIGNING_ALLOWED=NO` из project.yml переопределениями; переподпись при экспорте и приём загрузки; SDK Xcode `macos-latest`.

## 4. Вероятные ошибки первого запуска
1. Нет entitlement Sign in with Apple.
2. Cloud signing permission error: ключу нужно право Access to Cloud Managed Distribution Certificate или роль Admin [Р].
3. No Accounts / No profiles: Bundle ID не зарегистрирован, неверные Key ID / Issuer ID.
4. bundle version must be higher.
5. Missing Compliance.
6. ITMS-90717: иконка с альфа-каналом.
