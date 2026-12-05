# Планы W-NO-PAWNIO (0.3.3) и вход через Google (code-architect, 2026-12-02) — ждут решений владельца

ОТЧЁТ code-architect: W-NO-PAWNIO (0.3.3) и вход через Google. Только анализ, в репозитории ничего не менял. Ветка claude/admiring-gates-0tyfvv, HEAD 3127afd.

# ПЛАН 1 (срочный): W-NO-PAWNIO

## 1. Рекомендация
Убрать из payload только PawnIO_setup.exe и весь код, который его запускает (PawnIoRunner, PawnIoPolicy, пины в CI и csproj). В мастере стадию «Установка PawnIO» заменить пассивной проверкой. Проверка читает ключ реестра `SetupPlan.PawnIoUninstallKey`. Если ключа нет, показывается шаг «Установите PawnIO» со ссылкой https://pawnio.eu и кнопкой «Проверить снова», а установка продолжается и без драйвера. Ранее установленный PawnIO не трогаем ни при обновлении, ни при удалении: текущее поведение `Installer.cs:325` сохраняется.

PawnIOLib.dll и модули *.bin внутри архива OpenRGB 1.1 к проприетарному PawnIO не относятся. Репозиторий записывает их как LGPL-2.1 (`windows/ThirdParty/OpenRGB/THIRD-PARTY-NOTICES.header.txt:12-14`, `windows/ThirdParty/README.md:26-27`), а по словам автора проприетарны только официальные сборки драйвера и установщика. Значит, они остаются в установщике, но им нужны верные атрибуция и исходники. Сейчас в notices написано «PawnIOLib.dll (PawnIO 2.2.0)», а на деле библиотека собрана из namazso/PawnIOLib@aef64eb; исходники PawnIOLib в sources.lock отсутствуют.

Что именно перестаёт работать без PawnIO:
- Температура и частота CPU: LibreHardwareMonitor работает через PawnIO (`SECURITY.md:115`, `windows/Nexus.Monitoring/CpuSensors.cs:34`). Агент уже отдаёт код unavailable с текстом (`windows/Nexus.Monitoring/UnavailableReason.cs:41`).
- Подсветка через SMBus/LPC: модули SmbusI801, SmbusPIIX4, SmbusNCT6793, SmbusIntelSkylakeIMC, LpcIO, LedsValve. На практике это модули памяти (DRAM RGB) и часть контроллеров материнских плат.

Остаются рабочими все прочие функции, а также USB/HID-подсветка (часть плат, кулеры, клавиатуры, мыши) и подсветка GPU через собственные интерфейсы видеокарт. Поэтому в текстах лучше писать не «вся подсветка платы», а «температура и частота процессора, подсветка памяти и некоторых материнских плат».

Агент и OpenRGB-хост поведение не меняют: агент уже живёт без драйвера, OpenRGB просто не видит SMBus-устройства. Протокол не затронут. Нужно поправить только текст причины, где сейчас сказано «ставится вместе с OpenRGB».

## 2. Где PawnIO встроен
- CI: `.github/workflows/ci.yml:103-104` (PAWNIO_SHA256), `:110`, `:160-164` (скачивание и проверка подписи), `:180` (обязательный файл в staging), `:203` (`-p:PawnIoSha256`), `:255-258` и `:274` (лог проверки на runner).
- Движок: `windows/Nexus.Setup.Engine/Installer.cs:112-128,143,195-201,403-437`, `PawnIoRunner.cs`, `PawnIoPolicy.cs`, `SetupPlan.cs:156-160,279-284,339`, `ISetupUi.cs:10`, `InstallTransaction.cs:218` (комментарий), `Nexus.Setup.Engine.csproj:5`.
- Мастер: `windows/Nexus.Setup/WizardForm.cs:183,204-206,289`, `WizardUi.cs:25-68`, `UninstallForm.cs:125`, `Strings.resx:51-52,75-76,162-163,180-181` и `Strings.ru.resx`, `Nexus.Setup.csproj:7,29-34`, `License.txt`.
- Тесты: `windows/Nexus.Tests/SetupTests.cs:184-193`, `SetupT5WindowsTests.cs:161-232`, `UnavailableCodeTests.cs:21`, `CpuSensorTests.cs:43`.
- Агент и протокол: `windows/Nexus.Monitoring/UnavailableReason.cs:41`, `shared/protocol/fixtures/responses.v1.json:536-537`.
- Сторонние компоненты: `windows/ThirdParty/README.md:9,17,26-32`, `windows/ThirdParty/OpenRGB/THIRD-PARTY-NOTICES.header.txt:12-20`.
- Исходники: `tools/pages/third-party-sources/sources.lock` (сейчас там PawnIO-2.2.0-src и PawnIO.Modules-0.2.11; PawnIOLib нет), `.github/workflows/third-party-sources.yml:14-15,78-107,114-149`, `.github/workflows/pages.yml:39`.
- Сайт: `site/build.py:97,554-560` (строки «PawnIO driver» и «PawnIO_setup.exe» на странице лицензий), `site/i18n/en.json:93,114-115` и ru.json (faqInstallsA), `docs/SITE.md:28`.
- Документы: `FEATURES.md:37`, `SECURITY.md:105-115`, `docs/SETUP.md`, `docs/USER_GUIDE.md`, `docs/RELEASE_CHECKLIST.md`, `docs/design/windows.md`, `docs/API.md`, `docs/COMMERCIAL_PLAN.md`, `docs/TESTING.md`.

## 3. Задания

ЗАДАНИЕ NP-1: установщик без PawnIO_setup.exe, шаг «Установите PawnIO»
Исполнитель: windows-developer
Файлы: windows/Nexus.Setup.Engine/{Installer.cs, SetupPlan.cs, ISetupUi.cs, PawnIoRunner.cs, PawnIoPolicy.cs, InstallTransaction.cs, Nexus.Setup.Engine.csproj}; windows/Nexus.Setup/{WizardForm.cs, WizardUi.cs, UninstallForm.cs, Strings.resx, Strings.ru.resx, Nexus.Setup.csproj, License.txt}; windows/Nexus.Monitoring/UnavailableReason.cs; shared/protocol/fixtures/responses.v1.json (только тексты cpu.temperature и cpu.clock); windows/Nexus.Tests/{SetupTests.cs, SetupT5WindowsTests.cs, UnavailableCodeTests.cs}; windows/ThirdParty/README.md; windows/ThirdParty/OpenRGB/THIRD-PARTY-NOTICES.header.txt.
Сделать:
1) Удалить запуск PawnIO_setup.exe: удалить PawnIoRunner.cs и PawnIoPolicy.cs; убрать метод InstallPawnIo и передачу pawnIoHold в Installer.cs (строки 112-128, 195-201, 403-437); убрать из SetupPlan константу PawnIoSetup, метод InstallPawnIo, тексты PawnIoNotVerifiedText и PawnIoRevocationUnknownText; убрать AssemblyMetadata PawnIo* из Nexus.Setup.csproj. Оставить в SetupPlan константу PawnIoUninstallKey и добавить `PawnIoDownloadUrl = "https://pawnio.eu"`.
2) Payload: если в payload есть файл PawnIO/*, проверка SetupPlan (строка 339) должна отклонять его как лишний.
3) Добавить метод `SetupPlan.IsPawnIoInstalled()`: только чтение ключа HKLM Uninstall\PawnIO; для тестов сделать вариант с внедряемой функцией чтения реестра. Вызывать его в конце установки. Вместо стадии SetupStage.PawnIo сделать стадию проверки драйвера без запуска каких-либо процессов.
4) Мастер. Если драйвера нет, на итоговой странице показать блок «Установите PawnIO» с пояснением, ссылкой https://pawnio.eu (открывается в браузере по умолчанию через ShellExecute, только этот URL-литерал) и кнопкой «Проверить снова», которая повторно читает реестр. Если драйвер есть, показать «Драйвер PawnIO найден». Отсутствие драйвера не считается ошибкой и не меняет код выхода. В списке пунктов (WizardForm.cs:183) заменить SetupItemPawnIo на текст «Проверка драйвера PawnIO (устанавливается отдельно)».
5) Тексты EN и RU, смысл: «Без PawnIO недоступны температура и частота процессора и подсветка модулей памяти и некоторых материнских плат. Остальное работает. PawnIO — отдельная программа другого автора; установите её с pawnio.eu и нажмите „Проверить снова“». Текст про удаление (SetupUninstallPawnIoKept, Installer.cs:325) сохранить.
6) Тексты причины unavailable cpu.temperature и cpu.clock (UnavailableReason.cs:41 и фикстура responses.v1.json:536-537): убрать «ставится вместе с OpenRGB», оставить «нужен драйвер PawnIO с pawnio.eu». Код ошибки и структуру не менять.
7) THIRD-PARTY-NOTICES.header.txt и ThirdParty/README.md: убрать строку PawnIO setup из таблицы и фразы «PawnIO_setup.exe … shipped unmodified» и «installed by its own installer». Строку PawnIOLib.dll изменить на «PawnIOLib.dll (namazso/PawnIOLib, commit aef64eb) - LGPL-2.1»; модули указать как «PawnIO.Modules 0.2.11». В список исходников добавить PawnIOLib aef64eb. Добавить фразу: «PawnIO driver is not included; install it from https://pawnio.eu».
8) Тесты: удалить тесты PawnIoRunner и PawnIoPolicy (SetupT5WindowsTests.cs:161-232, где они касаются PawnIO; createdump-часть оставить, если она проверяет Authenticode для других целей). SetupTests: payload с PawnIO/PawnIO_setup.exe отклоняется; IsPawnIoInstalled с внедрённым реестром возвращает true и false; ни один путь установщика не запускает процесс PawnIO. Обновить UnavailableCodeTests под новый текст.
Не трогать: удаление Nexus PC не удаляет PawnIO; OpenRGB-папку и пин OpenRgbHost.PinnedSha256; код ошибок протокола; транзакцию установки и отката.
Критерии приёмки: в коде установщика нет запуска внешнего исполняемого файла PawnIO (поиск по «PawnIO_setup» в windows/ даёт только тесты отклонения); установка без PawnIO завершается с кодом 0 и показывает шаг со ссылкой; при наличии ключа реестра шаг не показывается; тексты EN и RU согласованы; фикстура и агент дают одинаковый текст.
Тесты: dotnet test windows/Nexus.Tests (Linux-часть); Windows-тесты помечены для CI.
Зависит от: нет

ЗАДАНИЕ NP-2: CI, исходники PawnIOLib, документы релиза 0.3.3
Исполнитель: release-manager
Файлы: .github/workflows/ci.yml; .github/workflows/third-party-sources.yml; tools/pages/third-party-sources/sources.lock; .github/workflows/pages.yml (комментарий :39); docs/RELEASE_CHECKLIST.md; FEATURES.md:37; SECURITY.md:105-115; docs/SETUP.md; docs/USER_GUIDE.md; docs/TESTING.md; версия 0.3.3 (Directory.Build.props и прочие места, где хранится версия).
Сделать:
1) ci.yml, job installer: удалить PAWNIO_SHA256 (103-104), скачивание и проверку подписи PawnIO (160-164), 'PawnIO/PawnIO_setup.exe' из обязательных файлов (180), `-p:PawnIoSha256` (203). Шаги логов 255-258 и 274 оставить информационными (Test-Path ключа). Добавить проверку: в payload.zip нет записи `PawnIO/` (иначе сборка падает). Обновить заголовок шага 110.
2) third-party-sources.yml: добавить снимок https://github.com/namazso/PawnIOLib.git на commit aef64eb (полный SHA взять из `git ls-remote` или из API; хранить полный 40-символьный SHA), файл PawnIOLib-aef64eb-src.tar.gz, со вложенными модулями. Снимок PawnIO 2.2.0 (драйвер) и его пункт в SBOM удалить, потому что драйвер больше не распространяется. PawnIO.Modules 0.2.11 оставить. Обновить тексты 126-149.
3) После прогона workflow (выпуск third-party-sources-v3) обновить sources.lock: добавить PawnIOLib, удалить PawnIO-2.2.0-src. Ни одного «PENDING» оставаться не должно.
4) Документы: из FEATURES, SECURITY, SETUP, USER_GUIDE и RELEASE_CHECKLIST убрать «PawnIO ставится установщиком» и вписать «устанавливается пользователем с pawnio.eu, установщик лишь проверяет наличие». В RELEASE_CHECKLIST добавить пункт «payload без PawnIO_setup.exe», а также снятие паузы DOWNLOADS_PAUSED только после принятого 0.3.3.
5) Поднять версию до 0.3.3 и добавить запись в changelog.
Не трогать: пины OpenRGB, пайплайн подписи, DOWNLOADS_PAUSED (снимается отдельно по решению владельца).
Критерии приёмки: ci.yml не содержит pawnio_setup/PAWNIO_SHA256; job installer зелёный и проверяет отсутствие PawnIO/ в payload; sources.lock содержит PawnIOLib aef64eb и OpenRGB, Qt, PawnIO.Modules 0.2.11, но не PawnIO-2.2.0; pages.yml проходит.
Тесты: CI полностью; workflow_dispatch third-party-sources с pawnio_modules_tag=0.2.11.
Зависит от: NP-1

ЗАДАНИЕ NP-3: сайт (лицензии, FAQ, privacy, установка)
Исполнитель: web-developer
Файлы: site/build.py (97, 545-560); site/i18n/en.json, site/i18n/ru.json (faqInstallsA, licPawnDriver, licPawnLib, licPawnDriverLic, licPawnSetupLic и тексты про установку); site/test_build.py; site/assets/licenses/PawnIO-LICENSE.txt; docs/SITE.md:28.
Сделать: со страницы лицензий убрать строки «PawnIO driver» и «PawnIO_setup.exe». Строку «PawnIOLib and PawnIO modules» разделить на «PawnIOLib (commit aef64eb), LGPL-2.1» и «PawnIO.Modules 0.2.11, LGPL-2.1» со ссылками на исходники. Версию PawnIO больше не брать из ThirdParty/README (build.py:97), иначе после NP-2 сборка упадёт. Удалить файл PawnIO-LICENSE.txt, если он больше нигде не используется. В FAQ (EN и RU) написать: «драйвер PawnIO устанавливается отдельно с pawnio.eu; без него недоступны температура и частота CPU и подсветка памяти и некоторых плат». На странице загрузки добавить ту же подсказку со ссылкой.
Не трогать: механизм DOWNLOADS_PAUSED; остальные компоненты на странице лицензий.
Критерии приёмки: сборка сайта без ошибок; PawnIO_setup отсутствует на сайте; EN и RU совпадают по смыслу; на странице лицензий есть ссылки на исходники PawnIOLib и PawnIO.Modules.
Тесты: python site/test_build.py; добавить тест «на странице лицензий нет PawnIO_setup.exe».
Зависит от: NP-2 (имена файлов в sources.lock)

ЗАДАНИЕ NP-4: аудит лицензий и поверхности установщика 0.3.3
Исполнитель: security-auditor
Файлы: результаты NP-1, NP-2 и NP-3; архив OpenRGB 1.1 (список из 26 файлов в windows/ThirdParty/README.md); tools/pages/third-party-sources/sources.lock.
Сделать: подтвердить по LICENSE в namazso/PawnIOLib@aef64eb и PawnIO.Modules 0.2.11, что PawnIOLib.dll и *.bin — LGPL-2.1 и их можно распространять вместе с GPLv2-OpenRGB; что больше никакие файлы автора PawnIO в payload не попадают; что сайт выполняет требования LGPL и GPL к исходникам. Проверить, что ссылка pawnio.eu жёстко задана в коде, открывается без повышения прав и не зависит от входных данных; что чтение реестра (HKLM, только чтение) не создаёт новой поверхности. Отметить, что из модели угроз ушла проверка Authenticode PawnIO, и решить, обновлять ли SECURITY.md.
Критерии приёмки: письменный вердикт по лицензиям и по поверхности; список замечаний с путями.
Тесты: нет
Зависит от: NP-1, NP-2, NP-3

ЗАДАНИЕ NP-5: приёмка 0.3.3
Исполнитель: qa-engineer
Сделать: прогнать dotnet test и CI; на runner проверить сценарии: (а) чистая установка без PawnIO → код 0, шаг «Установите PawnIO»; (б) PawnIO уже установлен → шаг не показан; (в) обновление 0.3.x → 0.3.3 с ранее поставленным PawnIO → драйвер не удалён, ключ Uninstall\PawnIO на месте; (г) удаление → PawnIO сохранён, показан текст SetupUninstallPawnIoKept; (д) в payload.zip нет PawnIO/; (е) site/test_build.py проходит.
Критерии приёмки: все сценарии пройдены; то, что проверяется только на Windows CI, отмечено как «НЕ ПРОВЕРЕНО ЗДЕСЬ».
Зависит от: NP-1, NP-2, NP-3 (NP-4 — параллельно, если владелец разрешит)

## 4. Риски
- Обновление с 0.3.x: PawnIO, поставленный старым установщиком, остаётся и работает. Удалять его нельзя: им могут пользоваться другие программы, и решение уже отражено в `Installer.cs:325`.
- Старые установщики 0.3.0–0.3.2 содержат PawnIO_setup.exe. Пока действует пауза, их нельзя возвращать на сайт и в GitHub Releases. Вероятно, их стоит убрать из публичных assets.
- Сейчас LibreHardwareMonitor на чистой установке даёт температуру CPU. После 0.3.3 у новых пользователей её не будет, пока они не поставят PawnIO; ожидаемы обращения в поддержку.
- Сборка сайта зависит от версии PawnIO из `windows/ThirdParty/README.md` (build.py:97). Поэтому NP-3 нельзя выпускать без NP-2.

НУЖНО РЕШЕНИЕ (П1):
1. Удалить ли из GitHub Releases установщики 0.3.0–0.3.2, внутри которых PawnIO_setup.exe. Рекомендация: удалить или скрыть.
2. Убирать ли архив исходников PawnIO-2.2.0-src из sources.lock. Рекомендация: убрать, раз драйвер больше не распространяется.
3. Нужна ли в мастере кнопка «Проверить снова». Рекомендация: да; это дешёвое чтение реестра.

# ПЛАН 2: вход через Google (после E7)

## 1. Рекомендация
Не подключать Google Sign-In SDK: для iOS — ASWebAuthenticationSession плюс PKCE через Supabase. Шаги:
1. GET `{SUPABASE}/auth/v1/authorize?provider=google&redirect_to=nexuspc://auth-callback&code_challenge=…&code_challenge_method=s256`.
2. Обратный вызов приходит с `?code=…`.
3. POST `/auth/v1/token?grant_type=pkce` с `{auth_code, code_verifier}`.

Это ложится на существующий GoTrueAccountService: send(.post, auth:"token"…) уже есть, верификатор PKCE уже используется для e-mail-ссылок (`hasPendingVerifier`, строка 190). Новой зависимости нет (D10), Android сможет использовать тот же поток через Custom Tabs. Альтернатива — Google Sign-In SDK с id_token и `grant_type=id_token provider=google` по образцу Apple (строки 126-133): нативный экран, но это зависимость и обработка nonce.

delete-account: обобщить проверку Apple до «свежий вход через OAuth-identity». Принимать amr "oauth", если у пользователя есть identity провайдера google с last_sign_in_at не старше 300 с. Отзыв токена у Google не делать: Supabase не хранит refresh-токен Google, клиент отбрасывает provider_token, а App Store требует отзыв только для SIWA. Тело запроса для Google — `{}`, без кода.

Предупреждение о связывании: даже с выключенным manual linking GoTrue автоматически связывает identity с подтверждённым e-mail. Если Google-адрес совпадает с адресом уже существующего e-mail-пользователя, вход через Google попадёт в тот же аккаунт. Отключить это настройкой проекта нельзя. Это решение владельца (см. ниже).

## 2. Затрагиваемые места
- `backend/supabase/functions/delete-account/index.ts:47-49,97-99,147-166,214-220`; `backend/supabase/functions/_shared/apple_auth.ts` (appleIdentity — по её образцу сделать общую функцию для identity).
- `ios/NexusKit/Sources/NexusKit/GoTrueAccountService.swift:56,125-153,190,462-545`; экраны входа и удаления аккаунта в SwiftUI; Info.plist (схема nexuspc уже есть для pairing? проверить); локализация.
- `site/i18n/en.json:179` и ru.json (privAccountP1: «Sign in with Apple isn't available yet» — устарело); privDeleteAccountP:186.
- `docs/BACKEND.md`, `docs/API.md` (если там описан вход), `backend/.env.example`.
- Протокол v1 агента не затрагивается.

## 3. Задания

ЗАДАНИЕ G-1: delete-account принимает свежий вход через Google
Исполнитель: backend-developer
Файлы: backend/supabase/functions/delete-account/index.ts; backend/supabase/functions/_shared/apple_auth.ts (или новый _shared/identity.ts); тесты delete-account; docs/BACKEND.md.
Сделать: добавить googleIdentity(u): identity с provider "google" → {sub, lastSignInAt}. В loadUser заполнять google и googleLastSignInAt. Множество методов для свежести: REAUTH_METHODS, плюс "oauth", если (apple и appleLastSignInAt свежий) или (google и googleLastSignInAt свежий). Требование apple_authorization_code сохраняется только для пользователей с Apple-identity. У Google-пользователя без Apple тело — `{}`, отзыв не вызывается, в ответе нет поля google_revoke. Остальные проверки (iat, lastSignInAt, aal2 при TOTP) без изменений.
Не трогать: путь Apple (revoke и коды ошибок), пароль и OTP, account_purge, лимиты.
Критерии приёмки: Google-пользователь со свежим oauth-входом удаляется (200); с устаревшим last_sign_in_at Google-identity получает 401 reauth.required; amr oauth у пользователя без google и apple identity даёт 401; e-mail-пользователь, у которого автоматически связана Google-identity, удаляется после свежего входа через Google; пользователь с Apple и Google без кода получает 400 apple.code_required.
Тесты: deno test для всех перечисленных случаев.
Зависит от: нет (выпускать после E7)

ЗАДАНИЕ G-2: iOS — вход через Google (ASWebAuthenticationSession + PKCE)
Исполнитель: ios-developer
Файлы: ios/NexusKit/Sources/NexusKit/GoTrueAccountService.swift; протокол или интерфейс AccountService и его mock; экраны входа и удаления аккаунта; Localizable (EN и RU); тесты NexusKit.
Сделать:
1) В NexusKit добавить `googleAuthorizeURL(verifier:) -> URL`, построенный только из базового URL Supabase, provider=google, redirect_to=nexuspc://auth-callback, code_challenge (S256), code_challenge_method=s256. Добавить `signInWithGoogle(callbackURL:verifier:)`: проверить схему и хост callback, извлечь code и при ошибке вернуть error_description, затем POST token?grant_type=pkce. Результат обрабатывать как в signInWithApple: SignInResult, aal, сохранение сессии. Верификатор хранить только в памяти на время одной попытки; provider_token и provider_refresh_token из ответа не сохранять.
2) В UI вызывать ASWebAuthenticationSession с callbackURLScheme "nexuspc", prefersEphemeralWebBrowserSession = true. Это часть приложения, а не NexusKit: ASWebAuthenticationSession доступен только на Apple-платформах.
3) Удаление аккаунта для Google-пользователя: повторный вход через Google, затем deleteAccount с телом `{}`. Проверять, что sub не изменился, по образцу deleteAppleAccount (строки 540+): другой Google-аккаунт не должен удалить чужого пользователя.
4) Кнопка Google стоит рядом с Apple по Human Interface Guidelines. Тексты EN и RU согласовать с ui-ux-designer.
Не трогать: вход по e-mail и Apple; формат хранения сессии; протокол агента.
Критерии приёмки: построение URL и разбор callback покрыты unit-тестами (успех, error, чужая схема, отсутствует code); обмен кода — тест с mock URLProtocol; provider_token нигде не сохраняется; удаление проверяет совпадение sub.
Тесты: swift test для NexusKit.
Зависит от: G-1, настройка владельцем (G-0)

ЗАДАНИЕ G-3: сайт — privacy и help
Исполнитель: web-developer
Файлы: site/i18n/en.json, site/i18n/ru.json (privAccountP1, privDeleteAccountP, раздел аккаунта в FAQ); site/test_build.py при необходимости.
Сделать: в privAccountP1 убрать «Sign in with Apple isn't available yet». Написать: «Можно войти по e-mail, через Apple или Google. При входе через Google мы получаем от Google ваш e-mail, имя, ссылку на фото профиля и идентификатор аккаунта; пароль Google нам не передаётся; токены доступа Google мы не храним». Отдельно сказать: если адрес Google совпадает с адресом существующего аккаунта, вход откроет этот аккаунт. В privDeleteAccountP добавить: «Для удаления войдите повторно тем же способом». Добавить ссылку на отзыв доступа приложения в настройках Google (myaccount.google.com/permissions).
Критерии приёмки: EN и RU совпадают по смыслу; тесты сборки сайта зелёные.
Зависит от: решение владельца по объёму данных (scope)

ЗАДАНИЕ G-4: аудит
Исполнитель: security-auditor
Сделать: проверить PKCE (S256, одноразовый верификатор), белый список redirect URL в Supabase, предотвращение перехвата схемы nexuspc:// (callback без кода бесполезен без верификатора), автоматическое связывание по e-mail (захват аккаунта при неподтверждённом адресе: Google отдаёт email_verified), логику свежести в delete-account, отсутствие хранения provider_token.
Зависит от: G-1, G-2

ЗАДАНИЕ G-5: приёмка
Исполнитель: qa-engineer
Сделать: deno test, swift test, site test_build; ручной сценарий на устройстве после G-0 (вход, выход, удаление, отмена в браузере, повторный вход другим Google-аккаунтом).
Зависит от: G-1, G-2, G-3

G-0 (шаги владельца, не агент):
1. Google Cloud: OAuth consent screen (External; scopes openid, email (без profile — решение владельца 2026-12-03); ссылки на privacy и terms сайта; домен проекта Supabase в authorized domains); OAuth client типа «Web application» с redirect URI `https://<project>.supabase.co/auth/v1/callback`.
2. Supabase → Auth → Providers → Google: Client ID и Secret (секрет только в Supabase, не в репозитории).
3. Supabase → URL Configuration: добавить `nexuspc://auth-callback` в Redirect URLs (точные адреса, без wildcard).
3а. Supabase → Auth: «Confirm email» включено; «Allow unverified email sign-ins» и «Skip nonce check» выключены (G-4, захват через автосвязывание).
3б. После настройки: войти тестовым Google-аккаунтом и проверить auth.identities.identity_data — нет ли имени/фото; если есть — дополнить privacy (G-4 находка 1).
4. При публикации пройти верификацию брендинга consent screen.

## 4. Риски
- App Store 4.8: требование выполняется, потому что Sign in with Apple уже есть и предлагается наравне с Google.
- В браузерном окне будет виден домен supabase.co, пока нет собственного домена; Google покажет его на consent screen.
- Автоматическое связывание по e-mail: одна учётная запись на адрес. Это не «включённое связывание», но связывание происходит.
- Android: тот же поток через Custom Tabs, логика в протокол и агент не попадает.

НУЖНО РЕШЕНИЕ (П2):
1. Способ входа на iOS. Рекомендация: ASWebAuthenticationSession + PKCE, без SDK. Альтернатива: Google Sign-In SDK — новая зависимость (D10).
2. Отзывать ли токен Google при удалении аккаунта. Рекомендация: нет, токен не хранится; в privacy дать ссылку на отзыв доступа в настройках Google.
3. Автоматическое связывание Google с существующим e-mail-аккаунтом: принять как есть (рекомендация) или запретить вход через Google, если e-mail занят (нужен auth hook, это сложнее).
4. Scopes: только openid и email или вместе с profile. Рекомендация: openid email; тогда в privacy не нужно упоминать имя и фото, и текст G-3 надо будет сократить.

# Источники
.claude/AGENT_RULES.md §8; .github/workflows/ci.yml; .github/workflows/third-party-sources.yml; tools/pages/third-party-sources/sources.lock; windows/ThirdParty/README.md; windows/ThirdParty/OpenRGB/THIRD-PARTY-NOTICES.header.txt; windows/Nexus.Setup.Engine/{Installer.cs, SetupPlan.cs, PawnIoRunner.cs, PawnIoPolicy.cs}; windows/Nexus.Setup/{WizardForm.cs, WizardUi.cs, Strings.resx, Nexus.Setup.csproj}; windows/Nexus.Monitoring/{UnavailableReason.cs, CpuSensors.cs}; shared/protocol/fixtures/responses.v1.json; SECURITY.md; site/build.py; site/i18n/en.json; backend/supabase/functions/delete-account/index.ts; ios/NexusKit/Sources/NexusKit/GoTrueAccountService.swift; git log (3127afd).

Не проверял: файлы LICENSE в namazso/PawnIOLib и PawnIO.Modules напрямую (лицензию беру из записей в репозитории, это задача NP-4); схему nexuspc:// в Info.plist; Strings.ru.resx построчно.
## Решения владельца 2026-12-02 (все по рекомендации)
NP: кнопка «Проверить снова» — да; PawnIO-2.2.0-src убрать из новых выпусков исходников (v1/v2 не трогать); старые установщики в GitHub Releases не публиковались — ничего не удалять.
G: ASWebAuthenticationSession + PKCE без SDK; автосвязывание Google с существующим e-mail — принять; scopes только openid email (в privacy без имени/фото).
