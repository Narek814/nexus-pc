# App Store: тексты карточки Nexus PC (EN / RU)

Задание STORE-TEXT. Версия 1.0. Тексты сверены с кодом и документами (источники в разделе 8).
Длины посчитаны вручную; поля до 170 символов посчитаны точно, длинные поля (Description, Review Notes) — оценка с запасом. Перед вставкой проверить счётчиком App Store Connect.

Ограничения, соблюдённые в текстах:
- нет включения ПК по сети (функция убрана); в Siri есть `WakePCIntent` — в карточке не упоминается;
- только та же домашняя сеть, без доступа через интернет;
- нет чужих брендов (кроме Windows, iPhone, Apple ID, Siri);
- нет демо-режима в коде (`grep demo` по `ios/NexusPC` — пусто), поэтому для ревью предлагается видео.

## 1. Name и Subtitle

| Поле | Лимит | EN | Длина | RU | Длина |
|---|---|---|---|---|---|
| Name | 30 | `Nexus PC: Windows Remote` | 24 | `Nexus PC: пульт для Windows` | 27 |
| Subtitle | 30 | `Control your PC over Wi-Fi` | 26 | `Управление ПК по Wi-Fi` | 22 |

Запасной вариант Name: `Nexus PC` (8) — если владелец хочет короткое имя без ключевых слов.

## 2. Promotional Text (≤170)

EN (138):
```
Turn your iPhone into a touchpad, keyboard and power button for your Windows PC. Pair with a QR code and control it over your home Wi-Fi.
```

RU (128):
```
Тачпад, клавиатура и кнопка питания для ПК с Windows прямо в iPhone. Сопряжение по QR-коду, управление по домашней Wi-Fi сети.
```

## 3. Description (≤4000)

### EN (≈2 650)
```
Nexus PC turns your iPhone into a remote for your Windows PC. Shut it down from the couch, type on its keyboard, watch its temperatures or send a photo to it — all over your home Wi-Fi.

Nexus PC needs the free Nexus PC agent on your PC: Windows 10 (22H2 or later) or Windows 11, 64-bit. Download it at narek814.github.io/nexus-pc. Your iPhone and PC must be on the same home network; Nexus PC doesn't work over the internet.

POWER
• Shut down, restart, sleep or lock your PC
• Shut down on a timer and cancel it if you change your mind

TOUCHPAD, KEYBOARD AND MEDIA
• Use your iPhone as a touchpad with gestures
• Type on your PC with the iPhone keyboard
• Play, pause and change the volume

PC SCREEN ON YOUR PHONE
• See your PC's screen on your iPhone

MONITORING
• CPU, GPU and memory load and temperatures
• History of the last 10 minutes (up to 24 hours with Pro)

FILES AND CLIPBOARD
• Send photos, videos and files to your PC, and save files from it
• Send text to the PC clipboard and take it back

APPS AND PROFILES
• Launch apps you've added on your PC
• Profiles open several apps with one tap (Pro)

AUTOMATIONS (Pro)
• Let your PC do things on schedule

RGB LIGHTING (Pro)
• Colors, effects and lighting profiles for compatible devices

SIRI AND WIDGET
• Ask Siri to lock, sleep, shut down or restart your PC, run a profile or open an app
• Quick actions from a Home Screen widget

SECURITY
• Pairing with a QR code shown on your PC, confirmed on the PC
• All traffic is encrypted, and your iPhone trusts only your PC's certificate
• The agent accepts connections only from your home network
• Commands, screen images, files and clipboard text go directly between your iPhone and your PC and are not sent to us

Some features need a permission that you turn on on your PC. Some work only with compatible hardware.

FREE AND PRO
Free has no time limit: power, PC status, apps, keyboard, touchpad, PC screen, monitoring with 10-minute history and file transfer up to 500 MB a day. Free shows ads.

Nexus PC Pro adds app profiles, RGB lighting control, automations, monitoring history for 1 hour and 24 hours, unlimited file transfer, smooth video of the PC screen and no ads. Pro needs a Nexus PC account.

Pro is available as an auto-renewable subscription: $3.99 a month or $29.99 a year. Prices may vary by country.

Payment is charged to your Apple ID account at confirmation of purchase. The subscription renews automatically unless auto-renew is turned off at least 24 hours before the end of the current period. Your account is charged for renewal within 24 hours before the end of the current period. You can manage or cancel the subscription in your App Store account settings.

Terms of Service: https://narek814.github.io/nexus-pc/terms/
Privacy Policy: https://narek814.github.io/nexus-pc/privacy/
```

### RU (≈2 750)
```
Nexus PC превращает iPhone в пульт для ПК с Windows. Выключите компьютер с дивана, печатайте на нём, следите за температурой или отправьте на него фото — всё по домашней Wi-Fi сети.

Нужен бесплатный агент Nexus PC на компьютере: Windows 10 (22H2 или новее) или Windows 11, 64-бит. Скачать: narek814.github.io/nexus-pc. iPhone и ПК должны быть в одной домашней сети; через интернет Nexus PC не работает.

ПИТАНИЕ
• Выключение, перезагрузка, сон и блокировка ПК
• Выключение по таймеру с возможностью отмены

ТАЧПАД, КЛАВИАТУРА И МЕДИА
• iPhone как тачпад с жестами
• Ввод текста на ПК с клавиатуры iPhone
• Воспроизведение, пауза и громкость

ЭКРАН ПК НА ТЕЛЕФОНЕ
• Экран компьютера на iPhone

МОНИТОРИНГ
• Загрузка и температура процессора, видеокарты и памяти
• История за 10 минут (с Pro — до 24 часов)

ФАЙЛЫ И БУФЕР ОБМЕНА
• Отправка фото, видео и файлов на ПК и сохранение файлов с ПК
• Текст в буфер обмена ПК и обратно

ПРОГРАММЫ И ПРОФИЛИ
• Запуск программ, добавленных на ПК
• Профили: несколько программ одним нажатием (Pro)

АВТОМАТИЗАЦИИ (Pro)
• ПК выполняет действия по расписанию

RGB-ПОДСВЕТКА (Pro)
• Цвета, эффекты и профили подсветки для совместимых устройств

SIRI И ВИДЖЕТ
• Попросите Siri заблокировать, усыпить, выключить или перезагрузить ПК, запустить профиль или программу
• Быстрые действия из виджета на экране «Домой»

БЕЗОПАСНОСТЬ
• Сопряжение по QR-коду на экране ПК с подтверждением на ПК
• Весь трафик зашифрован, iPhone доверяет только сертификату вашего ПК
• Агент принимает подключения только из домашней сети
• Команды, изображение экрана, файлы и буфер обмена передаются напрямую между iPhone и ПК и не отправляются нам

Некоторым функциям нужно разрешение, которое включается на ПК. Некоторые работают только с совместимым оборудованием.

FREE И PRO
Free бесплатен и без ограничения по времени: питание, состояние ПК, программы, клавиатура, тачпад, экран ПК, мониторинг с историей за 10 минут и передача файлов до 500 МБ в день. В Free показывается реклама.

Nexus PC Pro добавляет профили программ, управление RGB-подсветкой, автоматизации, историю мониторинга за 1 час и 24 часа, передачу файлов без ограничений, плавное видео экрана ПК и отключает рекламу. Для Pro нужен аккаунт Nexus PC.

Pro — автовозобновляемая подписка: $3.99 в месяц или $29.99 в год. Цена может отличаться в зависимости от страны.

Оплата списывается с вашего Apple ID при подтверждении покупки. Подписка продлевается автоматически, если автопродление не отключено минимум за 24 часа до конца текущего периода. Плата за продление списывается в течение 24 часов до конца текущего периода. Управлять подпиской и отменить её можно в настройках учётной записи App Store.

Условия использования: https://narek814.github.io/nexus-pc/ru/terms/
Политика конфиденциальности: https://narek814.github.io/nexus-pc/ru/privacy/
```

Пути страниц: `site/build.py`, `page_path()` — EN `terms/`, `privacy/`; RU `ru/terms/`, `ru/privacy/`.

## 4. Keywords (≤100, без пробелов, без слов из Name/Subtitle)

EN (99):
```
mouse,keyboard,touchpad,shutdown,sleep,restart,monitor,cpu,gpu,rgb,file,transfer,clipboard,lighting
```

RU (98):
```
мышь,клавиатура,тачпад,выключение,перезагрузка,мониторинг,процессор,видеокарта,rgb,подсветка,файлы
```

## 5. What's New (1.0)

EN (89): `First release of Nexus PC. Control your Windows PC from your iPhone over your home Wi-Fi.`

RU (80): `Первая версия Nexus PC: управление ПК с Windows с iPhone по домашней Wi-Fi сети.`

Примечание: для первой версии App Store Connect поле What's New обычно не показывает; текст пригодится для 1.0.1.

## 6. App Review Notes (EN, ≈2 300 из 4000)

```
WHAT THE APP DOES
Nexus PC is a remote control for a Windows PC. The iPhone app connects directly to the free Nexus PC agent installed on the user's PC (Windows 10 22H2+ or Windows 11, 64-bit). Both devices must be on the same local network (Wi-Fi). There is no cloud relay and no access over the internet. Agent download: https://narek814.github.io/nexus-pc/

PAIRING
The agent shows a QR code on the PC. The user scans it in the app, and pairing is confirmed with a button on the PC. Traffic is encrypted (TLS) and the app trusts only the certificate from the QR code.

HOW TO REVIEW WITHOUT A PC
The app has no demo mode. Without a paired PC you can check: first-run onboarding; the five tabs (Home, Control, PC, Automations, More) with their "PC not connected" states; More → Account (sign up, sign in, Sign in with Apple, delete account); the Nexus PC Pro screen with purchase and restore; Settings and Help & Support.
A video of the app working with a real PC: <VIDEO LINK — added by the owner>

TEST ACCOUNT
Username: <filled in by the owner>
Password: <filled in by the owner>
The account is needed only for Pro. All free features work without an account.

IN-APP PURCHASES
Subscription group "Nexus Pro": io.github.narek814.nexuspc.pro.monthly ($3.99/month) and io.github.narek814.nexuspc.pro.yearly ($29.99/year), auto-renewable.
Where: More → Account → Nexus PC Pro. Sign in first, choose Monthly or Yearly, tap "Subscribe". "Restore Purchases" and "Manage Subscription" are on the same screen, together with the auto-renewal terms and links to Terms of Service and Privacy Policy.

ADVERTISING AND TRACKING
The free version shows a full-screen (interstitial) Google AdMob ad from time to time after completed actions: never in the first minute, and never during touchpad, keyboard, screen viewing, file transfer or pairing. There are no ads with Pro. Before ads are loaded, the app shows the App Tracking Transparency request; if the user declines, the advertising identifier is not used for ads.

ACCOUNT DELETION
More → Account → Delete Account. The user confirms with the password, or with Apple for Sign in with Apple accounts. The account, its email, the list of PCs in the account and Pro are deleted on the server. Deleting the account does not cancel an App Store subscription; the user is told about this.

SIGN IN WITH APPLE
Supported on the sign-in screen (More → Account), alongside email and password.

PERMISSIONS ON THE PC
Some features (mouse and keyboard, screen, files, lighting) must be allowed on the PC in the agent: tray icon N → Devices and permissions. The app explains this when a permission is off.
```

Оценка длин: Review Notes ≈2 300 — запас большой.

## 7. Открытые вопросы

1. НУЖНО РЕШЕНИЕ: видео для App Review — записать работу с реальным ПК (сопряжение, питание, тачпад, экран, покупка Pro в sandbox) и вставить ссылку; без него ревью без ПК почти наверняка запросит демонстрацию (Guideline 2.1).
2. НУЖНО РЕШЕНИЕ: страницы Terms и Privacy сейчас с баннером «Draft» (`termsDraftBanner`, `privacyDraftBanner`). Перед отправкой на ревью их нужно финализировать.
3. НУЖНО РЕШЕНИЕ: Name — `Nexus PC: Windows Remote` или короткий `Nexus PC`.
4. Проверить исполнителю/QA до отправки (утверждения в Review Notes, которые я не подтвердил строкой кода):
   - поведение рекламы при отказе в ATT (только неперсонализированная) — `ios/NexusPC/Services/AdsService.swift`;
   - что на экране Pro есть ссылки на Terms/Privacy (требование 3.1.2) и путь More → Account → Nexus PC Pro;
   - что предупреждение «удаление аккаунта не отменяет подписку» показывается в приложении (в Terms оно есть: `termsPlansRenew`);
   - список жестов/медиа-клавиш и «выключение по таймеру» — по `docs/USER_GUIDE.md`.
5. Китай: уведомления App Store Connect о Security Assessment и AIGC относятся к распространению в материковом Китае. AI-функций в приложении нет. Самый простой путь — исключить China mainland в Pricing and Availability (решение владельца).

## 8. Источники
- `site/i18n/en.json`, `ru.json` — тарифы, требования к ПК, Terms (автопродление), Privacy.
- `site/build.py` — пути страниц.
- `SECURITY.md` — TLS, pinning по QR, подтверждение на ПК, только локальная сеть.
- `ios/NexusPC/Siri/PCIntents.swift`, `ios/NexusWidgets/NexusWidgets.swift` — Siri и виджет.
- `ios/NexusPC/Siri/Localizable.xcstrings` — `pro.*`, `account.delete.*`.
- `docs/releases/E7-APPSTORE.md` — ID продуктов, Sign in with Apple.
- App Store Review Guidelines 3.1.2 (подписки): https://developer.apple.com/app-store/review/guidelines/#subscriptions
