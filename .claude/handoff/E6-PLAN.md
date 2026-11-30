# План после E5 (итог E5-5, code-architect) — УТВЕРЖДЁН владельцем 2026-11-25

E5 завершён: E5-0 (21dfec8, QA ПРИНЯТО, аудит без замечаний), E5-1…E5-4 + E5-3a (docs/design/**, QA ПРИНЯТО). Все экраны реализуемы на протоколе v1 + аддитивные поля E1; блокирующих изменений протокола нет.
Проверено главной сессией: агент отвечает `confirm.required` (windows/Nexus.Core/Protocol/ErrorCodes.cs:16) → `auth.confirmationRequired` в docs/API.md:364 — опечатка, правится в W-ACC (п.5).

Порядок (один агент записи): W-ACC → QA → security-auditor → W-TRAY → QA → E6-DS → QA → E6-NAV → QA → E6-SCREENS → QA → E6-ACC-1 → QA → E6-ACC-2 → QA → security-auditor → E6-ACC-3 → QA → W-SETUP (после решения LICENSE) → QA.

```
ЗАДАНИЕ W-ACC: окно «Аккаунт» трея — опрос только при открытом окне, ProblemElevationFailed, общий путь лога, дедупликация аудита
Исполнитель: windows-developer
Файлы: windows/Nexus.Tray/AccountForm.cs, ElevatedAccount.cs, TrayContext.cs (только путь лога), TrayText.cs, Strings.resx, Strings.ru.resx; windows/Nexus.Core/Account/AccountLoginModel.cs, ElevatedAccountCommand; windows/Nexus.Agent/Hosting/AgentHost.cs (колбэк onAccessDenied), windows/Nexus.Agent/Account/RefreshTokenStore.cs (только если нужно для дедупликации); docs/API.md (новый раздел «Коды канала администратора и трея»; исправить опечатку auth.confirmationRequired → confirm.required в строке ~364); windows/Nexus.Tests/** (новые тесты)
Сделать:
1. AccountController (AccountForm.cs:6-20): опрос login.status запускать при открытии окна «Аккаунт» и останавливать при закрытии. При повторном открытии сразу один раз запросить статус. Комментарий в начале файла привести в соответствие. Фоновой задачи не добавлять.
2. Добавить AccountProblem.ElevationFailed и строку ProblemElevationFailed в EN и RU: «Не удалось запустить шаг с правами администратора». Использовать для ошибок запуска повышенного процесса: Win32Exception с кодом не 1223 (ElevatedAccount.cs:47-56), Process.Start вернул null, exe не найден. Для этого завести отдельный код выхода, например ExitCodeOfError("elevation") в ElevatedAccountCommand. Код "failed" по-прежнему означает отказ службы (ProblemFailed). Отказ UAC (1223) — по-прежнему null и «Отменено».
3. Путь к tray.log задавать в одном месте: TrayLog.DefaultPath или общая константа. Убрать дубль в ElevatedAccount.cs:52 и TrayContext.cs:33/:75.
4. Аудит "account.file"/"account.accessDenied" (AgentHost.cs:295): записывать один раз на процесс службы, а после успешного Load сбрасывать флаг, чтобы новая проблема записалась снова. Удаление по handle не делать.
5. docs/API.md: добавить раздел «Коды канала администратора и трея (не WebSocket)» с кодом admin.required и смыслом остальных кодов этого канала; исправить опечатку auth.confirmationRequired → confirm.required. Протокол WebSocket не менять.
Не трогать: формат account.dat, DPAPI, ACL; протокол v1; решения «userCode — обычное окно Аккаунт, повышенный процесс без UI», «отвязка локальная», «почту не показывать»; текст «Отменено»; DevicesForm.cs и RunAdminCommand (они в W-TRAY).
Критерии приёмки: при закрытом окне запросы login.status не идут (тест модели или контроллера с фейковым таймером); ElevationFailed отличается от Failed и от AdminDeclined; путь лога задан в одном месте; повторный Load с отказом в доступе даёт одну запись аудита; userCode и токены не логируются; dotnet test windows/Nexus.slnx -c Release зелёный.
Тесты: теория «код выхода → AccountProblem» (null, "failed", "elevation"); тест дедупликации аудита accessDenied; тест старта и остановки опроса; полный набор.
Зависит от: нет
```

```
ЗАДАНИЕ W-TRAY: меню трея, окна, Настройки, локализация EN/RU, обработка UAC
Исполнитель: windows-developer
Файлы: windows/Nexus.Tray/TrayContext.cs, TrayText.cs, Strings.resx, Strings.ru.resx, PairingForm.cs, DevicesForm.cs, AppsForm.cs, Program.cs, Theme.cs, ScreenVideo.cs, ShellLinks.cs, WindowsDesktop.cs, AgentConnection.cs (только пользовательские строки), SettingsForm.cs (новый); windows/Nexus.Tests/**
Сделать:
1. Сделать по docs/design/windows.md (меню, окна, Настройки) и черновику W-TRAY оттуда же.
2. Все пользовательские строки трея вынести в Strings.resx (EN, основной) и Strings.ru.resx. Язык — по языку интерфейса Windows, для неподдерживаемого — EN. Тексты логов остаются на английском.
3. DevicesForm.cs:139: вместо общего catch(Win32Exception) — `when (ElevatedAccountCommand.IsUacDeclined(ex.NativeErrorCode))` → «Отменено». Любой другой Win32Exception → строка ProblemElevationFailed (добавлена в W-ACC) и запись в лог только NativeErrorCode.
4. TrayContext.cs:229-232 RunAdminCommand: отказ UAC показывать уведомлением «Отменено», прочие Win32Exception — ProblemElevationFailed плюс NativeErrorCode в лог. Без аргументов в логе.
5. Строку «Проверить обновления» не реализовывать, пока владелец не решит (windows.md:343).
Не трогать: протокол v1, admin-пайп, логику аккаунта из W-ACC, Nexus.Agent.
Критерии приёмки: grep кириллицы в windows/Nexus.Tray/*.cs находит только комментарии и логи; ключи EN и RU совпадают по набору; отказ UAC и ошибка запуска различаются в DevicesForm и RunAdminCommand; полный dotnet test зелёный.
Тесты: тест «ключи Strings.resx и Strings.ru.resx совпадают»; теория классификации Win32-кодов (переиспользовать IsUacDeclined); полный набор; ручная проверка UAC — в Windows CI или у владельца.
Зависит от: W-ACC
```

```
ЗАДАНИЕ E6-DS: дизайн-система iOS
Исполнитель: ios-developer
Файлы: ios/NexusPC/Views/DesignSystem/*.swift, Asset Catalog цветов, ios/NexusPC/Resources/Localizable.xcstrings
Сделать: дословно по черновику E6-DS в docs/design/foundations.md (токены, компоненты и их состояния, Dynamic Type, Reduce Motion, VoiceOver, контраст AA).
Не трогать: NexusKit, протокол, экраны вне DesignSystem.
Критерии приёмки: по черновику; сборка iOS Debug и Release в CI зелёная.
Тесты: сборка в CI; snapshot или preview-проверка компонентов, если она есть в проекте.
Зависит от: W-TRAY (только из-за очереди записи)
```

```
ЗАДАНИЕ E6-NAV: навигация TabView и первый запуск
Исполнитель: ios-developer
Файлы: дословно по черновику E6-NAV в docs/design/navigation.md
Сделать: по черновику. Аккаунт обязателен, кнопки «Пропустить» нет; текст о том, что Free работает без интернета.
Не трогать: протокол, NexusKit (кроме навигации).
Критерии приёмки: по черновику; каждый экран из карты docs/design/navigation.md достижим.
Тесты: сборка в CI; UI-тест «первый запуск → вход → QR», если есть UI-тесты.
Зависит от: E6-DS
```

```
ЗАДАНИЕ E6-SCREENS: состояния разделов, Free/Pro, тексты ошибок, Диагностика
Исполнитель: ios-developer
Файлы: по черновику в docs/design/ios-screens.md, плюс ios/NexusKit (только чтение agentVersion, plan, features, entitlementState из system.hello)
Сделать: по черновику, плюс:
- в «Диагностике» показывать «Версия на ПК» из system.hello.agentVersion (поле есть: docs/API.md:77);
- причины unavailable и rgb.reason пока показывать текстом ПК (запасной путь); если появятся поля кодов, клиент должен их поддерживать;
- спорные пункты — по решению владельца о матрице Free/Pro;
- коды confirm.required и auth.confirmationRequired показывать одной строкой;
- декодер ответов NexusKit должен игнорировать неизвестные поля.
Не трогать: протокол, логику питания и ввода.
Критерии приёмки: по черновику; «Версия на ПК» показывается; есть тест, что неизвестные поля в hello и snapshot не ломают декодирование.
Тесты: модульный тест «код → ключ» по docs/design/error-texts.md; тест декодера с лишними полями; сборка Debug и Release.
Зависит от: E6-NAV
```

```
ЗАДАНИЕ E6-ACC-1 / E6-ACC-2 / E6-ACC-3
Исполнитель: ios-developer (каждое задание отдельно, по очереди)
Файлы и шаги: дословно по черновикам E6-ACC-1..3 в docs/design/ios-account.md
Сделать (дополнение к E6-ACC-2): ПК аккаунта сопоставлять с локальным сопряжением по pcId (UUID в нижнем регистре) из my_pcs.pc_id и из сопряжения или hello. Предупреждение о перепривязке — условный текст, пока нет поля rebind. pcs.limit обрабатывать и в approve, и в consume.
Не трогать: протокол, backend.
Критерии приёмки: по черновикам; сопоставление по pcId покрыто модульным тестом.
Тесты: модульные тесты NexusKit-клиента describe/approve и unlink на фикстурах; сборка в CI.
Зависит от: E6-SCREENS → ACC-1 → ACC-2 → ACC-3; боевые тесты — после решения по Supabase; удаление через Apple — решение владельца
```

```
ЗАДАНИЕ W-SETUP: мастер установщика
Исполнитель: windows-developer
Файлы и шаги: дословно по черновику W-SETUP в docs/design/windows.md
Зависит от: W-TRAY; решение владельца по LICENSE; {THIRD_PARTY_SOURCES_URL}
```

## Решения владельца (2026-11-25): все 8 пунктов утверждены по рекомендациям
Блоки «Задание» для п.1, 3, 4 (протокол/backend) — у code-architect, затем показать владельцу.

## Бывшее НУЖНО РЕШЕНИЕ (рекомендации — приняты)
1. Коды причин: аддитивные `unavailableCodes` в metrics.snapshot и `reasonCode` в rgb.status — рекомендация: да, отдельной задачей в E6.
2. Матрица Free/Pro: `screen.video` → Pro (новый feature), clipboard.*, history.list, delaySeconds → Free.
3. Поле `rebind` в ответе pc-login-describe — рекомендация: да, после вердикта security-auditor; иначе условный текст.
4. `pcs.limit` уже при approve (backend; consume тоже проверяет) — рекомендация: да.
5. Список активных сессий — не делать до E9.
6. «Подключу позже» на шаге QR — оставить; RU-подпись «Автоматизации» в таб-баре — «Сценарии» или проверка на iPhone SE.
7. Проверка обновлений в трее — открывать {DOWNLOAD_URL}; двойной щелчок по значку — «Устройства и разрешения»; исходники GPL — на сайте рядом со страницей загрузки.
8. Повторный вход Apple при удалении аккаунта — принимать (свежесть 300 с).
Не проверено архитектором: отдаёт ли RLS my_pcs поле pc_id в iOS; строгость декодера NexusKit (тест в E6-SCREENS).

## Задания по протоколу/backend (code-architect, 2026-11-25) — УТВЕРЖДЕНЫ владельцем: feature id screen.video; 11 кодов как есть; W-PROTO одним заданием; ENT-2 не включать до iOS с fallback JPEG при plan.required (ограничение для release-manager)
Новый порядок: W-ACC → QA → security-auditor → W-TRAY → QA → W-PROTO → QA → BE-1 → QA → E6-DS → … → E6-ACC-1 → QA → SEC-REBIND (анализ) → BE-2 → QA → E6-ACC-2 → …
- W-PROTO (windows-developer): unavailableCodes в metrics.snapshot (11 кодов: sensorDriverMissing, sensorReadFailed, sensorMissing, warmingUp, osQueryFailed, gpuDriverMissing, gpuLibraryRejected, gpuLibraryLoadFailed, gpuInitFailed, gpuListFailed, platformUnsupported), reasonCode в rgb.status (openrgbNotResponding, conflict); PlanPolicy: feature screen.video (Pro), screen.frame Free; docs/API.md, фикстуры.
- BE-1 (backend-developer): pcs.limit в pc_login_approve (новая миграция, та же блокировка, свой ПК не считается, code.invalid без различий); screen.video в правах Pro.
- SEC-REBIND (security-auditor): вердикт по rebind в describe.
- BE-2 (backend-developer): rebind в describe — только после вердикта.
Полный текст блоков — в отчёте архитектора (запросить повторно при необходимости).
Риски: старый iOS + Free получит plan.required на screen.video и не перейдёт на JPEG (ScreenView.swift:388) → не включать ключи ENT-2 до iOS с fallback; BE-1 развернуть до агента с W-PROTO.

## E6-NAV разбит на два (владелец 2026-11-28, вариант A; блоки — code-architect)

```
ЗАДАНИЕ E6-NAV-1: RootTabView из 5 вкладок, перенос разделов из HomeView, PermissionCard вместо скрытия
Исполнитель: ios-developer
Файлы:
- изменить: ios/NexusPC/App/NexusPCApp.swift; ios/NexusPC/Views/HomeView.swift; ios/NexusPC/Siri/Localizable.xcstrings; ios/NexusPC/Views/TouchpadView.swift (только вынести поле ввода текста в переиспользуемый View, поведение не менять)
- новые: ios/NexusPC/Views/RootTabView.swift, ControlHomeView.swift, PCHomeView.swift, ProfilesView.swift, AppsView.swift, KeyboardView.swift, MoreView.swift, ThisPCView.swift
- только использовать, не менять: ios/NexusPC/Views/DesignSystem/*.swift (Theme.Palette, DS.StatusPill, DS.PowerTile, NavRow, EmptyState.noPC, PermissionCard, PermissionName, OfflineCard, SectionHeader, Toast)
Сделать:
1. RootTabView: TabView из 5 вкладок в фиксированном порядке. Подписи — ключи tab.home, tab.control, tab.pc, tab.automations, tab.more. Символы: house.fill, hand.point.up.left.fill, desktopcomputer, gearshape.2.fill, ellipsis.circle.fill. Label всегда с текстом. У каждой вкладки свой NavigationStack. NexusPCApp показывает RootTabView вместо HomeView, .preferredColorScheme(.dark) сохранить.
2. Единый PCController: `@State private var controller = PCController()` перенести из HomeView (HomeView.swift:6) в RootTabView и передать во все вкладки. В RootTabView перенести:
   - `.task { refresh }` и refresh по scenePhase == .active;
   - лист сопряжения `.sheet` с PairingFlowView и `.onOpenURL` с функцией handle(_:) (HomeView.swift:128-131, 376-406).
   Ссылка `nexuspc://pair…` открывает лист поверх любой активной вкладки. Ссылки `nexuspc://action/lock`, `cancel`, `profile/<id>` работают как сейчас. Ссылка `action/shutdown` переключает на вкладку Home и показывает существующий confirmationDialog: выключения без подтверждения нет. Логику и состояние диалога питания можно оставить в HomeView и привязать через Binding или общее состояние, но они должны быть в одном месте. Плашку `controller.banner` показывать один раз на уровне RootTabView через DS-компонент Toast.
3. Вкладка Home (HomeView, корень): заголовок — имя ПК (без «NEXUS PC / Command Center»). Затем statusCard с DS.StatusPill, powerGrid на DS.PowerTile с прежними confirmationDialog и pendingPower и «Отменить» таймера. Затем секция Profiles (SectionHeader section.profiles, превью до 3 шт., «Все» по common.seeAll → ProfilesView) и секция Apps (section.apps, превью → AppsView). ProfilesView и AppsView — полный список из кода profilesSection и appsSection. Удалить с Home все NavigationLink-переходы к разделам (HomeView.swift:34-89, monitoringLink, homeLink) и forgetButton. Локальные struct StatusPill, PowerTile и SectionTitle (HomeView.swift:424-480) заменить на DS-компоненты и удалить, если они больше нигде не используются (проверить grep).
4. Вкладка Control (ControlHomeView): список NavRow → Screen (section.screen → ScreenView), Touchpad (section.touchpad → TouchpadView), Keyboard (section.keyboard → KeyboardView). KeyboardView собрать из существующего кода: поле ввода текста из TouchpadView и ScreenKeysRow (ScreenView.swift:196). Новых команд протокола не добавлять.
5. Вкладка PC (PCHomeView): NavRow → PC Monitor (section.monitor → MonitoringView), RGB Lighting (section.rgb → RgbView), Files (section.files → FilesView; буфер обмена остаётся внутри Files).
6. Вкладка Automations: корень — AutomationsView. History (section.history → HistoryView) — строка или сегмент в корне вкладки. Новый «+» не добавлять, если его ещё нет.
7. Состояние каждого раздела — общий хелпер, например в RootTabView.swift, по порядку проверки:
   а) `controller.pc == nil` → EmptyState.noPC, кнопка открывает лист сопряжения. Это показывают корни Home, Control, PC и Automations.
   б) ПК сопряжён, но связи нет, а capabilities ещё не получены → OfflineCard или существующий статус. Не PermissionCard.
   в) связь есть, но `!controller.can(cmd)` → PermissionCard(permission:, onCheckAgain: { await controller.refresh() }).
   г) иначе — сам экран.
   Строка NavRow не скрывается ни в одном состоянии; PermissionCard показывается внутри раздела. Соответствие команд и разрешений:
   - screen.start → .screen;
   - input.move → .input (Touchpad, Keyboard);
   - files.list || clipboard.get → .files;
   - metrics.snapshot → .monitoring;
   - rgb.status → .rgb;
   - automations.list → .automation;
   - history.list → .automation;
   - плитки питания: power.* → .power (сейчас плитки выключаются через enabled, это оставить).
   Если для history.list в трее есть отдельное имя разрешения, взять его и указать в отчёте.
8. Вкладка More (MoreView): только работающие строки. Строка «Этот ПК» (ThisPCView) показывается, только если `controller.pc != nil`, и переносит без изменений поведения из HomeView.forgetButton (HomeView.swift:311-345): отпечаток ключа `DeviceCrypto.grouped(controller.deviceKeyFingerprint)`, «Обновить адрес ПК по QR-коду» (открывает тот же лист сопряжения с pairingLink = nil), «Забыть ПК» (controller.forget(), с прежним подтверждением, если оно есть). Также строка «Подключить ПК», открывающая лист сопряжения, если ПК нет. В DEBUG — ничего нового. Строк Account, Settings, Help, Diagnostics и Developer НЕ добавлять, заглушек и «Скоро» не делать. В комментарии отметить, что ThisPCView временная: в E6-ACC она переедет в Account → My Devices.
9. Локализация в ios/NexusPC/Siri/Localizable.xcstrings, EN основной, RU перевод, по таблице docs/design/navigation.md раздел 4:
   - tab.home, tab.control, tab.pc, tab.automations, tab.more;
   - section.screen, section.touchpad, section.keyboard, section.monitor, section.rgb, section.files, section.automations, section.history, section.apps, section.profiles.
   Ключи section.account, section.devices, section.settings, section.help и section.diagnostics пока не добавлять. Для «Этот ПК» добавить ключи section.thisPC (This PC / Этот ПК) и pc.updateAddressByQR, pc.forget, pc.keyFingerprint с текстами из существующего кода (RU) и английским переводом. RU для tab.automations — «Автоматизации» (решение владельца: при обрезке на iPhone SE заменить на «Сценарии»; в отчёте указать, проверялось ли это).
10. В новых и изменённых View не оставлять литералов Text("…") и Label("…") на русском: только ключи. Тексты внутри экранов, которые просто переносятся (ScreenView, RgbView и другие), не переписывать: это E6-SCREENS.
Не трогать: NexusKit; протокол v1 и shared/**; PCController (кроме чтения; если без изменения PCController никак, указать в отчёте минимальную правку); PairingFlowView и QRScannerView (кроме точки вызова); внутреннюю логику ScreenView, TouchpadView (кроме выноса поля ввода), MonitoringView, RgbView, FilesView, AutomationsView и HistoryView; DesignSystem/*; виджеты NexusWidgets и Siri/PCIntents.swift; первый запуск и онбординг (E6-NAV-2); ProCard и матрицу Free/Pro (E6-SCREENS).
Критерии приёмки:
- 5 вкладок с подписями EN/RU; у каждой свой NavigationStack.
- Все 11 разделов (Home, Apps, Profiles, Screen, Touchpad, Keyboard, PC Monitor, RGB, Files, Automations, History) достижимы не более чем за 2 касания от таб-бара.
- `grep -n "if controller.can" ios/NexusPC/Views` не находит условий, скрывающих строки и разделы; can() используется только для выбора состояния (PermissionCard или экран) и для enabled плиток питания.
- Без ПК корни Home, Control, PC и Automations показывают EmptyState.noPC; без связи — не PermissionCard.
- `nexuspc://pair…` открывает лист с любой вкладки; action/lock, cancel и profile работают; action/shutdown всегда идёт через подтверждение.
- На Home нет «Забыть ПК», отпечатка и «Обновить адрес по QR»; все три доступны в More → «Этот ПК» и работают как раньше.
- В More нет Account, Settings, Help, Diagnostics и заглушек.
- PCController создаётся ровно один раз (grep `PCController()` даёт одно место в Views/App).
- Ключи tab.* и section.* из п.9 есть в xcstrings с EN и RU.
- Новых зависимостей нет.
- CI .github/workflows/ios.yml зелёный: NexusKit tests и xcodebuild Release.
Тесты: локальной сборки Xcode нет — сборка проверяется только CI ios.yml (Release); отчёт должен ссылаться на прогон CI или прямо сказать, что CI ещё не запускался. UI-тестов в проекте нет, новых не добавлять. Если в NexusPC есть таргет модульных тестов, добавить тест хелпера состояния раздела: pc nil → noPC, нет capabilities → offline, нет команды → permission, есть → content; если таргета нет, вынести хелпер в чистую функцию и указать это в отчёте. Ручной чек-лист для QA — в «Передаче в QA».
Зависит от: E6-DS (принято)
```

```
ПЕРЕДАЧА В QA E6-NAV-1
Что проверить:
1. Статически: grep `PCController()` — одно место; grep `if controller.can` в ios/NexusPC/Views — нет скрывающих условий; в HomeView нет forgetButton, NavigationLink к разделам и локальных StatusPill, PowerTile и SectionTitle; .onOpenURL только в RootTabView; action/shutdown ведёт к confirmationDialog; в MoreView нет Account, Settings, Help, Diagnostics; ключи tab.* (5) и section.* (10 + thisPC) имеют en и ru; нет Text/Label с кириллицей в новых файлах; NexusKit, shared/**, DesignSystem/** и PCController не изменены.
2. CI ios.yml: NexusKit tests и xcodebuild Release зелёные.
3. Ручной чек-лист (у владельца): 5 вкладок, повторное касание к корню; без ПК — EmptyState; ПК офлайн — не PermissionCard; выключенное разрешение — PermissionCard внутри раздела, строка видна; «Проверить снова»; QR deep link с вкладок PC и More; More → «Этот ПК»; виджет «Заблокировать» и «Выключить» (с подтверждением); VoiceOver подписей вкладок; «Автоматизации» на iPhone SE.
```

E6-NAV-2 (после E6-NAV-1 и E5-3 iOS): первый запуск из 4 шагов (Intro → Account → Install → Pair), без «Пропустить», onboarding.account.why о Free без интернета, {DOWNLOAD_URL} = страница релизов GitHub одной константой, при сопряжённом ПК шаг 3 пропускается, «Подключу позже» → вкладки с EmptyState, истёкший вход не блокирует управление, достижимость реализованных экранов карты, ключи onboarding.*. Полный блок — повторно у code-architect при запуске.

## E6-SCREENS разбит на три (code-architect, 2026-11-28)
Матрица Free/Pro уже решена (выше). «Диагностика» входит (ios-screens.md:178). После E6-SCREENS-3 — security-auditor (экспорт диагностики, журнал ошибок). ENT-2 не включать до релиза iOS с E6-SCREENS-2 п.3.

```
ЗАДАНИЕ E6-SCREENS-1: модель hello и ошибок в NexusKit, единые состояния раздела, тексты ошибок по коду, подтверждение «Забыть этот ПК»
Исполнитель: ios-developer
Файлы:
- новые: ios/NexusKit/Sources/NexusKit/AgentHello.swift; ios/NexusKit/Sources/NexusKit/ErrorPresentation.swift; ios/NexusKit/Sources/NexusKit/SectionAccess.swift; ios/NexusKit/Tests/NexusKitTests/AgentHelloTests.swift; ios/NexusKit/Tests/NexusKitTests/ErrorPresentationTests.swift; ios/NexusKit/Tests/NexusKitTests/SectionAccessTests.swift
- изменить: ios/NexusKit/Sources/NexusKit/NexusError.swift; ios/NexusKit/Sources/NexusKit/NexusConnection.swift (только разбор error.details); ios/NexusPC/ViewModels/PCController.swift; ios/NexusPC/Views/RootTabView.swift (SectionState/SectionGate); ios/NexusPC/Views/ThisPCView.swift; ios/NexusPC/Siri/Localizable.xcstrings
- только читать: docs/design/error-texts.md (разделы 2, 3), docs/design/ios-screens.md (раздел 2, 3.1), docs/API.md:77, :174-176, :206-221, shared/protocol/fixtures/responses.v1.json, windows/Nexus.Core/Entitlements/PlanPolicy.cs:14-60
Сделать:
1. AgentHello (NexusKit, public, Sendable, Equatable): init(result: [String: Any]). Поля: protocolVersion, pcId, pcName, agentVersion?, authenticated, capabilities: Set<String>, plan?, features: Set<String>, entitlementState? (enum none/active/grace/expired/revoked плюс unknown(String)), validUntil?. Свойство supportsEntitlements = capabilities.contains("entitlements.v1"). Неизвестные поля и неизвестные значения не ломают разбор.
2. ServerErrorDetails (NexusKit): feature?, state?, limit?, retryAfter?. Разбирать error.details в NexusConnection. В NexusError.server добавить третье связанное значение details: ServerErrorDetails? = nil; все сопоставления case .server в ios/** поправить. В NexusError.errorDescription не выводить код: для .server — только message. Это запасной путь, основной — п.3.
3. ErrorPresentation (NexusKit, без SwiftUI): static func for(code: String, details: ServerErrorDetails?, section: String?) -> ErrorPresentation. Результат: key (String-ключ из docs/design/error-texts.md, раздел 3) и style (.card, .toast, .inline, .permission, .pro, .limit, .offline, .tray, .silent). Ровно по таблицам 3.1–3.7, включая: confirm.required и auth.confirmationRequired → один ключ error.confirm.required; plan.required с details.state expired/revoked → pro.expired.body / pro.revoked.body; session.unavailable в разделах control и files → error.session.signIn; screen.videoUnavailable и screen.notStarted → .silent. Неизвестный код → key nil; вызывающий показывает message ПК (не пустой, не длиннее 200 символов) или error.generic.body.
4. SectionAccess (NexusKit): чистая функция resolve(isPaired, connection: .online/.connecting/.offline, capabilities, anyOf commands, userSessionAvailable, needsTray, hello: AgentHello?, requiredFeature: String?) -> .noPC / .offline / .connecting / .permission / .trayMissing / .pro(state) / .content. Порядок — docs/design/ios-screens.md, раздел 2, шаги 1–6. Решение владельца: .offline при ЛЮБОЙ потере связи (state ≠ online и не connecting), независимо от кэша capabilities. .pro возвращается только если hello.supportsEntitlements и requiredFeature не входит в features. Разрешение (permission) всегда проверяется раньше Pro.
5. SectionState и SectionGate в RootTabView.swift перевести на SectionAccess. Добавить ветки: LoadingState для connecting, TrayMissingCard, ProCard для .pro (ключ pro.feature.<feature>.body, при expired/revoked — pro.expired.body / pro.revoked.body). PermissionName остаётся в приложении: сопоставление строки разрешения с PermissionName делается в SectionGate. Параметры needsTray и requiredFeature у SectionGate по умолчанию false и nil, существующие вызовы не меняются.
6. PCController: хранить hello: AgentHello? (заполнять в load(), :246). Публичное ошибочное состояние — lastError(code, details, message, section). banner для ошибок .server формировать по ErrorPresentation, а не через localizedDescription. Журнал «Диагностики»: кольцевой буфер последних 50 записей (время, раздел, код, message ПК) только в памяти, без сохранения на диск. rate.limited с retryAfter: хранить момент, до которого «Повторить» выключено.
7. ThisPCView: «Забыть этот ПК» через confirmationDialog. Ключи pc.forget.confirm.title, pc.forget.confirm.message, pc.forget.confirm.action, EN и RU. Текст: что сопряжение удаляется только на iPhone, а на ПК устройство остаётся в «Устройства и разрешения». Кнопка role: .destructive, есть «Отмена».
8. Localizable.xcstrings: добавить EN и RU для всех ключей error.* и pro.expired.body, pro.revoked.body, pro.card.ownerHint, limit.files.body, limit.files.bodyWithLimit, error.generic.body, error.rateLimited.retryIn из docs/design/error-texts.md (разделы 3.1–3.7) дословно. Ключи account.error.* не добавлять (E6-ACC).
Не трогать: протокол v1, shared/**, windows/**; логику питания, ввода, экрана; вёрстку разделов (E6-SCREENS-2); DesignSystem/*.swift (только использовать); MoreView (E6-SCREENS-3); NexusConnection кроме разбора details.
Критерии приёмки:
- AgentHello разбирает все hello-фикстуры responses.v1.json; лишние поля в hello и в metrics.snapshot не ломают разбор (тест с добавленным полем "futureField").
- details разбираются из фикстур plan.required, plan.limit, rate.limited.
- ErrorPresentation: для каждого кода из docs/design/error-texts.md 3.1–3.7 есть ожидаемый ключ и стиль (табличный тест); confirm.required и auth.confirmationRequired дают один ключ; неизвестный код → nil.
- SectionAccess: без связи при непустом кэше capabilities → offline; permission раньше pro; без entitlements.v1 никогда не pro; trayMissing только при needsTray.
- В основном тексте ошибки нет кода (grep "(\\(code))" в NexusError.swift пусто).
- «Забыть этот ПК» не срабатывает без подтверждения.
- Каждый новый ключ есть в EN и RU.
- swift test в ios/NexusKit зелёный; сборки iOS Debug и Release в CI зелёные.
Тесты: AgentHelloTests (фикстуры и лишние поля, entitlementState unknown); тест разбора details; ErrorPresentationTests (таблица «код → ключ, стиль» по error-texts.md); SectionAccessTests (порядок 1–6, offline при любой потере связи); swift test --package-path ios/NexusKit; сборка Debug и Release в CI.
Зависит от: E6-NAV-1 (принят, 3c771b3), W-PROTO (принят)
```

E6-SCREENS-2 (Free/Pro в разделах, состояния внутри Rgb и Files, unavailableCodes/reasonCode, SectionHeader вместо SectionTitle, ключи в Home/Monitoring/Rgb/Files/Profiles/PCHome/ControlHome; ScreenView → JPEG при plan.required) и E6-SCREENS-3 (More: Настройки, Помощь, Диагностика с журналом и экспортом; ключи в остальных экранах и PCController) — полные блоки в отчёте code-architect 2026-11-28; перед запуском запросить повторно. Открыто: переключатель языка (рек.: системная настройка), тексты monitor.reason.* (рек.: сначала ui-ux-designer).

## E6-SCREENS-2 — полный блок (code-architect, 2026-11-28)

```
ЗАДАНИЕ E6-SCREENS-2: Free/Pro в разделах, состояния внутри Rgb и Files, коды причин, SectionHeader
Исполнитель: ios-developer
Файлы:
- изменить: ios/NexusPC/Views/HomeView.swift; ProfilesView.swift; PCHomeView.swift; ControlHomeView.swift; MonitoringView.swift; RgbView.swift; FilesView.swift; ScreenView.swift (только переход на JPEG при plan.required и выбор видео во Free); AutomationsView.swift (только ProCard, режим «только чтение» во Free, AutomationsPausedBanner); RootTabView.swift (только аргументы requiredFeature и needsTray у SectionGate, вызов ProCard); ios/NexusPC/Models/Metrics.swift; ios/NexusPC/Views/DesignSystem/StateViews.swift (только ProCard: onLearnMore сделать необязательным; при nil кнопка «Подробнее» не рисуется); ios/NexusPC/Views/DesignSystem/DesignSystemPreviews.swift (только вызовы ProCard); ios/NexusKit/Sources/NexusKit/RgbStatus.swift (поле reasonCode); ios/NexusKit/Sources/NexusKit/ErrorPresentation.swift (таблицы кодов причин); ios/NexusKit/Tests/NexusKitTests/RgbStatusTests.swift; ios/NexusKit/Tests/NexusKitTests/ErrorPresentationTests.swift; ios/NexusPC/Siri/Localizable.xcstrings
- новые: ios/NexusPC/Views/DesignSystem/ProSegment.swift, ios/NexusPC/Views/DesignSystem/AutomationsPausedBanner.swift (по docs/design/ios-screens.md, раздел 9)
- читать: docs/design/ios-screens.md разделы 3–7, 9–11 (ключи — раздел 10, строки 244–270); docs/design/error-texts.md разделы 3.5, 3.8, 3.9, 3.10; docs/API.md:121, :316-320, :348-350; windows/Nexus.Core/Entitlements/PlanPolicy.cs:14-60; shared/protocol/fixtures/responses.v1.json; уже есть из E6-SCREENS-1: AgentHello, ServerErrorDetails, ErrorPresentation, SectionAccess, PCController.hello / lastError / diagnostics
Сделать:
1. Pro определять только через SectionAccess и controller.hello. Без маркера entitlements.v1 в capabilities нигде нет ни ProCard, ни ProBadge, и всё работает как сейчас. Соответствие «команда → feature» — как в PlanPolicy.cs: profiles.* → profiles; rgb.apply и rgb.profiles.* → rgb.sync; automations.upsert/delete/run/stop → automations; metrics.history с диапазоном 1h или 24h → monitoring.extended; screen.video → screen.video; файлы — только plan.limit. Free по решению владельца: clipboard.*, history.list, delaySeconds, screen.frame, automations.list, rgb.status.
2. ProCard: onLearnMore: (() -> Void)? = nil; при nil кнопка «Подробнее» не показывается. Решение владельца: пока нет экрана Pro, кнопку скрыть везде. Никаких кнопок-заглушек и TODO. Все вызовы ProCard — без onLearnMore.
3. Ключи EN и RU, тексты — из docs/design/ios-screens.md:262-266. Имена ключей должны совпадать с тем, что строит код ("pro.feature.<featureId>.body"):
   - pro.feature.profiles.body — «Open several apps with one tap.» / «Запуск нескольких программ одним касанием.»
   - pro.feature.rgb.sync.body — «Control lighting from iPhone.» / «Управление подсветкой с iPhone.»
   - pro.feature.automations.body — «Let the PC do things on schedule.» / «ПК сам выполняет действия по расписанию.»
   - pro.feature.monitoring.extended.body — «See up to 24 hours of history.» / «История показателей за сутки.»
   - pro.feature.screen.video.body — «Smooth video of the PC screen.» / «Плавное видео экрана ПК.»
   - pro.feature.files.body — «Transfer files without limits.» / «Передача файлов без ограничений.»
   Плюс ключи из раздела 10: automations.paused.title, automations.paused.body, monitor.historyReset, rgb.empty.body. Если нужного текста нет в документах, придумывать его не надо: в отчёте укажите ключ для ui-ux-designer.
4. Profiles: на Home и в ProfilesView во Free — компактный ProCard (pro.feature.profiles.body) вместо ряда профилей.
5. MonitoringView: сегменты «10 мин / 1 ч / 24 ч». «1 ч» и «24 ч» — ProSegment: во Free выбор не переключает диапазон, а открывает лист с ProCard (pro.feature.monitoring.extended.body). Подпись monitor.historyReset под пустым графиком.
6. RgbView:
   - во Free список устройств из rgb.status виден, элементы цвета, эффекта и профилей видны, но выключены; над ними ProCard (pro.feature.rgb.sync.body). В PCHomeView у строки RGB — NavRowBadge.pro, только когда SectionAccess даёт Pro;
   - available: false → ErrorCard по reasonCode через ErrorPresentation (error-texts.md 3.9): openrgbNotResponding → error.rgb.unavailable, conflict (или state == "conflict") → rgb.busy. Неизвестный или отсутствующий reasonCode → текст reason с ПК (запасной путь), если его нет — error.rgb.unavailable;
   - OpenRGB доступен, устройств нет → rgb.empty.body.
7. AutomationsView: во Free список виден только для чтения; переключатели, свайп-действия и «+» выключены, но не скрыты; сверху ProCard (pro.feature.automations.body). При entitlementState expired или revoked вместо ProCard — AutomationsPausedBanner (automations.paused.title и automations.paused.body), список виден. История (History) остаётся Free.
8. FilesView:
   - plan.limit (lastError с кодом plan.limit) → LimitNotice над списком. Число только из details.limit (limit.files.bodyWithLimit), иначе limit.files.body. Уже начатые передачи интерфейс не прерывает;
   - решение владельца: внутри раздела отдельные компактные PermissionCard для files и для clipboard. Нет files.* → вместо блоков «Отправить на ПК» и «Папка Nexus PC» PermissionCard(.files). Нет clipboard.* → вместо блока «Буфер обмена» PermissionCard(.clipboard). Остальное раздела работает. Проверки FilesView.swift:34, 41, 45, 134 убрать в пользу этих карточек или выключенных кнопок с подписью. FilesView.swift:330 (guard загрузки списка) оставить.
9. RgbView.swift:111 и :157 (rgb.profiles.upsert и rgb.profiles.delete): элемент не скрывать. Если нет разрешения rgb — компактный PermissionCard(.rgb). Если команда — Pro во Free, элемент выключен под ProCard (п.6).
10. ScreenView: plan.required на screen.video молча переводит экран на кадры JPEG, так же как screen.videoUnavailable (ScreenView.swift:388), и пишет событие в controller.diagnostics. Во Free, когда SectionAccess даёт Pro для screen.video, вариант видео — ProSegment, касание открывает ProCard (pro.feature.screen.video.body). Без entitlements.v1 поведение экрана не меняется.
11. Коды причин метрик:
   - Metrics.swift: разбирать unavailableCodes как [String: String] рядом с unavailable;
   - ErrorPresentation: таблица из error-texts.md 3.8 — 11 кодов (sensorDriverMissing, sensorReadFailed, sensorMissing, warmingUp, osQueryFailed, gpuDriverMissing, gpuLibraryRejected, gpuLibraryLoadFailed, gpuInitFailed, gpuListFailed, platformUnsupported) → monitor.reason.<code>; неизвестный код → monitor.reason.unknown;
   - MonitoringView: значение nil показывать как «—», причина — по коду; кода нет → текст ПК из unavailable; нет и текста → monitor.reason.unknown. Причина в accessibilityHint и по касанию. Для VoiceOver — monitor.unavailable.a11y;
   - ключи 3.8 в EN и RU дословно из error-texts.md.
12. RgbStatus (NexusKit): необязательное поле reasonCode: String?, разбирается из result["reasonCode"]. Существующий init сохранить: новый параметр со значением по умолчанию nil.
13. Тексты pc.forget.confirm.title, pc.forget.confirm.message, pc.forget.confirm.action в Localizable.xcstrings заменить финальными из error-texts.md 3.10 (EN и RU, дословно). ThisPCView не менять.
14. MonitoringView, RgbView, FilesView перевести с SectionTitle на SectionHeader с ключами, затем удалить struct SectionTitle (HomeView.swift:197).
15. Русские строковые литералы в HomeView, ProfilesView, PCHomeView, ControlHomeView, MonitoringView, RgbView, FilesView заменить ключами EN и RU. Текст с ПК (имена устройств, reason, message) выводить через Text(verbatim:).
Не трогать: протокол v1, shared/**, windows/**; NexusConnection, AgentHello, SectionAccess, PCController (кроме чтения hello, lastError и записи в diagnostics); логику питания и ввода; внутреннюю логику потока экрана, кроме п.10; DesignSystem/*, кроме ProCard в StateViews.swift и превью; MoreView, SettingsView, HelpView, DiagnosticsView, переключатель языка (E6-SCREENS-3); литералы в AutomationsView вне п.7, ScreenView вне п.10, TouchpadView, KeyboardView, AppsView, ThisPCView и PCController (E6-SCREENS-3).
Критерии приёмки:
1. Hello без entitlements.v1: ни ProCard, ни ProBadge, ни NavRowBadge.pro не показываются; разделы работают как до задания.
2. Hello с entitlements.v1, но features без нужного id: раздел или элемент виден с ProCard, строка не скрыта. При expired или revoked — pro.expired.body или pro.revoked.body; в Automations — AutomationsPausedBanner.
3. На ProCard нет кнопки «Подробнее».
4. plan.required на screen.video ведёт к кадрам JPEG без ошибки на экране, событие есть в журнале диагностики.
5. plan.limit показывает LimitNotice; число только из details.limit.
6. В FilesView отдельные PermissionCard для files и clipboard; в RgbView и FilesView нет скрытия UI по controller.can, кроме FilesView.swift:330.
7. rgb.status с reasonCode conflict показывает rgb.busy, с openrgbNotResponding — error.rgb.unavailable; неизвестный код — текст reason ПК.
8. Каждый из 11 кодов причин метрик показывается своим ключом monitor.reason.<code>; неизвестный — monitor.reason.unknown; кода нет — текст ПК.
9. Ключи pro.feature.{profiles, rgb.sync, automations, monitoring.extended, screen.video, files}.body есть в EN и RU и совпадают с ключами, которые строит код.
10. pc.forget.confirm.* совпадают с error-texts.md 3.10.
11. Поиск "SectionTitle" по ios/** ничего не находит.
12. В строковых литералах файлов из п.15 нет кириллицы (комментарии допустимы).
13. Все новые ключи есть в EN и RU.
14. swift test --package-path ios/NexusKit зелёный; сборки iOS Debug и Release в CI зелёные.
Тесты:
- RgbStatusTests: reasonCode из фикстур «rgb.status unavailable» и «rgb.status conflict», поле отсутствует → nil;
- тест разбора unavailableCodes из фикстуры «metrics.snapshot with unavailable and unavailableCodes» (если разбор метрик в приложении, вынести чистую функцию разбора в NexusKit или проверить через ErrorPresentation на значениях фикстуры);
- ErrorPresentationTests: 11 кодов метрик, неизвестный → monitor.reason.unknown; rgb openrgbNotResponding и conflict, неизвестный → nil;
- тест: для каждого feature id из PlanPolicy (profiles, rgb.sync, automations, monitoring.extended, screen.video) ErrorPresentation для plan.required даёт ключ pro.feature.<id>.body;
- swift test --package-path ios/NexusKit; сборка Debug и Release в CI;
- ручная проверка на устройстве у владельца: без маркера, Free, Pro, expired; Files без clipboard; RGB conflict; AX5 на iPhone SE.
Зависит от: E6-SCREENS-1 (принят, be65338), UX-TEXTS (внесён, 944be40)
```

```
ПЕРЕДАЧА В QA E6-SCREENS-2
Изменённые файлы: <пути>
Что проверить: критерии приёмки 1–14 задания E6-SCREENS-2
Запущено: swift test --package-path ios/NexusKit — <результат>; сборка iOS Debug и Release — <в CI: ссылка на прогон / не запускалось локально: нет Xcode>
Не запускалось: ручная проверка на устройстве (без маркера, Free, Pro, expired; Files без clipboard; RGB conflict; AX5 на iPhone SE) — у владельца
```
Примечание: имена ключей pro.feature.* в docs/design/ios-screens.md:262-267 отличаются от кода — привести документ к коду (ui-ux-designer, мелкая правка).

## E6-SCREENS-3 — полный блок (code-architect, 2026-11-28, вечер)
Статус: решения владельца приняты 2026-11-28 по рекомендациям (1 — статьи без текста скрыть, Help пока только «Диагностика», тексты в UX-VERIFY; 2 — message на экране, не в экспорт; 3 — ios-screens.md правится в UX-VERIFY). Запущен ios-developer.

```
ЗАДАНИЕ E6-SCREENS-3: More (Настройки, Помощь, Диагностика с журналом и экспортом), ключи в оставшихся экранах и PCController
Исполнитель: ios-developer
Файлы:
- новые: ios/NexusPC/Views/SettingsView.swift; ios/NexusPC/Views/HelpView.swift; ios/NexusPC/Views/DiagnosticsView.swift; ios/NexusKit/Sources/NexusKit/DiagnosticsReport.swift; ios/NexusKit/Tests/NexusKitTests/DiagnosticsReportTests.swift
- изменить: ios/NexusPC/Views/MoreView.swift; ios/NexusPC/ViewModels/PCController.swift; ios/NexusPC/Views/AutomationsView.swift, ScreenView.swift, TouchpadView.swift, KeyboardView.swift, AppsView.swift, ThisPCView.swift (только литералы → ключи; в ScreenView ещё п.6); ios/NexusPC/Siri/Localizable.xcstrings
- только читать: docs/design/ios-screens.md раздел 8 (строки 168–200) и раздел 10 (строки 244–293); docs/design/error-texts.md; ios/NexusKit/Sources/NexusKit/ErrorPresentation.swift, AgentHello.swift (ServerErrorDetails: feature, state, limit, retryAfter), SectionAccess.swift; ios/NexusPC/Views/FilesView.swift:97-100 (LimitNotice по lastError)
Сделать:
1. MoreView: к существующим строкам добавить NavRow Settings (SettingsView) и Help & Support (HelpView). Account не добавлять (E6-ACC). Developer не добавлять. Комментарий MoreView.swift:4 обновить.
2. SettingsView. Решение владельца: язык приложения — системная настройка, собственного переключателя нет. Нужны: секция settings.language; подпись settings.language.note; кнопка settings.language.openSystem, которая открывает URL(string: UIApplication.openSettingsURLString); секция settings.about со строкой settings.version (CFBundleShortVersionString и CFBundleVersion в формате «1.0 (42)»). Строку settings.licenses не показывать: сторонних компонентов в iOS нет. Ключ settings.language.system не использовать. Своё хранение языка (AppleLanguages, UserDefaults) не делать.
3. HelpView: строки help.connect, help.permissions, help.offline, help.pro. Каждая открывает статью со статическим текстом по ключу help.<id>.body. Если текста статьи нет в docs/design, статью не показывать и в отчёте перечислить недостающие ключи для ui-ux-designer. Строку help.contact не показывать, пока нет SUPPORT_URL: никаких заглушек. Последняя строка — «Диагностика» (DiagnosticsView), заголовок — ключ diag.title; если текста нет в документах, указать это в отчёте.
4. DiagnosticsView показывает: версию приложения; состояние подключения (controller.state человеческими словами); имя ПК; разрешения iPhone на этом ПК человеческими названиями (те же ключи, что у PermissionCard); план по controller.hello: diag.plan.free / .pro / .grace / .ended (ended = expired или revoked), без entitlements.v1 строку плана не показывать; строку diag.screen.jpegMode, если включён режим кадров (п.6); список diag.recentErrors из controller.diagnostics, новые сверху: время, раздел, код, текст ПК через Text(verbatim:). Коды ошибок видны только на этом экране. Внизу — подпись diag.export.note и ShareLink diag.export, который отдаёт текст из DiagnosticsReport (п.5) как .txt.
5. DiagnosticsReport (NexusKit, public, чистая функция, без UIKit). Вход: appVersion, os version, connectionState (строка-перечисление, не текст), plan / entitlementState, capabilities, screenJpegMode, записи (date, section, code, details). Выход: String. Состав только по белому списку: время ISO8601 UTC, section, code; из details только feature, state, limit, retryAfter. НЕ включать: message; имя ПК, pcId, IP и хост, порт; deviceId, отпечатки ключей и сертификатов, токены, payload команд, набранный текст. Отдельной функции «маскировать IP» не нужно: в отчёт эти данные просто не попадают. В PCController — метод diagnosticsReport() -> String, который собирает вход из своих полей.
6. Режим кадров: в PCController добавить `private(set) var screenJpegFallback: Bool` и метод его установки. ScreenView ставит true там, где переходит на .jpeg из-за screen.videoUnavailable или plan.required (ScreenView.swift:417, :423). Остальную логику потока не трогать. Сбросить в forget() и при новом hello.
7. PCController, lastError: успешная команда с тем же section, что у lastError с кодом plan.limit, обнуляет lastError (LimitNotice в FilesView не должен висеть); при переподключении (новый hello) lastError с кодом plan.limit тоже обнулять; журнал diagnostics не очищать (только память, ёмкость 50). Если FilesView не передаёт section "files" в run() — добавить аргумент в вызовы (только аргументы, не логика).
8. PCController.bannerText, case .pro: вернуть localized(presentation.key ?? "pro.card.title"). Если ключ из ErrorPresentation равен pro.feature.<featureId>.body (или pro.expired.body / pro.revoked.body), выводится он. Если ключа нет в каталоге (Bundle возвращает сам ключ), выводить pro.card.title. Устаревший комментарий удалить.
9. Литералы PCController (строки 82, 143–198, 265, 279, 351–367, 432) заменить ключами EN и RU: для интерполяций — String(localized:) с форматом (%@, %lld); duration() — через DateComponentsFormatter (unitsStyle .short), без «мин»/«с» в коде; текст NexusError.connection на строке 265 сделать ключом; ссылку «docs/REMOTE.md» из пользовательского текста убрать. Имена ключей: banner.*, state.*, wake.*. RU — из текущего кода, EN — перевод; если формулировка есть в error-texts.md, брать её дословно.
10. Русские литералы в AutomationsView, ScreenView, TouchpadView, KeyboardView, AppsView, ThisPCView заменить ключами EN и RU. Данные с ПК (имена, сообщения) — через Text(verbatim:). Picker("Способ") и подобные заголовки тоже перевести на ключи.
Не трогать: протокол v1, shared/**, windows/**; NexusConnection, AgentHello, SectionAccess, ErrorPresentation (только читать); логику питания, ввода, потока экрана (кроме п.6); DesignSystem/*; PairingFlowView, QRScannerView; виджеты NexusWidgets; Siri/PCIntents.swift и AppShortcuts.xcstrings; хранение журнала на диске (запрещено); Account и экраны E6-ACC; DeveloperView.
Критерии приёмки:
1. В More есть Settings и Help & Support. В Settings нет переключателя языка, кнопка открывает системные настройки приложения, версия в формате «X (N)».
2. В Help нет строки поддержки и пустых статей. Диагностика открывается из Help.
3. В DiagnosticsView до 50 последних ошибок, новые сверху; план только при entitlements.v1; при переходе экрана на кадры есть строка diag.screen.jpegMode.
4. Экспорт через ShareLink. В тексте нет message, имени ПК, pcId, IP, порта, deviceId, отпечатков и токенов (проверено тестом).
5. Журнал только в памяти: поиск по коду не находит записи diagnostics в UserDefaults, файлы или Keychain.
6. После plan.limit и успешной следующей команды files.* LimitNotice исчезает; после переподключения — тоже.
7. plan.required на profiles даёт тост pro.feature.profiles.body; expired даёт pro.expired.body; ключ, которого нет в каталоге, даёт pro.card.title.
8. В строковых литералах PCController, AutomationsView, ScreenView, TouchpadView, KeyboardView, AppsView, ThisPCView, MoreView и новых View нет кириллицы (комментарии допустимы). Проверка: grep "[А-Яа-я]" внутри кавычек.
9. Все новые ключи есть в EN и RU в Localizable.xcstrings.
10. swift test --package-path ios/NexusKit зелёный; сборки iOS Debug и Release в CI зелёные.
Тесты:
- DiagnosticsReportTests: запись с message «C:\Users\x\file.txt 192.168.1.5» и details со всеми полями — в отчёте нет message, IP и пути, есть feature, state, limit, retryAfter; отчёт не содержит pcName, pcId и fingerprint (или API их не принимает); пустой журнал даёт валидный текст; время ISO8601 UTC.
- swift test --package-path ios/NexusKit; сборка Debug и Release в CI.
- Ручная проверка у владельца: RU и EN системный язык; переход в настройки; экспорт в «Файлы»; plan.limit → исчезновение LimitNotice; AX5 на iPhone SE.
Зависит от: E6-SCREENS-2 (принят, 7f48365); тексты help.*.body и diag.title — ui-ux-designer
```

```
ПЕРЕДАЧА В QA E6-SCREENS-3
Изменённые файлы: <пути>
Что проверить: критерии приёмки 1–10 задания E6-SCREENS-3; особо п.4 (состав экспорта по белому списку) и п.5 (журнал только в памяти); затем security-auditor по DiagnosticsReport.swift, DiagnosticsView.swift, PCController.swift
Запущено: swift test --package-path ios/NexusKit — <результат>; сборка iOS Debug и Release — <ссылка на прогон CI / не запускалось локально: нет Xcode>
Не запускалось: ручная проверка на устройстве (RU/EN, системные настройки, экспорт, plan.limit, AX5 на iPhone SE) — у владельца
```

РЕШЕНО владельцем (по рекомендациям):
1. Тексты help.*.body и diag.title отсутствуют в docs/design. Рек. architect: короткая задача ui-ux-designer до E6-SCREENS-3; альтернатива — Help временно только с «Диагностикой».
2. message с ПК: на экране показывать, в экспорт не выгружать (рек.).
3. ios-screens.md:180-184 — переключатель языка противоречит решению; привести документ в UX-VERIFY.

### E6-SCREENS-3 — итог (2026-11-29)
Код fa80d52. QA: ПРИНЯТО (10/10, CI зелёный: swift test 79/79, Debug+Release). Security: не блокирует.
Отложено в задание E6-SCREENS-3-FIX (ios-developer, мелкое):
- S3-1 (Low): PCController.forget() — очищать diagnostics.
- S3-2 (Low): DiagnosticsReport — capabilities по каталогу известных команд, прочие → other=N, лимит 200; feature/state по белому списку из ErrorPresentation.
- S3-3 (Info): DiagnosticsView — prefix(500) для message и имени ПК.
- QA: тесты bannerText(.pro) и clearLimitNotice при появлении тестовой цели приложения.
Для UX-VERIFY: help.connect/permissions/offline/pro(.body), diag.title, more.settings, more.help, settings.language.note (переписать без переключателя), вычитка новых EN-ключей (state.*, banner.*, wake.*, screen.*, touchpad.*, automations.*, history.*, diag.*), ios-screens.md:180-184 и :262-267.

## E6-STRINGS-FIX и E6-ACC-1 — полные блоки (code-architect, 2026-11-29)
Порядок: E6-STRINGS-FIX → QA → (security коротко по S3-2) → E6-ACC-1 → QA → security-auditor. Параллельно не запускать (общий Localizable.xcstrings).

```
ЗАДАНИЕ E6-STRINGS-FIX: вычитка строк iOS (UX-VERIFY) и мелкие правки диагностики S3-1..S3-3
Исполнитель: ios-developer
Файлы:
- изменить: ios/NexusPC/Siri/Localizable.xcstrings; ios/NexusPC/Views/HelpView.swift; ios/NexusPC/Views/SettingsView.swift (только если не соответствует п.3); ios/NexusPC/Views/DiagnosticsView.swift; ios/NexusPC/ViewModels/PCController.swift (forget() и места передачи аргументов touchpad/automations .error.permission); ios/NexusPC/Views/TouchpadView.swift, AutomationsView.swift (только вызов ключей без аргумента); ios/NexusKit/Sources/NexusKit/DiagnosticsReport.swift; ios/NexusKit/Tests/NexusKitTests/DiagnosticsReportTests.swift
- только читать: docs/design/ios-strings-review.md (разделы 1–3); docs/design/ios-screens.md 8.2, 8.3, 10; ios/NexusKit/Sources/NexusKit/ErrorPresentation.swift (известные feature/state); windows/Nexus.Tray/Strings*.resx (названия пунктов трея)
Сделать:
1. Внести правки раздела 1 docs/design/ios-strings-review.md в Localizable.xcstrings (EN и RU). Для rgb.leds и rgb.applied сделать plural variations. touchpad.error.permission %@ и automations.error.permission %@ заменить ключами без аргумента и убрать передачу аргумента в коде.
   ИСПРАВЛЕНИЕ к документу: пункт меню трея называется «Lighting (OpenRGB)…» / «Подсветка (OpenRGB)…» (как в Strings*.resx), а не «Set Up Lighting». Во всех строках, которые ссылаются на этот пункт, использовать это название.
2. Добавить ключи раздела 2 (help.connect/permissions/offline/pro и .body). В HelpView показать 4 статьи над строкой «Диагностика»: NavRow → экран с заголовком help.<id> и текстом help.<id>.body, Dynamic Type, lineLimit(nil). Строку поддержки не добавлять.
3. SettingsView сверить с разделом 3: переключателя языка нет; есть settings.language.note и кнопка settings.language.openSystem (UIApplication.openSettingsURLString). Текст note — по документу.
4. S3-1: PCController.forget() очищает diagnostics (и lastError, если он ещё не очищается).
5. S3-2: в DiagnosticsReport capabilities выводятся только по каталогу известных имён (статический Set в DiagnosticsReport: команды протокола v1 и маркеры вроде entitlements.v1). Остальные не выводятся по имени: добавляется строка «other=N». Вход обрезается до 200 элементов до обработки. details.feature и details.state выводятся только по белому списку значений, известных ErrorPresentation; иначе — «feature=other» / «state=other».
6. S3-3: в DiagnosticsView entry.message и имя ПК показываются через prefix(500) (Text(verbatim:)).
Не трогать: протокол v1, shared/**, windows/**; NexusConnection, AgentHello, SectionAccess, ErrorPresentation (только читать); MoreView; логику потока экрана, питания, ввода; хранение журнала (только память); экраны аккаунта (E6-ACC-1).
Критерии приёмки:
1. В строках приложения (EN и RU) нет «PowerShell», путей «C:\», слов «трей»/«tray», «H.264», «JPEG»; RU и EN совпадают по смыслу; пункт трея везде называется «Lighting (OpenRGB)…» / «Подсветка (OpenRGB)…», «Set Up Lighting» нигде нет.
2. rgb.leds и rgb.applied — plural variations в EN и RU (RU: one/few/many/other).
3. Help показывает 4 статьи и «Диагностику», строки поддержки нет.
4. После forget() журнал диагностики пуст.
5. Отчёт: неизвестная capability не выводится по имени, есть other=N; больше 200 capabilities не ломают отчёт; неизвестные feature и state дают other.
6. message и имя ПК в DiagnosticsView не длиннее 500 символов.
7. swift test --package-path ios/NexusKit зелёный; сборки iOS Debug и Release в CI зелёные.
Тесты:
- DiagnosticsReportTests: (а) capabilities {известная, "evil.10.0.0.1"} → известная по имени, «other=1», строки с IP нет; (б) 1000 capabilities → не больше 200 учтено; (в) details.feature="C:\x", state="zzz" → feature=other, state=other; (г) прежние тесты зелёные.
- swift test --package-path ios/NexusKit; CI ios.yml.
- Ручная проверка у владельца: RU/EN, статьи Help при AX5.
Зависит от: E6-SCREENS-3 (принят, fa80d52); UX-VERIFY (a1561a7)
```

```
ПЕРЕДАЧА В QA E6-STRINGS-FIX
Изменённые файлы: <пути>
Что проверить: критерии приёмки 1–7 задания E6-STRINGS-FIX; особо п.1 (grep по Localizable.xcstrings на «Set Up Lighting», «PowerShell», «C:\\», «трей», «H.264», «JPEG») и п.5 (тесты отчёта); затем security-auditor коротко по DiagnosticsReport.swift (закрытие S3-2)
Запущено: swift test --package-path ios/NexusKit — <результат>; сборка Debug и Release — <ссылка на CI>
Не запускалось: ручная проверка RU/EN и AX5 — у владельца
```

```
ЗАДАНИЕ E6-ACC-1: экраны аккаунта iOS A1–A6 на интерфейсе AccountService (без сети)
Исполнитель: ios-developer
Файлы:
- новые: ios/NexusKit/Sources/NexusKit/AccountService.swift (протокол, модели, ошибки); ios/NexusKit/Sources/NexusKit/AccountForms.swift (нормализация и проверка форм, чистые функции); ios/NexusKit/Sources/NexusKit/FakeAccountService.swift (детерминированный фейк со сценариями); ios/NexusKit/Tests/NexusKitTests/AccountFormsTests.swift; ios/NexusKit/Tests/NexusKitTests/FakeAccountServiceTests.swift; ios/NexusPC/ViewModels/AccountModel.swift (@Observable, состояние экранов); ios/NexusPC/Views/Account/SignInView.swift (A1), VerifyEmailView.swift (A2), ResetPasswordView.swift (A3), TotpView.swift (A4 и включение 2FA), AccountView.swift (A5), SecurityView.swift (A6); ios/NexusPC/Views/DesignSystem/FormFields.swift (FormField, CodeField, WarningBlock)
- изменить: ios/NexusPC/Views/MoreView.swift (строка Account первой, комментарий :2-3); ios/NexusPC/Siri/Localizable.xcstrings (ключи раздела 4 docs/design/ios-account.md для A1–A6, EN и RU); ios/NexusPC/Views/DesignSystem/DesignSystemPreviews.swift (превью новых компонентов)
- только читать: docs/design/ios-account.md разделы 2.1–2.7, 3, 4, 5; docs/design/navigation.md раздел 4 (тексты onboarding.account.*); docs/design/error-texts.md раздел 4; docs/design/foundations.md; docs/BACKEND.md (коды ошибок auth.required, reauth.required, rate.limited, internal)
Сделать:
1. AccountService (NexusKit, public protocol, async throws, без UIKit, без URLSession): signUp(email,password); signIn(email,password) → .signedIn | .needsTotp | .needsEmailConfirmation; verifyTotp(code); signInWithApple(identityToken, nonce); resendConfirmation(email); checkEmailConfirmed(); requestPasswordReset(email); setNewPassword(token,password); changePassword(current,new); beginTotpEnrollment() → (otpauthURI, secret); confirmTotpEnrollment(code); disableTotp(code); signOut(); signOutEverywhere(); currentAccount() → AccountSnapshot? (email, signInMethod: .password | .apple, plan по entitlementState: active/grace → Pro, expired/revoked/none → Free, totpEnabled, fetchedAt). Ошибки: enum AccountError { credentials, signUpFailed, weakPassword, totpInvalid, emailNotConfirmed, offline, rateLimited(retryAfter), appleFailed, appleCancelled, authRequired, internal }. Токены и сессии в протоколе не раскрываются.
2. FakeAccountService: сценарии, которые задаются в init (успех, credentials, signUpFailed, weakPassword, needsTotp, totpInvalid, needsEmailConfirmation, offline, rateLimited, appleCancelled, appleFailed, internal), с задержкой для состояния загрузки. Используется в превью, тестах и как реализация по умолчанию в приложении, пока нет E6-ACC-1b. В Release-сборке: если реальной реализации нет, строка Account в More не показывается (флаг AccountFeature.isAvailable = false), чтобы в сборку не попал фейк, видимый пользователю. В Debug — показывается с фейком.
3. AccountForms (public, чистые функции): normalizeEmail (trim, lowercased доменной части, без изменения локальной части), isPlausibleEmail (одна @, непустые части, точка в домене, без пробелов); passwordProblem(password) → nil | .tooShort (< 8) — правило как в подсказке «Не меньше 8 символов»; passwordsMatch; normalizeTotp (оставить цифры, ровно 6). Кнопки отправки выключены, пока поле пусто (таблица 2.2).
4. Экраны A1–A6 строго по ios-account.md 2.2–2.7: Sign in with Apple первой кнопкой (SignInWithAppleButton, не меньше остальных); вызов идёт в AccountService.signInWithApple; entitlement Sign in with Apple и настройки подписи не добавлять. Нейтральные ошибки: неверная почта или пароль — один текст account.error.credentials; занятая почта — account.error.signUpFailed + «Войти»; сброс пароля — всегда один ответ. A2: «Отправить письмо снова» выключена на 60 с с обратным отсчётом. A4: одно поле .oneTimeCode, автоотправка при 6 цифрах, неверный код очищает поле и объявляется VoiceOver; резервные коды не обещать. A5: почта показывается только здесь; офлайн — последние почта и тариф с account.cachedAt, строки «Войти на ПК», «Мои устройства», «Pro» в ACC-1 НЕ добавлять (это E6-ACC-2/3); «Выйти» — confirmationDialog из 2.6, выход не трогает PairedPC, KeychainStore и DeviceIdentity; «Удалить аккаунт» в ACC-1 не добавлять (E6-ACC-3). A6: изменить пароль, 2FA вкл/выкл (секрет .privacySensitive(), группы по 4, «Скопировать ключ»), «Выйти на всех устройствах» с текстом «ПК не отвязываются». Для пользователя Apple «Изменить пароль» не показывать.
5. Компоненты FormField, CodeField, WarningBlock по разделу 3 (WarningBlock только как компонент + превью; используется в ACC-2/3).
6. Ссылки условий и конфиденциальности, {SUPPORT_URL}: берутся из конфигурации (Info.plist ключи NexusTermsURL, NexusPrivacyURL, NexusSupportURL). Если значения нет, ссылка не показывается. Домены, URL и цены в коде не хардкодить.
7. Доступность по разделу 5: порядок фокуса A1, подписи полей, объявление ошибок, AX5 без обрезки (lineLimit(nil), один столбец), области касания ≥ 44 pt.
8. Все тексты — ключи EN и RU из раздела 4; кириллицы в строковых литералах Swift нет.
Не трогать: протокол v1, shared/**, windows/**, backend/**; сопряжение, PairingFlowView, QRScannerView, KeychainStore, DeviceIdentity, Secure Enclave; Bundle ID, entitlements, подпись, project.yml capabilities; NexusPCApp и первый запуск (онбординг — E6-NAV, отдельно); экраны A7–A10; PCController, кроме чтения; DiagnosticsReport; новые зависимости SPM (запрещено, D10).
Критерии приёмки:
1. Все состояния таблицы 2.2 (A1) и состояния A2–A6 воспроизводятся в превью или в Debug через сценарии FakeAccountService.
2. В A1 нет кнопки «Пропустить» / «Позже» (первый запуск в это задание не входит).
3. В ios/** нет сетевых вызовов к серверу аккаунтов (grep URLSession/supabase/auth/v1 в новых файлах ничего не находит); новых SPM-зависимостей нет.
4. Release: строка Account в More не показывается, пока AccountFeature.isAvailable == false; Debug — показывается.
5. Ошибки входа, регистрации и сброса не раскрывают, существует ли аккаунт.
6. Выход (обычный и «на всех устройствах») не меняет список сопряжённых ПК (проверено тестом на фейке и чтением кода).
7. Dynamic Type AX5 без обрезки; порядок VoiceOver на A1 по разделу 5; поля паролей и секрет TOTP — .privacySensitive().
8. Все новые ключи есть в EN и RU; кириллицы в литералах нет.
9. swift test --package-path ios/NexusKit зелёный; сборки iOS Debug и Release в CI зелёные.
Тесты:
- AccountFormsTests: normalizeEmail (" A@B.COM " → "A@b.com"), isPlausibleEmail (пусто, без @, две @, пробел, без точки в домене → false), passwordProblem (7 символов → tooShort, 8 → nil, Unicode считается по символам), passwordsMatch, normalizeTotp ("123 456" → "123456", 5 и 7 цифр → nil).
- FakeAccountServiceTests: каждый сценарий даёт ожидаемый результат или ошибку; signOut не вызывает методов хранилища сопряжений (подставное хранилище).
- swift test --package-path ios/NexusKit; CI ios.yml (Debug и Release).
- Ручная проверка у владельца: RU/EN, AX5 на iPhone SE, VoiceOver A1, лист Sign in with Apple (ожидаемо ошибка без entitlement → account.error.apple).
Зависит от: E6-STRINGS-FIX (общий Localizable.xcstrings); E5-5 (принят). Боевой клиент — E6-ACC-1b (после стенда и решения по зависимости), не входит.
```

```
ПЕРЕДАЧА В QA E6-ACC-1
Изменённые файлы: <пути>
Что проверить: критерии приёмки 1–9 задания E6-ACC-1; особо п.3 (нет сети и SPM-зависимостей), п.4 (фейк не виден в Release), п.5 (нейтральные ошибки), п.6 (выход не трогает сопряжения); затем security-auditor по AccountService.swift, AccountModel.swift, SignInView.swift, SecurityView.swift (privacySensitive, утечки в логах)
Запущено: swift test --package-path ios/NexusKit — <результат>; сборка Debug и Release — <ссылка на CI>
Не запускалось: ручная проверка RU/EN, AX5, VoiceOver, лист Apple — у владельца; боевой вход — нет сервера (E6-ACC-1b)
```

НУЖНО РЕШЕНИЕ (владелец; не блокирует ACC-1):
1. Барьер аккаунта при первом запуске (navigation.md:126 vs офлайн/уже сопряжённые/нет сервера/App Review 5.1.1). Рек.: в ACC-1 нет; в E6-NAV — только чистая установка без сопряжений и только при боевом AccountService; при сопряжённом ПК — без барьера; офлайн — onboarding.account.offline с «Повторить».
2. Клиент GoTrue для E6-ACC-1b. Рек.: свой тонкий REST-клиент на URLSession (~300–500 строк), без supabase-swift; сессия в Keychain.
3. Sign in with Apple — подключать вместе с Apple Developer Program (последний этап); тогда же oauth Apple со свежестью 300 с в delete-account.

### E6-STRINGS-FIX — QA: НЕ ПРИНЯТО (8ce7b53), критерий 5. Остальное принято, CI зелёный (82 теста).

```
ЗАДАНИЕ E6-STRINGS-FIX-2: белый список feature/state в DiagnosticsReport по реальным идентификаторам
Исполнитель: ios-developer
Файлы:
- изменить: ios/NexusKit/Sources/NexusKit/DiagnosticsReport.swift; ios/NexusKit/Tests/NexusKitTests/DiagnosticsReportTests.swift
- только читать: docs/API.md:206-221; windows/Nexus.Core/Entitlements/PlanPolicy.cs:14-60; ios/NexusKit/Sources/NexusKit/ErrorPresentation.swift; ios/NexusPC/Siri/Localizable.xcstrings (ключи pro.feature.*.body)
Сделать:
1. knownFeatures = ["automations","files","files.unlimited","monitoring.extended","profiles","rgb.sync","screen.video"].
2. knownStates = ["none","active","grace","expired","revoked"] (значения entitlementState из docs/API.md:219).
3. Тест testRealFeatureIdsArePrintedByName: для каждого id из п.1 в отчёте есть "feature=<id>"; конструктор DiagnosticsEntry — как в соседних тестах файла.
4. Тест: для каждого из пяти состояний п.2 в отчёте есть "state=<s>"; неизвестное → state=other (существующий тест сохранить).
Не трогать: всё остальное; формат отчёта; прочие файлы.
Критерии приёмки:
1. Реальные feature id и состояния выводятся по имени; неизвестные → other.
2. swift test --package-path ios/NexusKit зелёный; CI ios.yml зелёный.
Тесты: DiagnosticsReportTests (п.3, п.4); CI ios.yml.
Зависит от: E6-STRINGS-FIX (8ce7b53)
```

### E6-STRINGS-FIX — ПРИНЯТО QA (a8c72c0, CI 84/84). Security: S3-1..S3-3 закрыты; Info: prefix(200) от Set — недетерминирован (при желании sorted() до обрезки). Следующее: E6-ACC-1.

### Решения владельца 2026-11-29 (все по рекомендациям)
1. Барьер аккаунта: в ACC-1 нет; в E6-NAV — только чистая установка без сопряжений и только при боевом AccountService; при сопряжённом ПК — без барьера; офлайн — onboarding.account.offline с «Повторить», без «Пропустить».
2. E6-ACC-1b: свой тонкий REST-клиент GoTrue на URLSession, без supabase-swift; сессия в Keychain (аудит security-auditor).
3. Sign in with Apple — вместе с Apple Developer Program (последний этап); тогда же oauth Apple со свежестью 300 с в delete-account.
4. files.send.hint — текст исполнителя принят («Фото и видео iPhone преобразуются в форматы, которые открываются в Windows»).
5. Info prefix(200) от Set — не исправлять отдельно; при случае добавить sorted() в следующую iOS-задачу.

### E6-ACC-1 — ПРИНЯТО QA (eac5b7f; часть файлов попала в a82708d по ошибке главной сессии), CI зелёный. Security: не блокирует.
Хвосты в ближайшую iOS-задачу (E6-ACC-1b или попутно):
- ACC-S1 (Low): CodeField (FormFields.swift:192-200) — .privacySensitive().
- ACC-S3 (Info): FakeAccountService — #if DEBUG или отдельный target до боевого сервиса; QA: strings Release-бинаря без «FakeAccountService».
- DiagnosticsReport: sorted() перед prefix(200).
- ACC-1b: точка входа A3 шаг 2 (ссылка из письма), тексты «ссылка устарела» сверить с BACKEND.md.
- ACC-2: account.legal — отдельные ключи вместо разбиения по « · ».
- ACC-3: строка pro.grace на A5 (нужен validUntil в AccountSnapshot).
- Вычитка ui-ux-designer: account.plan.free/pro, account.security.password.done, account.totp.disable.action, account.totp.setup.continue/qr/copied, common.warning.
- Info.plist NexusTermsURL/NexusPrivacyURL/NexusSupportURL — когда будут URL (владелец/release-manager).

### SEC-REBIND — ВЕРДИКТ (security-auditor, 2026-11-29)
РАЗРЕШЕНО С УСЛОВИЯМИ, рекомендован вариант A: `rebind: bool` только в ответе ok describe.
Условия для BE-2: (1) rebind = (prev_key_spki is not null) в том же UPDATE…RETURNING, без join с my_pcs/pc_keys; (2) code.invalid/rate.limited не меняются побайтно; (3) нет bool в Edge → 500 `bad describe row`; (4) docs/API.md: поле + «снимок на момент start, consume перепроверяет»; (5) не логировать rebind, userCode/хэш, displayName.
Тесты BE-2: первая привязка → false; перепривязка → true; после pc_release → code.invalid; описан true → release/consume другого → consume = code.invalid; чужой/просроченный/одобренный → code.invalid без rebind, тело побайтно; нет pcId/user_id в ответе. Плюс: approve‖insert ПК параллельно (19 ПК → ровно одна до 20, вторая pcs.limit; advisory-lock hashtextextended(uid,20261123)); approve чужого ПК при 20 → pcs.limit, код остаётся действующим; свой ПК при 20 → ok.
НУЖНО РЕШЕНИЕ владельца: (1) A или B (B: `self` по my_pcs, может устареть); (2) отдельная задача: предупреждение на ПК перед перепривязкой и уведомление старого владельца (Windows+Edge).
Решение владельца 2026-11-29: вариант A. Предупреждение на ПК — отдельная задача:
- W-REBIND-WARN (windows-developer + backend, после BE-2; полный блок у code-architect): перед перепривязкой ПК к другому аккаунту Tray показывает предупреждение «ПК будет отвязан от текущего аккаунта»; прежний владелец получает уведомление (способ — решает владелец по плану архитектора). Не входит в BE-2.

### BE-2 — ПРИНЯТО QA (2026-11-29)
SQL 312/312 (52_describe_rebind 20, race 10), TS 84/84. Хвосты:
- [ЗАКРЫТО, главная сессия] docs/API.md: поле rebind не описано (охранник не пустил backend-developer). Текст готов в отчёте BE-2: «Ответ {displayName, requestedAt, rebind} … rebind — снимок на момент start, consume перепроверяет; только в ok; pcId, ключей и user_id нет». Закрыть до E6-ACC-2.
- НУЖНО РЕШЕНИЕ: при consume перепривязки другие живые коды того же ПК остаются действующими (второй одобренный код может перепривязать ПК к своему аккаунту). Аннулировать их при consume? — отдельная задача, security-auditor + владелец.
Решение владельца 2026-11-29: docs/API.md внесён главной сессией. Аннулирование кодов — отдельная задача:
- SEC-CODES-REVOKE (анализ security-auditor → блок code-architect → backend-developer → QA): при успешном consume аннулировать остальные живые коды того же ПК (pc_login_codes), чтобы второй одобренный код не мог перепривязать ПК. Учесть гонку двух consume, неразличимость code.invalid, тесты в 50/52 и race_tests.

### SEC-CODES-REVOKE — ВЕРДИКТ (security-auditor, 2026-11-29)
Угроза Low/Medium (дыра: перепривязка тем же ключом — одобренный код B после consume A уводит ПК к approver B). Рекомендация: (a) обязательно.
Условия для BE-3: в pc_login_consume на пути ok, после проверок привязки (~:425) и до pc_issue_refresh, под тем же pc_lock: `update pc_login_codes set expires_at = now() where pc_id = c.pc_id and id <> c.id and consumed_at is null and expires_at > now();`. Не гасить на pcs.limit/pending/slow_down/code.invalid. Новых статусов нет, порядок блокировок (pc_lock → строка кода) не менять. Новая миграция create or replace, гранты сохранить, комментарий :323-328 обновить. docs/API.md (pc-login-consume): «успех аннулирует прочие коды ПК» — вносит главная сессия.
Тесты: 50 — A,B одобрены разными, consume A ok → consume/describe/approve B = code.invalid, ПК у approver A, refresh жив; pcs.limit на A → B жив; коды другого pc_id не затронуты. 52 — describe погашенного = как истёкший. race_tests — race_two_codes: N параллельных consume A и B → ровно один ok, одна строка my_pcs, одна семья refresh.
НУЖНО РЕШЕНИЕ: добавить ли (b) — start гасит прежние живые коды ПК (один живой код; минус — ложные code.invalid при повторном QR).

### BE-3 (SEC-CODES-REVOKE, вариант a) — ПРИНЯТО QA (2026-11-29)
Миграция 000013: при ok прочие живые коды ПК гасятся expires_at='-infinity' (now() давал гонку двух consume — исправлено в BE-3-FIX). SQL 326 ×10 прогонов, TS 84/84. docs/API.md (pc-login-poll) обновлён главной сессией.
Хвосты: (необяз.) усилить code_ttl_5_min — нефинитные только '-infinity'; новый код/аналитика по pc_login_codes.expires_at должны учитывать '-infinity'. Миграции 000012-000013 в облако — с деплоем Edge describe (владелец).

### W-REBIND-WARN — план (code-architect, 2026-11-29)
Вывод: ПК локально не знает о серверной привязке (локальное «Отвязать» не освобождает ПК на сервере), поэтому Tray берёт флаг из ответа pc-login-start. Протокол v1 не меняется.
Порядок: BE-4 → QA → security-auditor → W-REBIND-WARN → QA; позже iOS-показ событий (после экрана ui-ux-designer).
- BE-4 (backend-developer): новая миграция — pc_login_start возвращает rebind = (prev_key_spki is not null); таблица account_events(user_id, kind='pc.rebound', pc_display_name, created_at), RLS select только своих, запись только из pc_login_consume в ветке old_user <> approved_by (прежнее display_name, без данных нового владельца); очистка >90 дней в cleanup; каскад при удалении аккаунта. pc-login-start/index.ts: поле rebind, не bool → 500 `bad start row`. Не логировать rebind/userCode/display_name. Тесты в backend/tests/ts/pc_login.test.ts.
- W-REBIND-WARN (windows-developer): AccountClient читает необязательный rebind (нет/не bool → false); AccountLoginModel.Rebind; AccountForm в Pending показывает TrayText.AccountRebindWarning (EN/RU), без модального окна. Тесты AccountClient/AccountLoginModel/TrayText.
- docs/API.md: rebind в ответе start и account_events — главная сессия.
Ограничение: rebind в start = «ПК привязан к какому-то аккаунту» (возможно к тому же); точное «к другому» видит только телефон через describe.rebind.
НУЖНО РЕШЕНИЕ владельца:
1. Способ уведомления: A — account_events + показ в iOS (рек.); B — email (SMTP/сервис, новая зависимость); C — push (после Apple Developer Program); D — не уведомлять.
2. iOS сейчас не показывает describe.rebind — включить в E6-ACC-2 (рек.) или отдельным заданием.
Решение владельца 2026-11-29: (1) вариант A — account_events + показ в iOS (Tray-текст с «владелец получит уведомление»); (2) describe.rebind на телефоне — в E6-ACC-2.
Следующее: BE-4 (блок выше, у code-architect) → QA → security-auditor → W-REBIND-WARN → QA → docs/API.md (главная сессия). iOS-показ account_events — позже, после экрана ui-ux-designer.

### E5-3 — решения владельца 2026-11-29
1. Ссылки из писем: nexuspc://auth/confirm|reset + PKCE (до домена/ADP). Владелец в облаке: redirect URL nexuspc://auth/*, MFA TOTP, подтверждение почты.
2. Тариф на iPhone: чтение subscriptions по RLS + локальный AccountPlanResolver.
3. «Я подтвердил(а)»: пароль в памяти actor ≤ 15 мин (не Keychain).
4. URL/anon-ключ — build settings NEXUS_ACCOUNT_URL / NEXUS_ACCOUNT_ANON_KEY (пусто в репо; секреты CI — release-manager позже). pro.grace/validUntil → E6-ACC-3.
E5-3 запущен (ios-developer).

### E5-3 — ПРИНЯТО (74e8f42 + a10f3e8)
QA: ПРИНЯТО, CI ios.yml зелёный (run 46292195019). strings Release не проверен (артефакт недоступен прокси) — предложено: шаг в ios.yml (release-manager).
Security: блокирующих нет. Хвосты (E5-3-SEC, ios-developer, до включения реального NEXUS_ACCOUNT_URL):
- M1 гонка refresh ↔ signOut (счётчик поколений + тест «signOut во время refresh»);
- M2 сброс пароля при 2FA → insufficient_aal показывается как «ссылка истекла» — НУЖНО РЕШЕНИЕ (код TOTP после ссылки / «обратитесь в поддержку»);
- L1 срок pendingSession/recovery в памяти; L2 Apple+2FA — logout aal1 перед throw; I3 redacted description у TotpEnrollment; I2 — проверить resend+PKCE на стенде.
docs/IOS.md (+15 строк от исполнителя, вне зоны) — патч в scratchpad, ждёт решения владельца.

### Решения владельца 2026-11-29 (E6-NAV-2 и хвосты E5-3)
1. nexuspc://pair на шагах 1–2 онбординга — игнорировать; на 3–4 принимать.
2. «Повторить» на шаге 2 офлайн — повтор последнего действия формы, иначе refresh.
3. M2: сброс пароля при 2FA — после ссылки запросить TOTP-код (aal2), затем PUT /user (в E5-3-SEC; тексты — ui-ux-designer). Apple+2FA — пока отказ + logout aal1 (L2), полноценно — на этапе Apple Developer Program.
4. docs/IOS.md (+15 строк) принят; DOWNLOAD_URL = https://github.com/Narek814/nexus-pc/releases; шаг strings Release на FakeAccountService в ios.yml — release-manager (отдельно).
Порядок: E6-NAV-2 → QA → E5-3-SEC (общий AccountModel.swift, последовательно) → E6-ACC-2.

### Облачный проект Supabase (владелец 2026-11-29)
nexus-pc = ref rwpzdqxsjlswrjjjaqlz, регион ap-northeast-1 (остаётся), Postgres 17; пустой (нет миграций/функций). Советник: public.rls_auto_enable() SECURITY DEFINER доступна anon/authenticated — закрыть revoke отдельной миграцией.
Владелец: без отдельного разрешения не деплоить/не мигрировать/не менять Auth; не коммитить и не пушить без разрешения.
План привязки: аудит миграций под PG17 + RLS subscriptions → ветка Supabase → основная база + revoke → секреты ENT_ISS/ENT_KID/ENT_SUB_KEY (вводит владелец) → 7 Edge-функций вместе → iOS build settings (release-manager) → ручная проверка. Auth вручную: Redirect nexuspc://auth/*, Confirm email, MFA TOTP, пароль ≥8 + leaked protection, свой SMTP к релизу, Apple — позже.

### BE-DEPLOY-PREP — решения владельца 2026-11-29
Облачный проект «Nexus PC», ref uiaqkoqpubbudjnuhkvk, eu-west-1, PG 17.12, пустой. Проверено чтением: postgres/service_role rolbypassrls=true; legacy anon активен + sb_publishable; владелец rls_auto_enable = postgres. Auth вручную: Redirect URL nexuspc://auth/* добавлен владельцем.
Задание backend-developer (после E6-NAV-2): verify_jwt=false для всех 7 функций в config.toml; миграция 000015 revoke rls_auto_enable (текст в аудите); account_events force RLS + revoke from public; config.toml major_version 17 + прогон tests/sql; Франкфурт → Ирландия в docs. Затем QA. Деплой — только с отдельного «да» владельца.

### E6-NAV-2 — ПРИНЯТО (af26e7f)
QA: ПРИНЯТО, CI ios.yml зелёный (run 46296290147). Хвосты (в E5-3-SEC или отдельно, ios-developer): RootTabView.swift:55 — при isLive и account == nil барьер обходится (assert/гарантия). НУЖНО РЕШЕНИЕ владельца: онбординг после выхода из аккаунта без ПК — только после перезапуска; «Назад» с шага 2 на шаг 1. Ручная проверка на iPhone: офлайн шаг 2, AX5, VoiceOver, Reduce Motion, ShareLink, ссылка из письма на шаге 2.
Примечание: af26e7f закоммичен и отправлен до QA не главной сессией (вероятно, автоматически при перезапуске контейнера).
Решения владельца по E6-NAV-2 (2026-11-29): (1) после выхода из аккаунта без ПК онбординг возвращать сразу (без перезапуска) — в E5-3-SEC; (2) «Назад» с шага 2 на шаг 1 — не нужна.

### BE-DEPLOY-PREP — ПРИНЯТО (QA)
verify_jwt=false ×7, миграция 000015 (rls_auto_enable revoke + account_events FORCE RLS), major_version 17, тест 56 (358/358 на PG16). Legacy JWT-ключи НЕ отключать (функции шлют service_role как Bearer).
Хвосты: (а) release-manager — ci.yml:55-76 backend-sql перевести на PostgreSQL 17 + комментарий :59 (НУЖНО РЕШЕНИЕ: только 17 или 16+17; рек. только 17); (б) backend-developer — в тест 56 проверка прав service_role на account_events.
Регион в docs/COMMERCIAL_PLAN.md и E5-PLAN.md исправлен на Ирландию (решение владельца).
Деплой — по шагам аудита, каждый шаг с «да» владельца: проверить legacy service_role не отключён → db push 000001–000015 → advisors/cron.job/has_function_privilege → секреты (вводит владелец) → 7 функций → пробный вход ПК → URL/ключ в клиенты.

### E5-3-SEC — ПРИНЯТО (7606bf0 + 7635421)
QA: ПРИНЯТО, CI ios.yml run 46299498493 (workflow_dispatch), 165 тестов, Debug/Release собраны. D1 (challenge 401 при сбросе стирал сохранённую сессию) исправлен. Тексты account.reset.totp.* утверждены владельцем и внесены в docs/design/ios-account.md.
Ручная проверка на iPhone (владелец): сброс по ссылке при 2FA; аккаунт A + ссылка сброса B; онбординг после выхода/истечения без ПК.
Примечание: ios.yml не запускается push в claude/*; запуск вручную (workflow_dispatch) разрешён владельцем.
Дальше: деплой backend по шагам (каждый с «да» владельца) → E6-ACC-2 (describe.rebind) → QA.

### Деплой backend — ход (2026-11-29, с «да» владельца на каждый шаг)
Шаг 1 ✅ legacy JWT-ключи активны (anon disabled=false; service_role отключается только вместе с ним). Проект ACTIVE_HEALTHY, PG 17.12.
Шаг 2 ✅ 14 миграций (000001–000015) применены через MCP apply_migration по одной, без ошибок. Сверка: md5 тел всех 23 функций public = файлы репо; фильтры *_display_name_printable идентичны и блокируют U+200B. В 000002 буквальные спецсимволы записаны как \uXXXX (как в 000005), смысл тот же.
Внимание: версии в supabase_migrations.schema_migrations — время применения, не имена файлов. Перед первым `supabase db push` из CLI нужен `supabase migration repair` (или правка версий) — отдельное решение владельца.
Шаг 3 ✅ (только чтение): cron nexus-cleanup */10 активен; RLS+FORCE на всех 10 таблицах; authenticated EXECUTE только pc_login_describe/approve, pc_release; anon — ничего; rls_auto_enable закрыта. Советник: WARN authenticated SECURITY DEFINER ×3 — по замыслу; perf auth_rls_initplan ×6 и 2 FK без индекса (pc_login_codes described_by/approved_by) — позже миграция backend-developer (не блокирует).
Шаг 4: решение владельца — ENT_ISS = https://uiaqkoqpubbudjnuhkvk.supabase.co (сменить при переходе на домен вместе с выпуском агента). 7 секретов вводит владелец: CODE_HASH_PEPPER, REFRESH_HASH_PEPPER, REFRESH_DERIVE_KEY, ENT_SUB_KEY, ENT_KID, ENT_SIGNING_KEY_PKCS8_B64, ENT_ISS. Открытый ключ ent_pub.pem + ENT_KID + ENT_ISS → Windows-агенту (задача windows-developer позже).
Шаг 4 ✅ секреты введены владельцем (7 имён; значения не видны; проверка — шаг 6).
Шаг 5 ✅ 7 Edge-функций развёрнуты через MCP deploy_edge_function, verify_jwt=false, все ACTIVE v1 (_shared/* в комплекте каждой). Контейнер не достаёт до *.supabase.co (прокси 403) — живую проверку делает владелец (POST pc-unlink без JWT → ожидается 401 auth.required; 500 internal = секреты неверны).
Внимание: при правке backend/supabase/functions/** функции нужно разворачивать заново (лучше — workflow с supabase CLI, release-manager позже).
Шаг 6 ✅ (владелец): POST pc-unlink без JWT → 401 auth.required (функции и секреты в порядке).
REL-BE-CI (b6f94ac + bf7dd89): PG17 в backend-sql, проверка FakeAccountService в Release, NEXUS_ACCOUNT_* из секретов (installer — только Agent; ios.yml — с разрешения владельца, + сверка URL в Info.plist), backend-deploy.yml (ручной, environment production). QA статически ПРИНЯТО; CI на черновом PR Narek814/nexus-pc#11 (только CI, не сливать). Секреты и окружение production заведены владельцем.
Дальше: windows-developer (ждёт ent_pub.pem; ENT-2-ограничение — НУЖНО РЕШЕНИЕ) → пробный вход ПК → E6-ACC-2. Хвост backend-developer: run_sql_tests.sh:6 PG16 → 17.
REL-BE-CI — ПРИНЯТО QA окончательно (82430d3: PG 17.12, SQL 358, TS 86, .NET win 1334, iOS 165, installer ok, секреты ***). W-ENT-KEY — ПРИНЯТО (82430d3).
Шаг 7 ✅ пробный вход ПК (владелец, 2026-11-30): отладочные агент+трей (self-contained, в Program Files — агент принимает только трей из установленного пути), pc-login-start → describe (PC-NAREK, rebind=false) → approve тестовым аккаунтом → вход выполнен, Free.
Уроки: (1) чат владельца маскирует длинные ключи при копировании (••••) — ключи брать через Get-Clipboard, не из текста; проверить, что секрет GitHub NEXUS_ACCOUNT_ANON_KEY не замаскирован (длина 208); (2) трей и агент — только self-contained; трей не из окна администратора.
Хвосты: release-manager — явное «ok» сверки URL в ios.yml, сверка anon-ключа (длина) в iOS и installer, обновить actions (Node 20); backend-developer — run_sql_tests.sh:6 PG16→17, тест 56 права service_role; позже миграция perf (initplan ×6, 2 FK-индекса).
Дальше: E6-ACC-2 (iOS: describe.rebind + подтверждение входа ПК по коду) — полный блок у code-architect → ios-developer → QA.

### UX-REBIND — ПРИНЯТО (7bc5880). Решение владельца 2026-11-30: текст rebind с «получит уведомление» оставить; экран account_events (pc.rebound) в iOS — спроектировать и сделать в E6 до релиза.
### E6-ACC-2a — ПРИНЯТО QA (6fab9cb + d84f9e3; CI 188 тестов, Debug/Release, Fake нет в Release). Security: без замечаний (Low/Info).
Хвосты: PCL-1 Low — запретить редиректы URLSession для всех запросов аккаунта (ios-developer, + тест 302); PCL-2 Low — displayName: на iOS вырезать Cc/Cf + lineLimit (сервер уже фильтрует *_display_name_printable — сверить длину); PCL-3 Info — pc-login-reject («Это не мой ПК» гасит код) — НУЖНО РЕШЕНИЕ, изменение протокола (рек.: позже); PCL-4 Info — FakeAccountService тип в Release (экземпляр только Debug). QA: PcLoginModel без тестов (rateLimited отсчёт, retry, сброс ошибки); CodeField пробел vs дефис — НУЖНО РЕШЕНИЕ (рек.: дефис вместе с 2b).
Ручная проверка на iPhone (Debug): 22222222/33333333/44444444/прочие; вставка с дефисом/NBSP; EN/RU, VoiceOver, AX5, офлайн; A1 при auth.required; живой вход с ПК.
Дальше: E6-ACC-2b (блок в .claude/handoff/E6-ACC-2-PLAN.md + отчёт code-architect; ios-developer) → QA; экран account_events (ui-ux-designer → ios).

### E6-ACC-2b — ПРИНЯТО QA (7604633 + ecb774d; CI ios.yml 46407371961: 219 тестов, Debug/Release, Fake нет в Release)
Решения владельца 2026-11-30: дефис XXXX-XXXX для кода ПК (TOTP — пробел); ThisPCView переиспользовать; «сопряжён здесь» только по pcId; порядок added_at asc; pc-login-reject — позже.
Сделано: A8 «Мои устройства» (listPcs/renamePc/unlinkPc, AccountError.pcNotFound), PCL-1 (без редиректов + тесты 302), PCL-2 (санитайзер, lineLimit(2)), RetryCountdown + тесты PcLoginFlow.
Хвосты: ui-ux-designer — ios-account.md 2.9 (переиспользование ThisPCView, только pcId, ключ account.devices.row, отказ ZWJ-эмодзи в имени); ios-developer — перенести AccountCodeFormat в NexusKit + тест дефиса (не блокер); security-auditor — по желанию (rename/unlink/редиректы).
Ручная проверка на iPhone (Debug): 3 ПК, значок сопряжения, rename ok/notfound/65 символов/RLO, удаление и повторное → Toast, offline/rateLimited/noPcs, XXXX-XXXX, EN/RU, VoiceOver, AX5; живой: список, rename, unlink реального ПК, повторный вход из трея.
- E6-ACC-2b security-auditor: без замечаний (ACC2b-1/2 Info, не делать); pc_release сверен главной сессией (delete … user_id = auth.uid()).
- E6-ACC-2c ПРИНЯТО QA (3526146; CI 46408581223: 224 теста, Debug/Release): AccountCodeFormat в NexusKit + 5 тестов; подсказка devices.rename.hint всегда видна (решение владельца); ZWJ-эмодзи и tag-флаги отклоняются (решение владельца); ios-account.md 2.9 приведён к коду (ui-ux-designer).
Дальше: экран account_events (ui-ux-designer → ios); хвосты release-manager/backend-developer — выше; ручная проверка на iPhone.

### E6-ACC-EVENTS — ПРИНЯТО QA + security (c179d52 спека UX-EVENTS, fc5fee0 код; CI ios.yml 46411398916: 239 тестов, Debug/Release, Fake нет в Release)
Решения владельца 2026-11-30: без отметки все события новые; отметка только локальная; push нет; security-auditor после QA.
Security: без замечаний. EV-1 Low (отметка сдвигается при загрузке A8a, не по onDisappear — допустимо), EV-2 Info (sub без проверки подписи — только ключ отметки), EV-3 Info (SHA-256(sub) в ключе UserDefaults — НУЖНО РЕШЕНИЕ, рек.: да, мелочь), EV-4 Info (обрезка имени ПК в тексте ~64 — НУЖНО РЕШЕНИЕ, рек.: да, lineLimit как в A8).
Хвост для E6-ACC-3: вызвать AccountModel.events.forget() после удаления аккаунта.
Ручная проверка на iPhone (Debug): eventRebound (баннер+бейдж «1» → открыть → исчезли, после перезапуска не вернулись), eventsMany («9+», событие без имени), eventsUnknownKind, offline, выход/вход, VoiceOver «Новое», AX5.
- E6-ACC-EVENTS-2 ПРИНЯТО QA (d162093; CI 46412418496: 242 теста, Debug/Release): EV-3 ключ отметки = SHA-256(sub), clearAll стирает и старые; EV-4 имя ПК в фразах обрезается до 64 скаляров с «…» (решения владельца 2026-11-30). После обновления события один раз снова «новые» (ключ сменился).

### E6-ACC-3 — ПРИНЯТО QA + security (3682fcc; CI ios.yml 46414969442: 258 тестов, Debug/Release, Fake нет в Release)
Решения владельца 2026-11-30: Apple-удаление — позже, отдельной задачей BE+iOS (свежий вход Apple ≤300 с), сейчас временный текст account.delete.apple.unavailable — БЛОКЕР РЕЛИЗА; серверный aal2 для delete-account — отдельная задача backend-developer → QA → security → деплой с «да».
Security: без замечаний. L1 (комментарий к wipeLocal на 401 свежего токена), L2 (QA-сценарий «обрыв после 200 → повтор»), L3 (очищать пароль при .credentials и уходе в фон); I1 — текст account.delete.keeps уже говорит, что сопряжения остаются.
Хвосты E6-ACC-3b: ui-ux-designer — подтвердить 4 ключа account.delete.list.*, имя pro.feature.monitoring, строку «Удалить аккаунт» офлайн (выключена только кнопка A9), «Восстановить» выключена до E7; ios-developer — L1, L3, тест logout свежей сессии при totpInvalid и ошибке delete.
Ручная проверка на iPhone: A9 шаги 1/2, 2FA, Apple-текст, возврат к первому запуску после удаления, A10 без цен, AX5/VoiceOver.
- E6-ACC-3b ПРИНЯТО QA (4ed53ad спека UX-ACC3, c9ea1f6 код; CI 46416802282: 260 тестов, Debug/Release): L1 комментарий, L3 очистка пароля (.credentials, фон), 2 теста logout свежей сессии, pro.feature.monitoring.title, тексты списка удаления, hint на выключенных кнопках Pro, Apple → NavRow «Помощь» (нет ссылки без сопряжённого ПК — проверить).
  Ручная проверка L2: удаление → разорвать связь сразу после 200 → вернуть → повторить; ожидается выход и чистое состояние (сопряжения и ключ на месте), без зацикленной internal.
Дальше: BE-AAL2 (backend-developer: delete-account требует aal2 при наличии проверенного фактора) → QA → security → деплой только с «да»; Apple-reauth — отдельная задача BE+iOS (БЛОКЕР РЕЛИЗА).

### BE-AAL2 + BE-AAL2b — ПРИНЯТО QA + security; ЗАДЕПЛОЕНО (2026-11-30)
3b9401e: delete-account требует aal2 при проверенном факторе (иначе reauth.required). 575bcbe: docs/API.md — порядок клиента (пароль/код → сразу TOTP → повтор ≤5 мин; A-2). e2020b4: A-1 по варианту A — нет поля factors = нет факторов (GoTrue omitempty), factors не массив → 500. TS 90/90.
Security: A-1 закрыт, A-2 внесён, A-3 (обновляет ли mfa/verify last_sign_in_at) — проверить на стенде.
Деплой: delete-account v3 через Supabase MCP (verify_jwt=false); v2 жила несколько минут с искажённой строкой в _shared/ratelimit.ts (лимит отвечал бы 500 вместо 429), исправлено в v3. Дымовой запрос из облачной сессии невозможен (прокси не пускает на supabase.co).
Проверить на стенде/iPhone: удаление без TOTP → 200; с TOTP: пароль+TOTP → 200, только пароль → reauth.required; ответ /auth/v1/user без factors у пользователя без MFA.
Дальше: Apple-reauth (BE+iOS, БЛОКЕР РЕЛИЗА, после Apple Developer Program).
- 2026-11-30 владелец на iPhone (сборка ios.yml 46483561293): удаление без TOTP → OK, с TOTP (пароль + код) → OK. Деплой delete-account v3 подтверждён.

### IOS-ICON + WIN-ICON — ПРИНЯТО QA (754a8c7, fe477c6)
Логотип владельца: iOS AppIcon 1024 RGB (проверен на iPhone — ок); Windows NexusPC.ico (16..256) — ApplicationIcon трея и установщика, иконка трея из ресурса, серая без связи. Тесты 1341/1341.
Проверить на Windows: иконки exe/ярлыка, трей цветной/серый на 100/150 %, иконки в заголовках окон (если стандартная — задать form.Icon явно).

### RGB-OPENRGB (2026-11-30) — не баг Nexus
Конфликт подсветки у владельца: его собственная служба Windows «OpenRGB» (D:\app\openRGB, Auto) держала порт 6742. Отключена владельцем — подсветка и подключение работают. Хвост (windows-developer, по желанию): установщик молчит, если путь процесса OpenRGB не читается (Installer.cs:628-660); показывать имя мешающей службы в conflict.
«ПК не в сети после фона, помогает только QR» — после этого не повторялось; гипотезы QA (вытеснение адреса в learnAddresses, лимит 16 WS, нет автоповтора) — если повторится.

### RGB-UX-1 + RGB-IOS-1 — ПРИНЯТО QA (05b38a3, 966360d; CI 46500190808: 271 тест, Debug/Release)
Отдельное управление RGB-устройствами (цель «Все»/устройство, devices:[index], «Применить ко всем» всегда, профили только «Все»). Протокол не менялся. Хвост: неиспользуемые ключи rgb.applied/appliedPartial — удалить позже. Ручная проверка на iPhone — список в отчёте QA (8 пунктов).

### Установщик-мастер + сайт (2026-12-01) — ПРИНЯТО QA + security
Решения владельца: сайт на GitHub Pages, установщик файлом на сайте; сначала установщик; UAC сразу при запуске; запись в «Приложения» + копия установщика в Program Files; License.txt — заглушка; Publisher «Nexus PC».
- SETUP-W1 (99de0bc) логика → Nexus.Setup.Engine, ISetupUi. SETUP-W2 (b28df4d, 186afc1) WinForms-мастер, окно удаления, Uninstall\NexusPC, ci.yml под WinExe + проверка ACL копии.
- SETUP-SEC1 (ad2f23a, ed33bea): журнал %ProgramData%\NexusPC-Setup (защищённый, без reparse), SelfImage (удержание exe, копия из handle + SHA-256), тест импортов ⊂ KnownDLLs (прошёл), actions по SHA, цикл повтора скачивания. SETUP-SEC2 (be00ef8): сверка образа по FileId, встроенный просмотр журнала (никаких Process.Start для журнала), уборка запасных папок. Финальный аудит: без замечаний (Info: удаление папок по пути при стандартной ACL ProgramData — ок).
- Артефакт для ручной проверки: CI run 46524952922.
- SITE-UX-1 (docs/design/site.md) + SITE-1 (ce72231, site/**): статический сайт EN/RU, QA принято (контраст инструментом не проверен). Решения [по умолчанию] §7 ждут подтверждения владельца; открыто: точная лицензия PawnIO, ссылки на исходники GPL, почта, privacy при аккаунтах.
Дальше: ручная проверка мастера владельцем; «да» на публикацию → release-manager: workflow GitHub Pages (сборка site/ + NexusPC-Setup.exe + SHA-256); код выхода 1602 — подтвердить; подпись кода (SignPath/платная) — решение позже; хвосты списка «что осталось» выше (SEC-CODES-REVOKE и др.).
