# Nexus PC — Архитектура

Статус документа: **v0.1, этап P0**. Код пока не написан; здесь зафиксированы решения, на которые будут опираться все следующие этапы. Изменение любого решения из раздела «Ключевые решения» — через обновление этого файла.

---

## 1. Обзор системы

```
┌──────────────────────── iPhone ────────────────────────┐
│  NexusPC.app (SwiftUI)                                 │
│   ├─ Views / ViewModels (Observation)                  │
│   ├─ NexusKit (общий Swift-пакет: протокол, сеть,      │
│   │            модели, Keychain, кэш App Group)        │
│   ├─ App Intents (Siri / Shortcuts)                    │
│   ├─ Widget Extension (WidgetKit, интерактивные)       │
│   └─ Live Activities (ActivityKit)                     │
└───────────────┬────────────────────────────────────────┘
                │  WSS (TLS 1.3, pinned cert) + HTTPS (файлы)
                │  WebRTC (экран)  — LAN / VPN / Relay
┌───────────────▼──────────────── Windows PC ────────────┐
│  Nexus.Agent  (Windows Service, Session 0)             │
│   ├─ API: WebSocket + HTTPS (Kestrel)                  │
│   ├─ Auth/Pairing, Permissions, Command Validator      │
│   ├─ Nexus.Monitoring, Nexus.Automation,               │
│   │  Nexus.Sync (файлы), History                       │
│   └─ IPC-сервер: Named Pipe (ACL: только SID польз.)   │
│                │                                       │
│  Nexus.Tray  (приложение в сеансе пользователя)        │
│   ├─ Запуск/закрытие приложений, LockWorkStation       │
│   ├─ Буфер обмена, ввод (SendInput), громкость         │
│   ├─ Nexus.Remote (захват экрана + WebRTC)             │
│   └─ UI: трей, подтверждения, QR для сопряжения        │
│                                                        │
│  Nexus.RGB → адаптеры (OpenRGB SDK, Dynamic Lighting)  │
└────────────────────────────────────────────────────────┘
                │ (только исходящие соединения)
┌───────────────▼──── Облако (позже, P3/P11) ────────────┐
│  [D11: не используется при нулевом бюджете;           │
│   заменяется ntfy + Ollama на ПК]                  │
│  Nexus.Gateway — регистрация устройств, APNs-пуши,     │
│                  heartbeat-наблюдатель                 │
│  Nexus.Relay   — пересылка E2E-зашифрованных кадров    │
│  Nexus.AI      — прокси к AI-провайдеру (ключи на сервере)│
└────────────────────────────────────────────────────────┘
```

## 2. Ключевые решения

| # | Решение | Обоснование |
|---|---------|-------------|
| D1 | **Служба + приложение в сеансе пользователя.** Agent работает в Session 0 и *никогда* не запускает GUI-процессы сам. Всё, что касается рабочего стола, выполняет Tray по запросу через Named Pipe. | Session 0 isolation: процессы службы не видят рабочий стол пользователя. `CreateProcessAsUser` из службы — источник уязвимостей и ошибок с токенами. |
| D2 | **Белый список команд.** Протокол содержит только типизированные команды (`power.shutdown`, `apps.launch{appId}`…). Нет команды «выполнить строку». Приложения запускаются только по `appId` из реестра, который пользователь подтвердил на ПК. | Требование безопасности; та же модель используется AI и автоматизациями. |
| D3 | **Один протокол для всех клиентов.** JSON-сообщения в конверте с версией поверх WebSocket; JSON Schema в `shared/schemas` — единственный источник правды; обе стороны прогоняют одинаковые фикстуры (`shared/protocol/fixtures`). | Swift и C# не делят код; контракт-тесты ловят расхождения. |
| D4 | **Сопряжение по QR + взаимная аутентификация ключами.** TLS-сертификат агента закрепляется (pinning) при сопряжении; iPhone хранит ключ P-256 в Secure Enclave и подписывает challenge. Паролей нет. | Самоподписанный сертификат в LAN без CA; Secure Enclave поддерживает только P-256. |
| D5 | **Удалённый доступ без открытых портов.** Этап 1: только LAN — агент принимает подключения лишь на loopback и частные адреса (10/8, 172.16/12, 192.168/16); пользовательский VPN (Tailscale) убран решением владельца. Этап 2: Nexus.Relay — агент держит *исходящее* соединение, кадры зашифрованы end-to-end (relay их не читает). UPnP/проброс портов запрещены. | Требование SECURITY и Guideline 4.2.7: доступ только в локальной сети. |
| D6 | **Multi-PC в модели данных с первого дня.** Каждая сущность (профиль, история, настройки, разрешения) привязана к `pcId`. UI переключения — P8. | Дешево сейчас, дорого переделывать потом. |
| D7 | **Автоматизации исполняются на ПК** (Nexus.Automation), а не на iPhone. iPhone — редактор и получатель уведомлений. | iOS не даёт приложению работать постоянно в фоне; триггеры «ПК включился», «запущена игра», «высокая температура» возникают на ПК. |
| D8 | **AI только планирует, исполняет Agent.** AI возвращает план из шагов каталога команд (D2); план валидируется детерминированным кодом и показывается пользователю. Провайдер подключается через интерфейс `IAIProvider`/`AIProvider`. | Защита от prompt injection и «галлюцинированных» команд. |
| D9 | **Недоступные датчики = `null` + причина.** Никаких подставных значений. | Требование ТЗ. |
| D11 | **Бюджет пересмотрен (2026-11-22).** Прежнее правило «нулевой бюджет» (без Apple Developer Program, без своего сервера) отменено решением владельца: продукт коммерческий, нужны аккаунты, сервер прав и платежи (D13). Минимум платных сервисов сохраняется как принцип; удалённого доступа нет (только домашняя сеть); пуши — ntfy или Telegram-бот; AI — Ollama на ПК; Wake-on-LAN — роутер или unicast. | Решение владельца. |
| D13 | **Аккаунты и права (entitlements) — третья независимая система.** Доступ к ПК даёт только QR-сопряжение и ключ устройства (D4); аккаунт сам по себе доступа к ПК не даёт. Права Pro выдаёт сервер — единственный источник истины — коротким подписанным токеном, привязанным к `pcId`; агент проверяет подпись закреплённым ключом и сам отказывает в Pro-командах (`plan.required`). Free работает без сервера и без интернета. Подробно — `docs/COMMERCIAL_PLAN.md`, раздел 0. | Решения владельца 2026-11-22; локальный флаг `isPro` недопустим. |
| D12 | **Без Mac.** iOS-приложение собирается на macOS-раннерах GitHub Actions (`xcodebuild`, без подписи), устанавливается на iPhone с Windows через Sideloadly с бесплатным Apple ID (переустановка каждые 7 дней). Вся логика iOS, которую можно, выносится в Swift Package `NexusKit` и тестируется в CI через `swift test`. | У владельца нет Mac. |
| D10 | **Минимум зависимостей.** Добавление каждой внешней библиотеки — отдельное решение с проверкой лицензии и совместимости, фиксируется в разделе 9. | Требование ТЗ. |

## 3. Платформы и версии (предлагаемые)

| Компонент | Выбор | Примечание |
|-----------|-------|------------|
| iOS | Swift 6, SwiftUI, **iOS 17+** | iOS 17 — интерактивные виджеты, Observation, App Intents в виджетах. |
| Windows | **.NET 10 (LTS)**, C# | Windows 10 22H2+ / Windows 11. `Microsoft.Extensions.Hosting.WindowsServices`. |
| Tray UI | WinForms/WPF трей (решение в P1) | WinUI 3 тяжелее в упаковке; для трея и окна подтверждений достаточно WPF. |
| Хранилище ПК | SQLite (`Microsoft.Data.Sqlite`) | История, реестр устройств, автоматизации. |
| Хранилище iOS | SwiftData или SQLite; Keychain для секретов; App Group для кэша виджетов | |

## 4. Компоненты Windows

| Проект | Тип | Ответственность |
|--------|-----|-----------------|
| `Nexus.Core` | библиотека (кроссплатформенная) | Модели протокола, каталог команд, разрешения, валидатор команд, политика подтверждений. Без Windows-API → тестируется на любой ОС. |
| `Nexus.Agent` | Windows Service | Kestrel (WSS/HTTPS), сопряжение, сессии, маршрутизация команд, power control (`InitiateShutdownW`, `SetSuspendState`), IPC-сервер, Bonjour/mDNS-анонс. |
| `Nexus.Tray` | WinExe, автозапуск в сеансе пользователя | Запуск/закрытие приложений из реестра, `LockWorkStation`, буфер обмена, `SendInput`, Core Audio, захват экрана, окна подтверждения. |
| `Nexus.Monitoring` | библиотека | `IMetricsSource`: Windows — GetSystemTimes, GlobalMemoryStatusEx, NVML (NVIDIA); везде — диски и сеть. `MetricsSampler`: 2 с, история 10 мин / 24 ч. Температура и частота CPU — LibreHardwareMonitorLib (разрешено владельцем 2026-11-17), через драйвер PawnIO. |
| `Nexus.Remote` | библиотека (в Tray) | Захват (Windows.Graphics.Capture / DXGI Desktop Duplication), кодирование, WebRTC, ввод. |
| `Nexus.RGB` | библиотека | `IRgbAdapter`; первые адаптеры — OpenRGB SDK и Windows Dynamic Lighting. |
| `Nexus.Automation` | библиотека (в Agent) | Движок «Триггер → Условие → Действие», планировщик. |
| `Nexus.Sync` | библиотека | Передача файлов (чанки, докачка, SHA-256), песочница папок; буфер обмена (через Tray). |
| ~~`Nexus.Notifications`~~ | — | Удалён (2026-11-18) вместе с уведомлениями ntfy. |
| `Nexus.Windows` | библиотека (Windows interop) | Питание (`WindowsPowerController`), проверка процесса на другом конце канала, сеансы. Общая для Agent и Tray. |
| `Nexus.DevClient` | консоль (кроссплатформенно) | Тестовый клиент вместо iPhone до P2: сопряжение, вход, отправка команд. Эталон поведения для `NexusKit`. |
| `Nexus.Tests` | xUnit | Юнит, контракт-тесты по фикстурам `shared/`, интеграционные тесты Agent ↔ DevClient. |

### 4.0 Как устроен Nexus.Agent (P1b)
- Цель сборки — `net10.0`: сетевой слой, сопряжение и проверка команд работают и тестируются на любой ОС. Windows-части (`WindowsPowerController`, хранилище сертификатов, ACL папки и канала) помечены `[SupportedOSPlatform("windows")]`, анализатор CA1416 следит за проверками. На других ОС питание честно отвечает `power.unsupported`. Рабочая платформа — только Windows.
- `Server/` — `ConnectionSession` (одно WebSocket-соединение, вход, лимиты), `CommandDispatcher` (проверка через `CommandValidator` → обработчик → аудит).
- `Admin/` — `AdminService` (логика) и `AdminPipeServer`/`AdminClient` (локальный канал). Команды `Nexus.Agent pair|devices|status` — тот же exe в роли клиента канала.
- `Storage/` — `config.json` (`pcId`, порт, отпечаток), `devices.json`: запись через временный файл и переименование. Журналы `audit.log` (действия) и `audit.requests.log` (отказы, просмотр состояния, неудачный вход): дозапись строк, ротация с одним прежним файлом `.1`, повторы — сводками; `audit.log.reserve` — заранее занятое место на случай полного диска.

### 4.1 IPC Agent ↔ Tray (реализовано в P1c)
- Именованный канал `NexusPC.Session`; ACL: SYSTEM, создатель, INTERACTIVE и Administrators — чтение/запись, NETWORK — запрет. Один трей на сеанс Windows; команды идут трею сеанса физической консоли (`WTSGetActiveConsoleSessionId`).
- Взаимная проверка по пути исполняемого файла (`GetNamedPipeClientProcessId` / `GetNamedPipeServerProcessId` → `QueryFullProcessImageName`). Проверка цифровой подписи — когда появятся подписанные сборки (P11).
- Протокол канала — `JsonLineChannel` (Nexus.Core): запросы и ответы в обе стороны, одна JSON-строка на сообщение; операции — `SessionOps`. Служба уже проверила телефон, разрешения и схему; трей повторно сверяет id со своим списком.
- Если трей не запущен, команды сеанса отвечают `session.unavailable` — без попытки запустить GUI из службы.
- Логика трея (`UserAppStore`, `TrayCommandHandler` за интерфейсом `IDesktop`) лежит в Nexus.Core и тестируется на любой ОС; в `Nexus.Tray` — только окна WinForms и вызовы Windows.

## 5. Протокол (кратко; подробно — `shared/protocol/`, `docs/API.md`)

```json
{ "v": 1, "id": "uuid", "type": "apps.launch", "ts": "2026-11-14T10:00:00Z",
  "pcId": "uuid", "payload": { "appId": "steam" } }
```
- Типы: `request` / `response` / `event`; ответы связаны по `id`.
- Классы риска команд: `read` (метрики), `normal` (запуск приложений), `critical` (выключение, перезагрузка, удалённый экран, буфер обмена) — для `critical` нужен явный флаг подтверждения, а для части — подтверждение на самом ПК.
- Транспорт: WSS для команд/событий, HTTPS для файлов (докачка через Range), WebRTC для экрана (сигнализация через WSS).
- Версионирование: поле `v`; агент объявляет поддерживаемые возможности в `hello` (`capabilities`), клиент скрывает недоступные функции.

## 6. iOS-приложение

```
ios/NexusPC/
  App/            — точка входа, навигация, DI
  Views/          — экраны (10 разделов) + DesignSystem/
  ViewModels/     — @Observable модели экранов
  Services/       — PCService, ProfilesService, MonitoringService…
  Models/         — доменные модели
  Networking/     — NexusClient (URLSessionWebSocketTask), TLS pinning, reconnect
  Siri/           — AppIntents, AppShortcutsProvider
  Widgets/        — WidgetKit extension
  LiveActivities/ — ActivityAttributes + UI для Dynamic Island
```
- Сетевой слой и модели — в Swift Package `NexusKit`, чтобы его использовали app, widget и intents.
- Виджеты/Siri не держат постоянное соединение: открывают короткое соединение, выполняют одну команду, пишут результат в кэш App Group.

## 7. Дизайн-система (iOS)
Токены: цвета (`bg.base #07070B`, `bg.elevated` графит, `accent.violet`, `accent.cyan`, градиент RGB), типографика (SF Pro / SF Mono для цифр), радиусы, glow-тени. Компоненты: `GlassCard`, `NeonButton`, `PowerButton`, `MetricGauge`, `SparklineChart` (Swift Charts), `StatusPill`, `ProfileTile`, `SectionHeader`. Уважение `Reduce Motion`, `Reduce Transparency`, Dynamic Type, VoiceOver.

## 8. Технические ограничения (обнаружены на P0)

1. **Wake-on-LAN с iPhone.** Широковещательные UDP-пакеты в iOS требуют entitlement `com.apple.developer.networking.multicast`, которое выдаёт Apple по заявке. Из интернета WoL невозможен без устройства в той же сети. Решение: (а) заявка на entitlement для LAN; (б) «Wake proxy» — любое всегда включённое устройство в LAN (второй ПК с Agent, Raspberry Pi, роутер с WoL) получает команду через Relay/VPN и шлёт magic packet. Также нужна поддержка WoL в BIOS/сетевой карте; по Wi-Fi WoL обычно не работает.
2. **Фоновая работа iOS.** Приложение не может держать соединение в фоне. Уведомления «ПК выключился», Smart Alerts при закрытом приложении и удалённые обновления Live Activities требуют **APNs через сервер** (Nexus.Gateway). До его появления — только локальные уведомления при активном приложении.
3. **Виджеты.** Обновление по бюджету системы (не реальное время); кнопки работают через App Intents с ограниченным временем выполнения.
4. **Live Activities** — до 8 часов активного состояния, частота push-обновлений ограничена системой.
5. **LibreHardwareMonitor** требует прав администратора и драйвера ядра. Старый драйвер WinRing0 помечается Microsoft Defender как уязвимый; новые версии LHM переходят на PawnIO. Нужна проверка актуальной версии перед подключением; без неё температуры CPU будут «недоступны».
6. **Безопасный рабочий стол** (UAC, экран входа, Ctrl+Alt+Del) недоступен для захвата и `SendInput` из обычного процесса — удалённый экран это честно покажет.
7. **WebRTC** на Windows/.NET не имеет «официального» SDK: кандидаты — SIPSorcery (BSD-3, чистый C#) + аппаратное H.264 через Media Foundation, либо нативный libwebrtc. На iOS — сборка Google WebRTC. Решение — после технического спайка на P5.
8. **Среда разработки.** Облачный контейнер (Linux, .NET 10 SDK установлен) собирает и тестирует `Nexus.Core`, протокол и схемы. Windows-специфичный код здесь только компилируется (`net10.0-windows`), запускается — на ПК владельца. iOS собирается только в GitHub Actions (D12).
9. **Бесплатный Apple ID (D11).** Нет: APNs, App Groups, multicast entitlement, TestFlight. Лимиты: приложение живёт 7 дней, 3 приложения на устройство, 10 App ID в неделю (основное приложение + расширения виджета считаются отдельно). Виджет без App Groups сам запрашивает данные у ПК. Возможности, требующие платного аккаунта, проектируются как отключаемые.
10. **GitHub Actions.** Для публичного репозитория минуты бесплатны без ограничений; для приватного — 2000 мин/мес, минута macOS считается за 10 (≈ 200 мин macOS ≈ 20–30 сборок).
11. **Сопряжение без QR и без поиска в сети (P1b).** Ссылка печатается в консоли; QR — с Nexus.Tray (P1c), Bonjour-анонс `_nexuspc._tcp` — к P2 (через `DnsServiceRegister` Windows, без библиотек).
12. **Смена IP** не требует перезапуска: агент слушает все IPv4-адреса и фильтрует подключения по локальному адресу; адреса в ссылке сопряжения вычисляются в момент её создания.

## 9. Реестр внешних зависимостей
Добавлены:

| Зависимость | Версия | Где | Лицензия | Зачем |
|-------------|--------|-----|----------|-------|
| Microsoft.AspNetCore.App (часть .NET, не пакет) | 10.0 | Agent | MIT | Kestrel, WebSocket |
| Microsoft.Extensions.Hosting.WindowsServices | 10.0.15 | Agent | MIT | Работа как служба Windows |
| xunit, xunit.runner.visualstudio, Microsoft.NET.Test.Sdk | 2.9.3 / 3.1.4 / 17.14.1 | Tests | Apache-2.0 / MIT | Тесты |

Только для сборки/проверки (не попадают в приложение): XcodeGen (MIT) — генерирует Xcode-проект на macOS-раннере CI;  `zxing-cpp` и `pillow` (Python, Apache-2.0 / MIT-CMU) — независимый декодер QR в `tools/check_qr.py` и CI. QR-кодировщик написан свой (`Nexus.Core.Pairing.QrCode`), без зависимостей — по решению владельца.

Кандидаты (не добавлены, требуют проверки и одобрения):

| Зависимость | Где | Лицензия | Этап |
|-------------|-----|----------|------|
| Microsoft.Data.Sqlite | Agent | MIT | P6 (история; на P1b хватило JSON-файлов) |

| LibreHardwareMonitorLib | Monitoring | MPL-2.0 | P4 |
| NVML (через P/Invoke, без пакета) | Monitoring | NVIDIA EULA (DLL с драйвером) | P4 |
| SIPSorcery / libwebrtc | Remote | BSD-3 / BSD | P5 (спайк) |
| WebRTC (iOS) | iOS | BSD | P5 (спайк) |
| ~~ntfy~~ | — | убран 2026-11-18 | — |
| Ollama (HTTP API на localhost, без пакета) | AI | MIT | P9 |
| OpenRGB SDK (сетевой протокол, без пакета) | RGB | своя реализация протокола (версия 0) в `Nexus.RGB`; OpenRGB 1.1 (GPL-2) — отдельная программа без изменений, входит в установщик, запускается службой как SDK-сервер на 127.0.0.1 (`windows/ThirdParty/README.md`). Пакет openrgb-python скачан только в облачную песочницу как справочник по формату пакетов, в проект не входит | P10 |
| PawnIO setup 2.2.0 (подписанный установщик драйвера, без изменений) | Setup | GPL-2.0; «can be redistributed unmodified» | доводка |
| LibreHardwareMonitorLib 0.9.6 (NuGet) и его зависимости: HidSharp, DiskInfoToolkit, RAMSPDToolkit-NDD, BlackSharp.Core, System.Management, System.IO.Ports, Mono.Posix.NETStandard, System.CodeDom, System.IO.FileSystem.AccessControl | Температура и частота CPU в `Nexus.Monitoring` (включена только часть CPU) | MPL-2.0 (LHM); зависимости — MIT/Apache-2.0/MPL. Датчики процессора читает через драйвер PawnIO (ставит OpenRGB или pawnio.eu), а не через WinRing0 | P4, разрешено владельцем 2026-11-17 |
