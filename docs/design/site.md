# Сайт Nexus PC (EN/RU) — спецификация

Статус: SITE-UX-1, SITE-UX-2 (тарифы, §4.11). Исполнитель вёрстки — `web-developer` (`site/**`).
Опора: `docs/USER_GUIDE.md` (функции), `docs/design/foundations.md` (токены), `docs/design/windows.md` §7.3 (сторонние компоненты), `ios/project.yml` (iOS 17.0).
Пометка **[по умолчанию]** — рекомендация дизайнера, ждёт подтверждения владельца (§7).

---

## 1. Цель и аудитория

Сайт — точка входа для обычного пользователя Windows-ПК с iPhone: понять, что делает Nexus PC, скачать установщик, убедиться, что это безопасно, найти ответы на частые вопросы.

Рамки версии:
- статический сайт, GitHub Pages (`narek814.github.io/nexus-pc`, позже свой домен — все ссылки только относительные);
- установщик `NexusPC-Setup.exe` лежит на самом сайте (`{DOWNLOAD_PATH}`);
- iPhone-приложение: только блок «Скоро в App Store», **без** ссылок на сайдлоад, Sideloadly, IPA, GitHub Actions;
- нет аккаунтов, входа и оплаты на сайте. Тарифы Free / Pro и цены **показываются** в блоке `#pricing` (SITE-UX-2, решение владельца 2026-12-01; заменяет прежнее «без Pro и цен»). Купить Pro на сайте нельзя: обе кнопки тарифов ведут на скачивание установщика, Pro оформляется в iPhone-приложении;
- нет внешних трекеров, аналитики, CDN-шрифтов, внешних скриптов, iframe, cookie, `localStorage`.

Плейсхолдеры (подставляются при сборке релиза): `{VERSION}`, `{SIZE_MB}`, `{SHA256}`, `{DOWNLOAD_PATH}`, `{RELEASE_DATE}`, `{THIRD_PARTY_SOURCES_PATH}`, `{CONTACT_EMAIL}`, `{YEAR}`. Все, кроме `{CONTACT_EMAIL}`, обязательны: если остались неподставленными — сборка падает. `{CONTACT_EMAIL}` пустой → блок «Связь» на странице конфиденциальности не выводится.

---

## 2. Структура

### 2.1 Карта страниц

| Страница | EN | RU |
|----------|----|----|
| Главная (герой, возможности, безопасность, как начать, требования, FAQ) | `/` | `/ru/` |
| Конфиденциальность | `/privacy/` | `/ru/privacy/` |
| Лицензии сторонних компонентов | `/licenses/` | `/ru/licenses/` |
| 404 | `/404.html` (двуязычная) | — |

Язык по умолчанию — EN. Автоперенаправления по языку браузера **нет**; есть переключатель. `<html lang="en">` / `<html lang="ru">`, `<link rel="alternate" hreflang="en|ru|x-default">` на парные страницы.

Якоря главной: `#download`, `#features`, `#pricing`, `#security`, `#start`, `#requirements`, `#faq`, вопросы — `#faq-smartscreen`, `#faq-verify`, `#faq-free`, `#faq-internet`, `#faq-away`, `#faq-iphone`, `#faq-installs`, `#faq-update`, `#faq-uninstall`.

### 2.2 Шапка и подвал (все страницы)

```
десктоп (≥ 1024 px):
┌──────────────────────────────────────────────────────────────┐
│ [N] Nexus PC  Features Pricing Security Get started FAQ EN|RU │
└──────────────────────────────────────────────────────────────┘
мобильная (< 1024 px):
┌──────────────────────────────┐
│ [N] Nexus PC      EN | RU  ☰ │   ☰ (<details>) раскрывает якоря
└──────────────────────────────┘
...
┌──────────────────────────────────────────────────────────────┐
│ Privacy · Third-party licenses · Source code                  │
│ © {YEAR} Nexus PC. <footerTrademarks>                         │
└──────────────────────────────────────────────────────────────┘
```

Логотип — ссылка на главную текущего языка. На страницах privacy/licenses пункты меню ведут на якоря главной (`../#features`).

### 2.3 Главная

```
┌──────────────────────────── HERO (#download) ───────────────┐
│ [логотип N, свечение]                                        │
│ H1  Control your Windows PC from your iPhone                 │
│     Power, apps, monitoring, lighting, files and automations │
│     — over your home network.                                │
│                                                              │
│ [ ⬇  Download for Windows ]        ← основная кнопка         │
│ Version {VERSION} · {SIZE_MB} MB · Windows 10/11, 64-bit     │
│ SHA-256 checksum                                             │
│ {SHA256}                       [Copy]   How to verify ›      │
│ (мобильная вёрстка: строка heroNotWindows)                   │
│                                                              │
│ ┌ iPhone app ─────────────────────────┐                      │
│ │ Coming soon to the App Store        │   ← плашка, не ссылка│
│ └─────────────────────────────────────┘                      │
└──────────────────────────────────────────────────────────────┘
┌──────────────── FEATURES (#features) ───────────────────────┐
│ 9 карточек FeatureCard: 3×3 (≥1024), 2 столбца (768–1023),   │
│ 1 столбец (<768). Под сеткой — featuresNote.                 │
└──────────────────────────────────────────────────────────────┘
┌──────────────── PRICING (#pricing) — §4.11 ─────────────────┐
│ 2 карточки PlanCard рядом (≥768), друг под другом (<768)     │
└──────────────────────────────────────────────────────────────┘
┌──────────────── SECURITY (#security) ───────────────────────┐
│ 4 пункта: домашняя сеть · QR + код · шифрование · разрешения │
│ (2×2 на ≥768, столбец на мобильном)                          │
└──────────────────────────────────────────────────────────────┘
┌──────────────── GET STARTED (#start) ───────────────────────┐
│  ①  Download   ─→   ②  Install   ─→   ③  Pair your iPhone   │
│  (на мобильном — вертикально, стрелки скрыты)               │
│  ③ с плашкой step3Note «скоро» [по умолчанию]               │
└──────────────────────────────────────────────────────────────┘
┌──────────────── REQUIREMENTS (#requirements) ───────────────┐
│ <dl>/таблица из 4 строк: PC · iPhone · Network · Optional    │
└──────────────────────────────────────────────────────────────┘
┌──────────────── FAQ (#faq) — <details> ─────────────────────┐
└──────────────────────────────────────────────────────────────┘
```

### 2.4 Состояния

| Элемент | Состояние | Поведение |
|---------|-----------|-----------|
| Кнопка «Скачать» | обычное / hover / focus / active | градиент `accent.gradient`, текст `text.onAccent`; hover — свечение сильнее; focus — кольцо 2 px `accent.secondary` с отступом 2 px; active — масштаб 0.98 (без него при reduced motion) |
| Кнопка «Скачать» | плейсхолдер не подставлен | сборка падает; на опубликованном сайте `{…}` не бывает |
| Кнопка «Скачать» | мобильная вёрстка (< 768 px) | кнопка активна, под ней `heroNotWindows`. Без определения ОС по User-Agent |
| «Копировать» SHA-256 | без JS | кнопка скрыта (`hidden`, показывает скрипт); хеш — выделяемый `<code>`, переносится (`overflow-wrap:anywhere`) |
| «Копировать» | успех | подпись → `copied` на 2 с, объявляется через `aria-live="polite"` |
| «Копировать» | ошибка | подпись → `copyFailed`, хеш выделяется программно |
| Плашка App Store | всегда | `bg.elevated`, без ссылки и без официального бейджа Apple до публикации |
| FAQ | закрыт / открыт | `<details>`; переход по якорю `#faq-…` открывает вопрос (JS по `hashchange`; без JS — только прокрутка) |
| Переключатель языка | текущий | `aria-current="page"`, не ссылка; второй — ссылка на парную страницу с тем же якорем (JS дописывает `location.hash`; без JS — на начало страницы) |
| Меню ☰ | закрыто / открыто | `<details>`; выбор пункта закрывает меню (JS), Esc закрывает |
| Privacy | черновик [по умолчанию] | баннер `privacyDraftBanner` над текстом, `state.warning` рамка, текст `text.primary` |
| Privacy | `{CONTACT_EMAIL}` пуст | блок «Связь» не выводится целиком |
| 404 | — | `notFoundTitle` EN и RU, ссылки на `/` и `/ru/` |

---

## 3. Компоненты и токены

Цвета — из `foundations.md` §2 как CSS-переменные с теми же именами: `--bg-base` #07070B, `--bg-elevated` #16161E, `--bg-sunken` #0E0E14, `--text-primary` #EBEBF5, `--text-secondary` #9696AA, `--text-on-accent` #07070B, `--accent-primary` #9B5CFF, `--accent-secondary` #00DCFF, `--border-subtle` (белый 12 %), `--state-success` #34D399, `--state-warning` #FBBF24, `--state-danger` #F87171. Градиент кнопки — `accent.primary → accent.secondary`, текст `--text-on-accent`.

Ссылки в тексте — `--accent-secondary`, с подчёркиванием. `--accent-primary` для текста меньше 18.66 px (14 pt bold) не использовать.

Шрифты: системный стек, **без загрузки шрифтов**:
`-apple-system, BlinkMacSystemFont, "Segoe UI Variable Text", "Segoe UI", system-ui, Roboto, "Helvetica Neue", Arial, sans-serif`; моноширинный (хеш, команда): `ui-monospace, "Cascadia Mono", Consolas, "SF Mono", monospace`.

| Роль | Размер | Вес |
|------|--------|-----|
| H1 героя | clamp(2rem, 5vw, 3.5rem), межстрочный 1.1 | 700 |
| H2 раздела | clamp(1.5rem, 3vw, 2.25rem) | 700 |
| H3 карточки | 1.25rem | 600 |
| Текст | 1.0625rem, межстрочный 1.55 | 400 |
| Подпись (версия, размер, хеш) | 0.875rem, `--text-secondary` | 400 |

Все размеры в `rem`, без фиксированных высот у блоков с текстом.

Отступы — шкала foundations §4 (4/8/12/16/24/32/48/64 px). Радиус карточек 16 px, кнопок 14 px. Контент ≤ 1120 px, абзацы ≤ 70 знаков. Вертикальный отступ между разделами 64 px (десктоп) / 48 px (мобильный). Точки перелома: 768 и 1024 px.

Свечение: `box-shadow: 0 0 24px rgb(155 92 255 / .45)` — логотип и основная кнопка; фоновые неоновые пятна — CSS `radial-gradient`, не изображения, не под мелким текстом. При `forced-colors: active` — без теней и градиентов, системные цвета.

Анимации: появление карточек (opacity 0→1, 200 мс, без сдвига) и hover кнопки. `@media (prefers-reduced-motion: reduce)` — анимации и `scroll-behavior: smooth` отключены.

Новые компоненты сайта:

| Компонент | Описание |
|-----------|----------|
| `DownloadCard` | `<a href="{DOWNLOAD_PATH}" download>` в виде кнопки + `downloadMeta` + SHA-256 с «Копировать» и ссылкой «Как проверить» |
| `ComingSoonBadge` | плашка «Скоро в App Store», не интерактивна, не фокусируется |
| `FeatureCard` | inline-SVG иконка (`aria-hidden`) + H3 + 1–2 предложения; `bg.elevated`, рамка `border.subtle` |
| `StepCard` | номер в круге (градиент, `text.onAccent`) + H3 + текст + необязательная заметка |
| `FaqItem` | `<details id="faq-…"><summary>` + ответ |
| `LangSwitch` | две ссылки EN / RU в `<nav aria-label="langSwitchLabel">` |
| `DraftBanner` | плашка-предупреждение на privacy |
| `PlanCard` | карточка тарифа (§4.11): H3 + подзаголовок + цена + кнопка + список «что входит»; вариант `recommended` с меткой `RecommendedBadge` |
| `RecommendedBadge` | текстовая метка «Рекомендуем» над заголовком Pro; градиент `accent.gradient`, текст `text.onAccent`, 0.875rem/600, радиус 999 px; не интерактивна |

Изображения: логотип — SVG, перерисованный с `windows/Nexus.Tray/Assets/NexusPC.ico` / iOS AppIcon (неоновая «N»); `favicon.ico` — копия `NexusPC.ico`; `apple-touch-icon.png` 180 px. Скриншоты не обязательны; если будут — только реальные экраны текущей версии, с `alt`.

---

## 4. Тексты EN/RU

Ключи — для `site/i18n/en.json`, `site/i18n/ru.json` (или две копии вёрстки — выбор за `web-developer`).

### 4.1 Общие

| Ключ | en | ru | Где |
|------|----|----|-----|
| `siteTitle` | Nexus PC — control your Windows PC from your iPhone | Nexus PC — управляйте компьютером с Windows с iPhone | `<title>` главной |
| `metaDescription` | Control power, apps, monitoring, RGB lighting, files and automations on your Windows PC from your iPhone over your home network. | Питание, программы, мониторинг, подсветка RGB, файлы и автоматизации Windows-ПК — с iPhone по домашней сети. | `<meta name="description">` |
| `navFeatures` | Features | Возможности | шапка |
| `navSecurity` | Security | Безопасность | шапка |
| `navStart` | Get started | Как начать | шапка |
| `navFaq` | FAQ | Вопросы | шапка |
| `navMenu` | Menu | Меню | `summary` ☰ (видимый текст для чтения с экрана) |
| `navMainLabel` | Main | Основное меню | `aria-label` навигации |
| `langSwitchLabel` | Language | Язык | `aria-label` переключателя |
| `skipToContent` | Skip to content | Перейти к содержимому | первая ссылка страницы |
| `logoAlt` | Nexus PC — home | Nexus PC — на главную | alt логотипа-ссылки |
| `footerPrivacy` | Privacy | Конфиденциальность | подвал |
| `footerLicenses` | Third-party licenses | Лицензии сторонних компонентов | подвал |
| `footerSource` | Source code | Исходный код | подвал, ссылка на репозиторий GitHub |
| `footerTrademarks` | Windows is a trademark of Microsoft Corporation. iPhone and Siri are trademarks of Apple Inc. Nexus PC is not affiliated with Microsoft or Apple. | Windows — товарный знак Microsoft Corporation. iPhone и Siri — товарные знаки Apple Inc. Nexus PC не связан с Microsoft и Apple. | подвал |

### 4.2 Герой

| Ключ | en | ru |
|------|----|----|
| `heroTitle` | Control your Windows PC from your iPhone | Управляйте компьютером с iPhone |
| `heroSubtitle` | Power, apps, monitoring, RGB lighting, files and automations — over your home network. | Питание, программы, мониторинг, подсветка, файлы и автоматизации — по домашней сети. |
| `downloadButton` | Download for Windows | Скачать для Windows |
| `downloadButtonA11y` | Download Nexus PC for Windows, version {VERSION}, {SIZE_MB} MB | Скачать Nexus PC для Windows, версия {VERSION}, {SIZE_MB} МБ |
| `downloadMeta` | Version {VERSION} · {SIZE_MB} MB · Windows 10/11, 64-bit | Версия {VERSION} · {SIZE_MB} МБ · Windows 10/11, 64-бит |
| `sha256Label` | SHA-256 checksum | Контрольная сумма SHA-256 |
| `copy` | Copy | Копировать |
| `copyA11y` | Copy SHA-256 checksum | Скопировать контрольную сумму SHA-256 |
| `copied` | Copied | Скопировано |
| `copyFailed` | Couldn't copy. Select the text and copy it manually. | Не удалось скопировать. Выделите текст и скопируйте вручную. |
| `howToVerify` | How to verify | Как проверить |
| `heroNotWindows` | The installer runs on a Windows PC. Open this page on your computer to download it. | Установщик запускается на компьютере с Windows. Откройте эту страницу на компьютере, чтобы скачать его. |
| `appStoreTitle` | iPhone app | Приложение для iPhone |
| `appStoreSoon` | Coming soon to the App Store | Скоро в App Store |

### 4.3 Возможности (`#features`)

Сверено с `USER_GUIDE.md` §5–6.

| Ключ | en | ru |
|------|----|----|
| `featuresTitle` | What Nexus PC can do | Что умеет Nexus PC |
| `fPowerTitle` | Power | Питание |
| `fPowerText` | Shut down, restart, sleep or lock your PC — and cancel a shutdown. Wake it from sleep over the network (Wake-on-LAN). | Выключение, перезагрузка, сон, блокировка и отмена выключения. Включение ПК из сна по сети (Wake-on-LAN). |
| `fAppsTitle` | Apps and profiles | Программы и профили |
| `fAppsText` | Launch apps you've added on your PC, or a whole profile like Gaming or Night in one tap. | Запуск программ, добавленных на ПК, или целого профиля — Gaming, Night и других — одним нажатием. |
| `fMonitorTitle` | Monitoring | Мониторинг |
| `fMonitorText` | CPU, GPU and memory load, temperatures, disks and network, with charts for 10 minutes, 1 hour and 24 hours, plus an activity history. | Загрузка процессора, видеокарты и памяти, температуры, диски и сеть, графики за 10 минут, час и сутки, история событий. |
| `fRgbTitle` | RGB lighting | Подсветка RGB |
| `fRgbText` | Colors, effects and lighting profiles for your PC's devices. OpenRGB is included — nothing extra to install. | Цвета, эффекты и профили подсветки для устройств ПК. OpenRGB уже входит в установку — ничего докачивать не нужно. |
| `fTouchTitle` | Touchpad and keyboard | Тачпад и клавиатура |
| `fTouchText` | Use your iPhone as a mouse and type straight into your PC. | iPhone как мышь, а печать — прямо на ПК. |
| `fScreenTitle` | PC screen | Экран ПК |
| `fScreenText` | See your main monitor on your iPhone, tap to click and pinch to zoom. | Основной монитор на экране iPhone: касание — клик, разведение пальцев — приближение. |
| `fFilesTitle` | Files and clipboard | Файлы и буфер обмена |
| `fFilesText` | Send photos and files to your PC, save files from it, and move text between clipboards. | Отправка фото и файлов на ПК, сохранение файлов с ПК и обмен текстом через буфер. |
| `fAutoTitle` | Automations | Автоматизации |
| `fAutoText` | Rules your PC runs on its own — by time, sensor, startup or sign-in — even when your phone is away. | Правила, которые ПК выполняет сам — по времени, датчику, при включении или входе в Windows, — даже без телефона. |
| `fSiriTitle` | Siri and widgets | Siri и виджеты |
| `fSiriText` | “Lock my PC with Nexus PC.” Voice commands in English and Russian, Shortcuts and Home Screen widgets. | «Заблокируй компьютер в Nexus PC». Голосовые команды на русском и английском, «Команды» и виджеты на экране «Домой». |
| `featuresNote` | Some features need a separate permission that you turn on on your PC. Some work only with compatible hardware. | Часть возможностей включается отдельным разрешением на ПК. Некоторые работают только с совместимым оборудованием. |

Не упоминать: Skydimo, доступ через интернет, Android, Mac, аккаунты, вход, покупку на сайте, сроки выхода Pro/App Store, сайдлоад. Pro и цены — только в блоке `#pricing` (§4.11) и в `faqFreeA`; в карточках возможностей метки Pro не ставятся, вместо этого `featuresNote` дополнен (см. ниже).

`featuresNote` (замена, SITE-UX-2): en «Some features need a separate permission that you turn on on your PC. Some work only with compatible hardware. Some are part of Pro — see Pricing.» · ru «Часть возможностей включается отдельным разрешением на ПК. Некоторые работают только с совместимым оборудованием. Некоторые входят в Pro — см. «Тарифы».» Слово «Pricing»/«Тарифы» — ссылка на `#pricing`.

### 4.4 Безопасность (`#security`)

| Ключ | en | ru |
|------|----|----|
| `securityTitle` | Private by design | Безопасность с самого начала |
| `secLocalTitle` | Home network only | Только домашняя сеть |
| `secLocalText` | Your PC isn't exposed to the internet. Your iPhone connects only when it's on the same home network. | ПК не открыт в интернет. iPhone подключается, только когда он в той же домашней сети. |
| `secPairTitle` | Pairing with a QR code | Подключение по QR-коду |
| `secPairText` | Scan a QR code on your PC, then confirm that the same 6-digit code appears on both screens. | Наведите камеру на QR-код на ПК и убедитесь, что на обоих экранах одинаковый 6-значный код. |
| `secTlsTitle` | Encrypted connection | Зашифрованное соединение |
| `secTlsText` | Traffic is encrypted, and your iPhone trusts only your PC's certificate — no one can pose as your computer. | Данные шифруются, а iPhone доверяет только сертификату вашего ПК — выдать себя за ваш компьютер нельзя. |
| `secPermTitle` | You decide what's allowed | Разрешения выдаёте вы |
| `secPermText` | Mouse, keyboard, screen, files and clipboard stay off until you turn them on on your PC. You can turn them off or disconnect a phone at any time. | Мышь, клавиатура, экран, файлы и буфер выключены, пока вы не включите их на ПК. Выключить разрешение или отключить телефон можно в любой момент. |

### 4.5 Как начать (`#start`)

| Ключ | en | ru |
|------|----|----|
| `startTitle` | Get started in 3 steps | Как начать — 3 шага |
| `step1Title` | Download | Скачайте |
| `step1Text` | Download NexusPC-Setup.exe on your Windows PC. | Скачайте NexusPC-Setup.exe на компьютер с Windows. |
| `step2Title` | Install | Установите |
| `step2Text` | Run the installer and allow it to make changes. It sets up everything it needs, including RGB lighting support. When it's done, the N icon appears next to the clock. | Запустите установщик и разрешите ему вносить изменения. Он поставит всё нужное, включая поддержку подсветки. В конце у часов появится значок N. |
| `step2Note` | If Windows shows “Windows protected your PC”, see the FAQ below. | Если Windows покажет «Windows защитила ваш компьютер», загляните в вопросы ниже. |
| `step3Title` | Pair your iPhone | Подключите iPhone |
| `step3Text` | Click the N icon → Connect iPhone…, then scan the QR code in the Nexus PC app on your iPhone and confirm the 6-digit code. | Нажмите значок N → «Подключить iPhone…», отсканируйте QR-код в приложении Nexus PC на iPhone и подтвердите 6-значный код. |
| `step3Note` | Soon: the iPhone app is coming to the App Store. | Скоро: приложение для iPhone появится в App Store. |

`step3Note` — [по умолчанию] шаг остаётся с пометкой «скоро». Название пункта меню трея сверить со `Strings.resx` при вёрстке («Подключить iPhone…» / «Connect iPhone…»).

### 4.6 Системные требования (`#requirements`)

| Ключ | en | ru |
|------|----|----|
| `reqTitle` | System requirements | Системные требования |
| `reqPcLabel` | PC | Компьютер |
| `reqPcValue` | Windows 10 (22H2 or later) or Windows 11, 64-bit (x64). Administrator rights to install. | Windows 10 (22H2 и новее) или Windows 11, 64-бит (x64). Права администратора для установки. |
| `reqIphoneLabel` | iPhone | iPhone |
| `reqIphoneValue` | iOS 17 or later. | iOS 17 или новее. |
| `reqNetLabel` | Network | Сеть |
| `reqNetValue` | PC and iPhone on the same home network. In Windows, the network should be set as Private. | ПК и iPhone в одной домашней сети. В Windows сеть должна быть отмечена как «Частная». |
| `reqHwLabel` | Optional hardware | Дополнительно |
| `reqHwValue` | RGB lighting: devices supported by OpenRGB. GPU temperature: NVIDIA graphics cards. Waking over the network: an adapter that supports Wake-on-LAN. | Подсветка: устройства, которые поддерживает OpenRGB. Температура видеокарты: видеокарты NVIDIA. Включение по сети: сетевая карта с поддержкой Wake-on-LAN. |

### 4.7 FAQ (`#faq`)

| Ключ | en | ru |
|------|----|----|
| `faqTitle` | Frequently asked questions | Частые вопросы |
| `faqSmartScreenQ` | Windows says “Windows protected your PC” or “Unknown publisher”. What should I do? | Windows пишет «Windows защитила ваш компьютер» или «Неизвестный издатель». Что делать? |
| `faqSmartScreenA` | The installer isn't digitally signed yet, so Windows SmartScreen warns about it. Make sure you downloaded it from this site and, if you like, check the SHA-256 checksum. Then click “More info” → “Run anyway”, and “Yes” when Windows asks for permission. | Установщик пока не подписан цифровой подписью, поэтому фильтр SmartScreen предупреждает о нём. Убедитесь, что скачали файл с этого сайта, и при желании сверьте контрольную сумму SHA-256. Затем нажмите «Подробнее» → «Выполнить в любом случае» и «Да» на запрос Windows. |
| `faqVerifyQ` | How do I check the download? | Как проверить скачанный файл? |
| `faqVerifyA` | Open PowerShell in your Downloads folder and run `Get-FileHash .\NexusPC-Setup.exe`. The result must match the SHA-256 shown next to the download button. If it doesn't, delete the file and download it again. | Откройте PowerShell в папке «Загрузки» и выполните `Get-FileHash .\NexusPC-Setup.exe`. Результат должен совпасть с SHA-256 рядом с кнопкой скачивания. Если не совпадает — удалите файл и скачайте снова. |
| `faqFreeQ` | Is Nexus PC free? | Nexus PC бесплатный? |
| `faqFreeA` | Yes. The Free plan costs nothing and has no time limit. Pro adds profiles, lighting control, automations, longer monitoring history, unlimited file transfer and screen video for $3.99 a month or $29.99 a year. Pro will be available in the iPhone app; it can't be bought on this site. | Да. Тариф Free бесплатный и без ограничения по времени. Pro добавляет профили, управление подсветкой, автоматизации, более долгую историю мониторинга, передачу файлов без ограничений и видео экрана — $3.99 в месяц или $29.99 в год. Pro можно будет оформить в приложении для iPhone; на сайте он не продаётся. |
| `faqInternetQ` | Do I need the internet? | Нужен ли интернет? |
| `faqInternetA` | Only to download the installer. Your iPhone controls the PC over your home network — home Wi-Fi is enough, even without internet access. | Только чтобы скачать установщик. iPhone управляет ПК по домашней сети — достаточно домашнего Wi-Fi, даже без выхода в интернет. |
| `faqAwayQ` | Can I control my PC when I'm away from home? | Можно управлять ПК не из дома? |
| `faqAwayA` | No. For your security, Nexus PC works only when your iPhone and PC are on the same home network. | Нет. Ради безопасности Nexus PC работает, только когда iPhone и ПК в одной домашней сети. |
| `faqIphoneQ` | Where do I get the iPhone app? | Где взять приложение для iPhone? |
| `faqIphoneA` | It's coming soon to the App Store. A link will appear on this page as soon as it's available. | Оно скоро появится в App Store. Ссылка появится на этой странице, как только приложение станет доступно. |
| `faqInstallsQ` | What does the installer put on my PC? | Что установщик ставит на ПК? |
| `faqInstallsA` | The Nexus PC service (starts with Windows), the N icon next to the clock, a firewall rule for private networks only, OpenRGB for RGB lighting, and the PawnIO driver for CPU temperature and motherboard lighting. Their licenses are listed on the Third-party licenses page. | Службу Nexus PC (запускается вместе с Windows), значок N у часов, правило брандмауэра только для частных сетей, OpenRGB для подсветки и драйвер PawnIO для температуры процессора и подсветки материнской платы. Их лицензии — на странице «Лицензии сторонних компонентов». |
| `faqUpdateQ` | How do I update? | Как обновить? |
| `faqUpdateA` | Download the new installer from this site and run it. Your paired devices, permissions, profiles and automations are kept. | Скачайте новый установщик с этого сайта и запустите. Подключённые устройства, разрешения, профили и автоматизации сохранятся. |
| `faqUninstallQ` | How do I uninstall? | Как удалить? |
| `faqUninstallA` | Open Windows Settings → Apps → Installed apps, find Nexus PC and choose Uninstall. | Откройте «Параметры» Windows → «Приложения» → «Установленные приложения», найдите Nexus PC и выберите «Удалить». |

Заметки:
- `faqFreeA` — переписан в SITE-UX-2 (тарифы Free/Pro, решение владельца 2026-12-01); цены те же, что в §4.11.
- `faqUninstallA` — [по умолчанию] включён. Запись в «Параметры → Приложения» появится с новым мастером установки (`windows.md` §8). Публиковать пункт в той же версии сайта, где выкладывается установщик с этой записью; команду `--uninstall` на сайте не давать.
- `faqVerifyA` — единственная команда на сайте, допустима (решение координатора): иначе проверить хеш нельзя; пункт необязательный.

### 4.8 Страница «Конфиденциальность»

`docs/PRIVACY_POLICY_DRAFT.md` в репозитории нет. [по умолчанию] Публикуется черновик ниже с баннером «Черновик»; юридическую редакцию утверждает владелец.

```
H1 Privacy
[DraftBanner] Draft. This page will be finalized before the App Store release.
Last updated: {RELEASE_DATE}
H2 This website        — абзац
H2 Nexus PC on your PC and iPhone — абзац
H2 Permissions on iPhone — абзац
H2 Deleting your data  — абзац
H2 Contact             — только если {CONTACT_EMAIL} не пуст
```

| Ключ | en | ru |
|------|----|----|
| `privacyTitle` | Privacy | Конфиденциальность |
| `privacyUpdated` | Last updated: {RELEASE_DATE} | Обновлено: {RELEASE_DATE} |
| `privacyDraftBanner` | Draft. This page will be finalized before the App Store release. | Черновик. Текст будет окончательно утверждён до выхода в App Store. |
| `privSiteH` | This website | Этот сайт |
| `privSiteP` | The site has no analytics, no trackers, no cookies and no third-party fonts or scripts. It is hosted on GitHub Pages; GitHub may process technical data such as IP addresses to deliver the site — see GitHub's privacy statement. | На сайте нет аналитики, трекеров, cookie, сторонних шрифтов и скриптов. Сайт размещён на GitHub Pages; GitHub может обрабатывать технические данные, например IP-адреса, чтобы показывать сайт, — см. заявление о конфиденциальности GitHub. |
| `privAppH` | Nexus PC on your PC and iPhone | Nexus PC на ПК и iPhone |
| `privAppP` | Nexus PC works over your home network. Commands, sensor readings, screen images, files and clipboard text go directly between your iPhone and your PC, encrypted, and are not sent to us. Activity history and automations are stored on your PC. | Nexus PC работает по домашней сети. Команды, показания датчиков, изображение экрана, файлы и текст буфера передаются напрямую между iPhone и ПК в зашифрованном виде и не отправляются нам. История и автоматизации хранятся на вашем ПК. |
| `privPermH` | Permissions on iPhone | Разрешения на iPhone |
| `privPermP` | The app asks for camera access only to scan the pairing QR code, for local network access to find your PC, and for photos only when you choose files to send. | Приложение просит доступ к камере только для сканирования QR-кода подключения, к локальной сети — чтобы найти ПК, и к фото — только когда вы выбираете файлы для отправки. |
| `privDeleteH` | Deleting your data | Удаление данных |
| `privDeleteP` | Uninstall Nexus PC from your PC and delete the app from your iPhone. Data on your PC can be removed completely during uninstall. | Удалите Nexus PC с ПК и приложение с iPhone. Данные на ПК можно удалить полностью при удалении программы. |
| `privContactH` | Contact | Связь |
| `privContactP` | Questions about privacy: {CONTACT_EMAIL} | Вопросы о конфиденциальности: {CONTACT_EMAIL} |
| `privGithubLink` | GitHub's privacy statement | заявление о конфиденциальности GitHub |

Ссылка `privGithubLink` — `https://docs.github.com/site-policy/privacy-policies/github-general-privacy-statement` (единственная внешняя ссылка кроме репозитория; это переход, а не загрузка ресурса). `privPermP` исполнитель сверяет с фактическими `NS…UsageDescription` в `ios/` и удаляет пункты, которых нет. Если в релизной сборке будут функции аккаунта, текст неполон — дополнить до снятия баннера.

### 4.9 Страница «Лицензии сторонних компонентов»

Источник: `docs/design/windows.md` §7.3, `windows/ThirdParty/README.md`, `windows/ThirdParty/*/LICENSE`. Список должен совпадать с мастером установщика.

```
H1 Third-party licenses
Nexus PC includes these components. Their licenses and links to the source code:
┌────────────┬─────────┬──────────┬───────────────────────────────┐
│ Component  │ Version │ License  │ Source code and license       │
├────────────┼─────────┼──────────┼───────────────────────────────┤
│ OpenRGB    │ 1.1     │ GPL-2.0  │ Source code · License text    │
│ PawnIO     │ 2.2.0   │ GPL-2.0  │ Source code · License text    │
└────────────┴─────────┴──────────┴───────────────────────────────┘
<licGplNote>
```
На < 768 px — каждая строка карточкой (CSS для `<table>`, заголовки через `data-label`; `<th scope>` сохраняются). Версии брать из `windows/ThirdParty/README.md` при сборке, не вписывать вручную, если есть такая возможность.

| Ключ | en | ru |
|------|----|----|
| `licTitle` | Third-party licenses | Лицензии сторонних компонентов |
| `licIntro` | Nexus PC includes these components. Their licenses and links to the source code: | В Nexus PC входят эти компоненты. Их лицензии и ссылки на исходный код: |
| `licColComponent` | Component | Компонент |
| `licColVersion` | Version | Версия |
| `licColLicense` | License | Лицензия |
| `licColLinks` | Source code and license | Исходный код и лицензия |
| `licSource` | Source code | Исходный код |
| `licText` | License text | Текст лицензии |
| `licSourceA11y` | {COMPONENT} {VERSION} source code | Исходный код {COMPONENT} {VERSION} |
| `licTextA11y` | {COMPONENT} license text | Текст лицензии {COMPONENT} |
| `licGplNote` | The source code of the exact versions included in the installer is available on this site. | Исходный код точных версий, входящих в установщик, доступен на этом сайте. |

Ссылки: `{THIRD_PARTY_SOURCES_PATH}` — архивы исходников точных версий на сайте рядом с установщиком (`windows.md` §11); тексты лицензий — копии `LICENSE` из `windows/ThirdParty/` как статические `.txt` на сайте. Срок хранения исходников (GPL-2.0 §3) в текст не включён до решения владельца; исходники каждой опубликованной версии установщика не удалять.

### 4.10 404

| Ключ | en | ru |
|------|----|----|
| `notFoundTitle` | Page not found | Страница не найдена |
| `notFoundHome` | Go to the home page | На главную |

### 4.11 Тарифы (`#pricing`) — SITE-UX-2

Решение владельца 2026-12-01. Цель блока: честно показать, что входит бесплатно, что даёт Pro и сколько он стоит; купить на сайте нельзя.

**Размещение.** Сразу после `#features`, перед `#security`: пользователь сначала видит возможности, затем — что из них бесплатно. Пункт навигации `navPricing` между «Возможности» и «Безопасность» (шапка и меню ☰); на privacy/licenses — `../#pricing`.

**Цена.** Без переключателя «Месяц / Год» (нужен был бы JS или CSS-хак с радиокнопками — лишнее). Обе цены текстом: крупно `$3.99` + «/мес», ниже строка «или $29.99/год — выгода 37 %». Расчёт: 3.99×12 = 47.88; 29.99/47.88 = 0.626 → экономия 37 %. Цены одинаковы на EN и RU (в долларах); фактическая цена в App Store может отличаться по стране — сноска `prPriceNote`.

```
десктоп / планшет (≥ 768 px): две колонки равной ширины, равной высоты, gap 24 px
┌───────────────────────────┐  ┌───────────────────────────┐
│                           │  │ [ Recommended ]           │
│ H3 Free                   │  │ H3 Pro                    │
│ Everything you need to    │  │ For power users and       │
│ control your PC           │  │ setups with lighting      │
│                           │  │                           │
│ $0                        │  │ $3.99 /month              │
│ free forever              │  │ or $29.99/year — save 37% │
│                           │  │                           │
│ [ Download for Windows ]  │  │ [ Download for Windows ]  │
│  (вторичная кнопка)       │  │  (основная, градиент)     │
│                           │  │ Pro is purchased in the   │
│                           │  │ iPhone app once it's out. │
│ ─────────────             │  │ ─────────────             │
│ ✓ Power: on, off, sleep,  │  │ ✓ Everything in Free      │
│   restart                 │  │ ✓ App profiles            │
│ ✓ PC status               │  │ ✓ RGB lighting control    │
│ ✓ Launching apps          │  │   and lighting profiles   │
│ ✓ Keyboard                │  │ ✓ Automations             │
│ ✓ Mouse and touchpad      │  │ ✓ Monitoring history:     │
│ ✓ PC screen               │  │   1 hour and 24 hours     │
│ ✓ Monitoring, 10-minute   │  │ ✓ Unlimited file transfer │
│   history                 │  │ ✓ Screen video            │
│ ✓ File transfer (limited) │  │                           │
└───────────────────────────┘  └───────────────────────────┘
               prPriceNote (мелко, по центру под карточками)

мобильная (< 768 px): Free сверху, Pro снизу (порядок DOM = порядок чтения:
Free → Pro). Ширина 100 %, отступ между карточками 16 px.
```

Почему Free первой и на мобильном: порядок «от меньшего к большему» привычен и совпадает с порядком в DOM; Pro выделена меткой, рамкой и основной кнопкой, а не позицией.

**Состояния и стили**

| Элемент | Стиль / состояние |
|---------|-------------------|
| `PlanCard` Free | `bg.elevated`, рамка 1 px `border.subtle`, радиус 16 px, padding 24 px (32 px на ≥1024) |
| `PlanCard` Pro (`recommended`) | то же + рамка 2 px `accent.primary` и свечение `0 0 24px rgb(155 92 255 / .35)`; при `forced-colors` — рамка `Highlight`, без тени |
| Цена | `$0` / `$3.99` — 2.5rem/700, `text.primary`; «/мес» — 1rem `text.secondary`; годовая строка — 0.9375rem `text.secondary` |
| Кнопка Free | вторичная: прозрачный фон, рамка 1.5 px `accent.secondary`, текст `text.primary`; hover — фон `accent.secondary` 12 %; focus/active — как основная (§2.4) |
| Кнопка Pro | основная (как «Скачать» в герое, §2.4) |
| Обе кнопки | `<a href="{DOWNLOAD_PATH}" download>`, высота ≥ 44 px, ширина 100 % карточки; плейсхолдер не подставлен — сборка падает |
| Галочка | inline-SVG `aria-hidden`, цвет `state.success`, 20 px; смысл передаёт текст пункта и сам список, не цвет |
| Строка «Everything in Free» | вес 600 |
| `prProNote` | 0.875rem `text.secondary`, сразу под кнопкой Pro |
| Анимации | только общее появление карточек (§3); reduced motion — без них |

Нет «перечёркнутых» цен, таймеров, «осталось N мест» и прочих приёмов давления. Ограничение файлов во Free — без числа, пока лимит не закреплён в продукте (см. §7 №7).

**Тексты**

Названия сверены с приложением (`pro.feature.*.body`, `monitor.range.*`, `USER_GUIDE.md` §5). Маркетинговые заголовки приложения «RGB Sync» и «Automation Studio» на сайте не используются: обычному читателю понятнее «Управление RGB-подсветкой» и «Автоматизации» (так же раздел называется в приложении и в `fAutoTitle`). Расхождение — см. §7 №8.

| Ключ | en | ru | Где |
|------|----|----|-----|
| `navPricing` | Pricing | Тарифы | шапка, меню ☰ |
| `prTitle` | Free and Pro | Free и Pro | H2 |
| `prSubtitle` | Start free. Upgrade to Pro if you want more. | Начните бесплатно. Pro — если захочется большего. | под H2 |
| `prFreeName` | Free | Free | H3 |
| `prFreeTagline` | Everything you need to control your PC | Всё, чтобы управлять компьютером | подзаголовок |
| `prFreePrice` | $0 | $0 | цена |
| `prFreePriceNote` | Free, no time limit | Бесплатно и без ограничения по времени | под ценой |
| `prFreeCta` | Download for Windows | Скачать для Windows | кнопка |
| `prFreeCtaA11y` | Download Nexus PC for Windows — Free plan | Скачать Nexus PC для Windows — тариф Free | `aria-label` |
| `prFreeListLabel` | Included in Free | Входит в Free | `aria-label` списка |
| `prFreePower` | Power: turn on, shut down, sleep, restart | Питание: включение, выключение, сон, перезагрузка | пункт |
| `prFreeStatus` | PC status | Состояние ПК | пункт |
| `prFreeApps` | Launching apps | Запуск программ | пункт |
| `prFreeKeyboard` | Keyboard | Клавиатура | пункт |
| `prFreeTouchpad` | Mouse and touchpad | Мышь и тачпад | пункт |
| `prFreeScreen` | PC screen | Экран ПК | пункт |
| `prFreeMonitor` | Monitoring with 10-minute history | Мониторинг с историей за 10 минут | пункт |
| `prFreeFiles` | File transfer (with limits) | Передача файлов (с ограничениями) | пункт |
| `prBadge` | Recommended | Рекомендуем | `RecommendedBadge` |
| `prProName` | Pro | Pro | H3 |
| `prProTagline` | More control, lighting and automation | Больше управления, подсветка и автоматизации | подзаголовок |
| `prProPrice` | $3.99 | $3.99 | цена |
| `prProPer` | /month | /мес | рядом с ценой |
| `prProYearly` | or $29.99/year — save 37% | или $29.99/год — выгода 37 % | под ценой |
| `prProPriceA11y` | $3.99 per month, or $29.99 per year, which saves 37% | $3.99 в месяц или $29.99 в год, выгода 37 % | `aria-label`/скрытый текст блока цены (чтобы «/мес» не читалось как «слэш») |
| `prProCta` | Download for Windows | Скачать для Windows | кнопка |
| `prProCtaA11y` | Download Nexus PC for Windows. Pro is purchased later in the iPhone app | Скачать Nexus PC для Windows. Pro оформляется позже в приложении для iPhone | `aria-label` |
| `prProNote` | Pro will be available as a subscription in the iPhone app once it's released. It can't be bought on this site. | Pro можно будет оформить подпиской в приложении для iPhone, когда оно выйдет. На сайте Pro не продаётся. | под кнопкой Pro |
| `prProListLabel` | Included in Pro | Входит в Pro | `aria-label` списка |
| `prProAllFree` | Everything in Free | Всё из Free | пункт 1 |
| `prProProfiles` | App profiles — open several apps with one tap | Профили программ — несколько программ одним касанием | пункт |
| `prProRgb` | RGB lighting control and lighting profiles | Управление RGB-подсветкой и профили подсветки | пункт |
| `prProAuto` | Automations — your PC does things on schedule | Автоматизации — ПК сам выполняет действия по расписанию | пункт |
| `prProMonitor` | Monitoring history for 1 hour and 24 hours | История мониторинга за 1 час и 24 часа | пункт |
| `prProFiles` | Unlimited file transfer | Передача файлов без ограничений | пункт |
| `prProVideo` | Smooth video of the PC screen | Плавное видео экрана ПК | пункт |
| `prPriceNote` | Prices in US dollars. The final price in the App Store may differ by country and include taxes. Subscriptions renew automatically until you cancel them in Apple settings. | Цены в долларах США. Итоговая цена в App Store может отличаться в зависимости от страны и включать налоги. Подписка продлевается автоматически, пока вы не отмените её в настройках Apple. | под карточками |

**Доступность блока**
- `<section id="pricing" aria-labelledby="pricing-title">`; карточки — `<ul>` из двух `<li>`, каждая `<article aria-labelledby="plan-free|plan-pro">` с H3.
- Метка «Рекомендуем» — видимый текст внутри `<article>` перед H3 (читается как текст, не только цвет/рамка); выделение Pro не только цветом: метка + толщина рамки.
- Списки «что входит» — `<ul aria-label="prFreeListLabel|prProListLabel">`; галочки `aria-hidden="true"`; в forced-colors остаются видимы (`currentColor`).
- Цена: визуальная разметка `$3.99<span>/мес</span>` + `prProPriceA11y` как `visually-hidden` текст, визуальные части — `aria-hidden`.
- Две кнопки с одинаковым видимым текстом различаются `aria-label` (`prFreeCtaA11y`, `prProCtaA11y`), WCAG 2.4.4/2.5.3: `aria-label` начинается с видимого текста.
- Контраст: `text.secondary` #9696AA на `bg.elevated` #16161E ≈ 6.4:1; `state.success` галочка на `bg.elevated` > 3:1 (нетекстовый элемент, 1.4.11); метка `text.onAccent` на градиенте — проверить на обоих концах (≥ 4.5:1 для 14 px/600).
- Карточки без фиксированной высоты; 320 px и 200 % — без обрезки; длинные RU-строки переносятся.
- Порядок фокуса: кнопка Free → кнопка Pro.

---

## 5. Доступность

- Контраст: текст ≥ 4.5:1, крупный текст и границы элементов ≥ 3:1 (WCAG 2.2 AA); пары — только из таблицы foundations §2. Неоновые пятна не снижают контраст текста ниже AA.
- Семантика: один `<h1>` на страницу, `h2`/`h3` без пропусков; `<header>`, `<nav aria-label>`, `<main id="content">`, `<footer>`; карточки — `<ul>`/`<li>`; шаги — `<ol>`; требования — `<dl>` или `<table>` с `<th scope="row">`.
- Клавиатура: первый фокус — «Перейти к содержимому»; порядок фокуса = визуальный (логотип → меню → язык → «Скачать» → «Копировать» → «Как проверить» → разделы → подвал); видимый фокус `:focus-visible` (кольцо 2 px `--accent-secondary`, отступ 2 px); `outline` без замены не убирать; `<details>` — Enter/Space; Esc закрывает меню.
- Области касания ≥ 44×44 px: кнопки, пункты меню, ссылки языка, `summary`, ссылки подвала (за счёт padding).
- `alt`: логотип-ссылка — `logoAlt`; декоративные SVG — `aria-hidden="true"` и `focusable="false"`; скриншоты (если будут) — описание содержимого.
- Кнопка «Скачать» — `<a>` с `aria-label` = `downloadButtonA11y`; «Копировать» — `<button>` с `aria-label` = `copyA11y`; хеш — `<code>` с `aria-labelledby` на `sha256Label`.
- Live-регион (`aria-live="polite"`) для `copied`/`copyFailed`.
- Масштаб 200 % и ширина 320 CSS px — без горизонтальной прокрутки и обрезки (WCAG 1.4.4, 1.4.10); межстрочный/межбуквенный интервал по 1.4.12 не ломает вёрстку.
- `prefers-reduced-motion`, `forced-colors: active`; сайт всегда тёмный (`color-scheme: dark`).
- Сайт работает без JavaScript: JS только для «Копировать», раскрытия FAQ по якорю, сохранения якоря при смене языка, закрытия меню.

Приватность и безопасность страницы: никаких внешних загрузок (DevTools → Network: все запросы к своему домену); без cookie и `localStorage`; `<meta http-equiv="Content-Security-Policy" content="default-src 'self'; img-src 'self' data:; style-src 'self'; script-src 'self'; object-src 'none'; base-uri 'self'; form-action 'none'">`; `<meta name="referrer" content="no-referrer">`; без inline-скриптов и inline-стилей.

Источники: WCAG 2.2 — https://www.w3.org/TR/WCAG22/ ; Apple HIG, Accessibility — https://developer.apple.com/design/human-interface-guidelines/accessibility ; правила использования бейджа App Store — https://developer.apple.com/app-store/marketing/guidelines/ .

---

## 6. ЗАДАНИЯ

ЗАДАНИЕ SITE-1: статический сайт Nexus PC EN/RU
Исполнитель: web-developer
Файлы: site/** (новые), docs/SITE.md
Контекст/решения владельца: docs/design/site.md §1; GitHub Pages, относительные ссылки; установщик на сайте; без аккаунтов, оплаты, Pro, цен; iPhone — «Скоро в App Store» без ссылок на сайдлоад; пункты [по умолчанию] — §7 (до подтверждения владельца реализуются как описано).
Сделать: по docs/design/site.md §2–5: главная EN (/) и RU (/ru/) — герой с DownloadCard и ComingSoonBadge, возможности, безопасность, «Как начать», требования, FAQ; страницы privacy и licenses на обоих языках; 404; переключатель языка с сохранением якоря; логотип SVG и favicon из NexusPC.ico; подстановка плейсхолдеров скриптом сборки: обязательные — сборка падает, если остались; пустой {CONTACT_EMAIL} скрывает блок «Связь».
Не трогать: ios/**, windows/**, docs/design/**.
Критерии приёмки: все тексты §4 на своих местах в EN и RU, без собственных добавлений функций; ни одного внешнего запроса (шрифты, CDN, аналитика); CSP из §5; работает без JS; 320 px и 200 % без горизонтальной прокрутки; контраст AA; навигация с клавиатуры с видимым фокусом; области касания ≥ 44 px; `lang`/`hreflang` верны; баннер «Черновик» на privacy.
Тесты: проверка ссылок и плейсхолдеров в CI; axe/Lighthouse Accessibility без ошибок (локально).
Зависит от: SITE-UX-1; для публикации faqUninstall — мастер установки с записью в «Параметры → Приложения» (windows.md §8).

ЗАДАНИЕ SITE-2: блок тарифов Free / Pro на сайте
Исполнитель: web-developer
Файлы: site/** (главная EN и RU, стили, i18n, навигация), docs/SITE.md
Контекст/решения владельца: docs/design/site.md §4.11 (решение 2026-12-01): две карточки, Pro $3.99/мес или $29.99/год, Free $0, обе кнопки — скачивание установщика, оплаты на сайте нет; без JS-переключателя цены.
Сделать: раздел #pricing между #features и #security по §4.11 (PlanCard ×2, RecommendedBadge, списки с галочками, prPriceNote); пункт navPricing в шапке, меню ☰ и ссылки ../#pricing на privacy/licenses; заменить featuresNote (§4.3, со ссылкой на #pricing) и faqFreeA (§4.7); EN и RU.
Не трогать: ios/**, windows/**, docs/design/**; остальные разделы сайта.
Критерии приёмки: тексты pr* и изменённые featuresNote/faqFreeA дословно из спецификации в EN и RU; ≥768 px карточки рядом равной высоты, <768 px Free над Pro; кнопки — <a href="{DOWNLOAD_PATH}" download> с разными aria-label; метка «Рекомендуем» — видимый текст; галочки aria-hidden, пункты — текстом в <ul aria-label>; цена Pro озвучивается prProPriceA11y; ни одного inline-скрипта/стиля, CSP §5 без изменений, работает без JS; 320 px и 200 % без горизонтальной прокрутки; контраст AA; forced-colors — рамка Pro видна; нет ссылок на оплату/вход и обещаний дат.
Тесты: проверка ссылок и плейсхолдеров в CI; axe/Lighthouse Accessibility без ошибок (локально) для / и /ru/.
Зависит от: SITE-1; SITE-UX-2.

---

## 7. Решения [по умолчанию] — ждут подтверждения владельца

| № | Вопрос | По умолчанию в спецификации |
|---|--------|------------------------------|
| 1 | Политика конфиденциальности (`PRIVACY_POLICY_DRAFT.md` нет) | черновик §4.8 с баннером «Черновик» |
| 2 | «Бесплатно ли?» | закрыт решением 2026-12-01: Free + Pro, `faqFreeA` переписан (§4.7) |
| 3 | «Как удалить?» | включён: «Параметры → Приложения»; появится с новым мастером установки |
| 4 | Почта для связи | плейсхолдер `{CONTACT_EMAIL}`; пусто → блок скрыт |
| 5 | Шаг 3 «Сопряжение по QR» до App Store | оставлен с пометкой «скоро» (`step3Note`) |
| 6 | Срок хранения исходников GPL на сайте | в текст не включён; исходники каждой версии не удалять |
| 7 | Конкретный лимит передачи файлов во Free | без числа: «с ограничениями»; число добавить, когда лимит закреплён в продукте и в `pro.feature.files.*` |
| 8 | Названия Pro-функций: в приложении `pro.feature.rgb.title` = «RGB Sync», `automations.title` = «Automation Studio»; заголовков для профилей и видео экрана в каталоге нет | на сайте простые названия («Управление RGB-подсветкой», «Автоматизации», «Профили программ», «Видео экрана»); рекомендуется привести заголовки приложения к ним же (отдельное задание ios-developer после решения владельца) |
| 9 | Цена в рублях на RU-странице | только доллары + `prPriceNote` про цену по стране в App Store |
