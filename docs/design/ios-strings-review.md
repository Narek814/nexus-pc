# Вычитка строк iOS (UX-VERIFY, E6-SCREENS-2/3)

Источник: `ios/NexusPC/Siri/Localizable.xcstrings`. В таблице — только ключи, где нужна правка; остальные ключи групп `monitor.*`, `rgb.*`, `files.*`, `clipboard.*`, `common.save`, `state.*`, `banner.*`, `wake.*`, `screen.*`, `touchpad.*`, `automations.*`, `history.*`, `diag.*`, `more.settings`, `more.help` — **OK**.

Названия на ПК сверены с `windows/Nexus.Tray/Strings*.resx`: меню «Devices and Permissions…» / «Устройства и разрешения…», разрешения «Screen» / «Экран», «Mouse and Keyboard» / «Мышь и клавиатура», «Automations» / «Автоматизации».

## 1. Правки

| Ключ | Текущий EN | Текущий RU | Исправленный EN / RU |
|------|-----------|-----------|----------------------|
| `banner.restart.in %@` | Restart in %@ | Перезагрузка через %@ | EN: Restarting in %@ · RU: OK |
| `banner.shutdown.in %@` | Shutdown in %@ | Выключение через %@ | EN: Shutting down in %@ · RU: OK |
| `wake.waking` | Turning on… A PC usually starts in 30–60 seconds. | Включаю… ПК обычно загружается 30–60 секунд. | EN: OK · RU: Включаем… ПК обычно загружается 30–60 секунд. |
| `screen.keysRow` | Key Buttons | Кнопки клавиш | Keys Bar · Панель клавиш |
| `screen.mode` | Mode | Способ | EN: OK · RU: Режим |
| `screen.mode.video` | H.264 Video | Видео H.264 | Video · Видео |
| `screen.mode.jpeg` | JPEG Frames | Кадры JPEG | Frames · Кадры (как в `diag.screen.jpegMode`) |
| `screen.gestures` | …pinch to zoom | …развести пальцы — приближение | EN: OK · RU: …свести или развести пальцы — масштаб |
| `screen.error.permission` | Screen sharing isn't allowed for this iPhone. On the PC: Nexus PC icon → Devices and Permissions… → turn on Screen Sharing and Touchpad and Keyboard. | Показ экрана не разрешён для этого iPhone. На ПК: значок Nexus PC → «Устройства и разрешения…» → отметьте «Показ экрана» и «Тачпад и клавиатура». | Screen sharing isn't allowed for this iPhone. On the PC: N icon → Devices and Permissions… → turn on “Screen”. To control the PC, also turn on “Mouse and Keyboard”. · Показ экрана не разрешён для этого iPhone. На ПК: значок N → «Устройства и разрешения…» → включите «Экран». Чтобы управлять ПК, включите и «Мышь и клавиатура». |
| `screen.error.trayMissing` | Nexus PC isn't running in the PC's notification area. The screen is shown through it. | На ПК не запущен Nexus PC в трее — экран показывается через него. | The N icon isn't running on the PC (near the clock). Start Nexus PC from the Start menu: the screen is shown through it. · На ПК не запущен значок N (у часов). Запустите Nexus PC из меню «Пуск» — экран показывается через него. |
| `touchpad.error.trayMissing` | …The touchpad works through it. | …в трее — тачпад работает через него. | Как `screen.error.trayMissing`, окончание: «the touchpad works through it.» · «— тачпад работает через него.» |
| `touchpad.error.permission %@` | …in PowerShell as administrator: & "C:\…\Nexus.Agent.exe" devices permissions %@ … | …в PowerShell от имени администратора: … | The touchpad isn't allowed for this iPhone. On the PC: N icon → Devices and Permissions… → turn on “Mouse and Keyboard”. · Тачпад не разрешён для этого iPhone. На ПК: значок N → «Устройства и разрешения…» → включите «Мышь и клавиатура». **Без аргумента:** новый ключ `touchpad.error.permission`, старый удалить. |
| `automations.error.permission %@` | …in PowerShell as administrator: … | …в PowerShell от имени администратора: … | Automations aren't allowed for this iPhone. On the PC: N icon → Devices and Permissions… → turn on “Automations”. · Автоматизации не разрешены для этого iPhone. На ПК: значок N → «Устройства и разрешения…» → включите «Автоматизации». **Без аргумента:** новый ключ `automations.error.permission`. |
| `automations.error.addPermissions` | Add them to this iPhone with an administrator command on the PC. | Добавьте их этому iPhone командой администратора на ПК. | Turn them on for this iPhone on the PC: N icon → Devices and Permissions…. · Включите их для этого iPhone на ПК: значок N → «Устройства и разрешения…». |
| `monitor.threads` | Threads | Потоков | EN: OK · RU: Потоки |
| `monitor.net.receive` | Download ↓ | Загрузка ↓ | EN: OK · RU: Приём ↓ (не путать с «Загрузка» процессора) |
| `monitor.chart.showCpu` | CPU on Chart | CPU на графике | EN: OK · RU: Процессор на графике |
| `monitor.chart.showGpu` | GPU on Chart | GPU на графике | EN: OK · RU: Видеокарта на графике |
| `monitor.chart.showMemory` | RAM on Chart | RAM на графике | Memory on Chart · Память на графике |
| `monitor.chart.showGpuTemp` | GPU Temperature on Chart | Температура GPU на графике | EN: OK · RU: Температура видеокарты на графике |
| `monitor.reason.osQueryFailed` | Windows didn't respond. Try again in a moment. | Windows не ответила. Подождите немного. | EN: OK · RU: Windows не ответила. Попробуйте чуть позже. |
| `monitor.reason.gpuLibraryRejected` | The graphics driver files look wrong. Reinstall the NVIDIA driver. | Файлы драйвера видеокарты повреждены. … | The graphics driver files didn't pass the check. Reinstall the NVIDIA driver. · Файлы драйвера видеокарты не прошли проверку. Переустановите драйвер NVIDIA. |
| `rgb.effect.off` | Off | Выключить | EN: OK · RU: Выключено (это вариант выбора, а не действие) |
| `rgb.profile.loadToEditor` | Load into Settings | Загрузить в настройки | Load Colors · Загрузить цвета |
| `rgb.leds %lld` | %lld LED | %lld LED | Нужны формы числа (plural variations): EN one «%lld LED», other «%lld LEDs»; RU one «%lld светодиод», few «%lld светодиода», many/other «%lld светодиодов» |
| `rgb.applied %lld %lld` | Applied on %1$lld of %2$lld devices | Применено на %1$lld из %2$lld устройств | Формы числа по `%2$lld`: EN one «…of %2$lld device», other «…devices»; RU one «…из %2$lld устройства», other «…из %2$lld устройств» |
| `files.stage.downloading` | Downloading | Загрузка | EN: OK · RU: Скачивание |
| `files.download.cancelled` | Download cancelled. | Загрузка отменена. | EN: OK · RU: Скачивание отменено. |
| `files.download.changed` | …during the download… | …во время загрузки… | EN: OK · RU: Файл изменился на ПК во время скачивания или повредился. Попробуйте ещё раз. |
| `clipboard.get` | Paste from PC Clipboard | Из буфера обмена ПК | Get PC Clipboard · Взять из буфера ПК (действие копирует на iPhone, а не вставляет) |
| `diag.plan` | Plan | План | EN: OK · RU: Тариф |
| `diag.plan.grace` | Pro, offline grace period | Pro, работа без связи | Pro, working offline · Pro, работа без связи с сервером |
| `settings.language.note` | Widgets, Siri and system prompts use the system language. | Виджеты, Siri и системные запросы — на языке системы. | The app uses your iPhone's language. To change it only for Nexus PC, open Settings → Nexus PC → Language. · Приложение использует язык iPhone. Чтобы сменить язык только для Nexus PC, откройте Настройки → Nexus PC → Язык. |
| `settings.language.openSystem` | System Language Settings | Системные настройки языка | Open in Settings · Открыть в Настройках |
| `diag.title` | Diagnostics | Диагностика | OK (подтверждено) |

Итого правок: 34 ключа (из них 2 — замена ключа без аргумента, 2 — формы числа).

## 2. Новые тексты Help

| Ключ | en | ru |
|------|----|----|
| `help.connect` | How to Connect a PC | Как подключить ПК |
| `help.connect.body` | 1. Install Nexus PC on the Windows PC. 2. Connect iPhone and the PC to the same home network. 3. On the PC, click the N icon near the clock → Connect iPhone. 4. In the app, scan the QR code shown on the PC. If the code has expired, show a new one on the PC. | 1. Установите Nexus PC на ПК с Windows. 2. Подключите iPhone и ПК к одной домашней сети. 3. На ПК нажмите значок N у часов → «Подключить iPhone». 4. В приложении отсканируйте QR-код с экрана ПК. Если срок кода истёк, покажите на ПК новый. |
| `help.permissions` | How to Allow Actions on the PC | Как разрешить действия на ПК |
| `help.permissions.body` | The PC decides what each iPhone may do. On the PC: N icon → Devices and Permissions…, choose this iPhone, turn on what you need and click Save Permissions. The first time you share the screen, the PC asks again. “Mouse and Keyboard” gives full control of the PC: turn it on only for your own iPhone. | ПК сам решает, что разрешено каждому iPhone. На ПК: значок N → «Устройства и разрешения…», выберите этот iPhone, включите нужное и нажмите «Сохранить разрешения». При первом показе экрана ПК спросит ещё раз. «Мышь и клавиатура» даёт полный контроль над ПК — включайте только для своего iPhone. |
| `help.offline` | The PC Is Offline | ПК не в сети |
| `help.offline.body` | Check that the PC is on and not asleep, and that iPhone is on the same network as the PC (Wi-Fi, not mobile data). Make sure Nexus PC is running on the PC: the N icon near the clock. If the PC is off, it can be turned on from iPhone only when it's connected by cable and Wake-on-LAN is on in the BIOS. If the PC's address changed, use Update PC Address by QR Code. | Проверьте, что ПК включён и не спит, а iPhone в той же сети, что и ПК (Wi-Fi, а не мобильный интернет). Убедитесь, что на ПК запущен Nexus PC — значок N у часов. Выключенный ПК можно включить с iPhone, только если он подключён по кабелю и в BIOS включён Wake-on-LAN. Если адрес ПК изменился, используйте «Обновить адрес ПК по QR-коду». |
| `help.pro` | What Pro Includes | Что даёт Pro |
| `help.pro.body` | Pro adds: app profiles, lighting control, automations, up to 24 hours of monitoring history, smooth screen video and file transfer without limits. Everything else is free. | Pro добавляет: профили программ, управление подсветкой, автоматизации, историю показателей за сутки, плавное видео экрана и передачу файлов без ограничений. Остальное — бесплатно. |

Тексты не содержат цен, сроков и функций вне списка `pro.feature.<featureId>.body`.

## 3. ЗАДАНИЕ для ios-developer

- Внести правки раздела 1 в `Localizable.xcstrings` (EN и RU); для `rgb.leds`, `rgb.applied` — plural variations; `touchpad.error.permission %@` и `automations.error.permission %@` заменить ключами без аргумента и убрать передачу ID устройства в коде.
- Добавить ключи раздела 2; в `HelpView` показать 4 статьи (`NavRow` → экран с заголовком `help.<id>` и текстом `help.<id>.body`, Dynamic Type, без обрезки) над строкой «Диагностика».
- `SettingsView`: без переключателя языка; `settings.language.note` + кнопка `settings.language.openSystem` → `UIApplication.openSettingsURLString`.
- Приёмка: в приложении нет текста с PowerShell, путями `C:\…`, словами «трей», «H.264», «JPEG»; RU и EN совпадают по смыслу; спецификация — `docs/design/ios-strings-review.md`, `docs/design/ios-screens.md` 8.2, 8.3, 10.
