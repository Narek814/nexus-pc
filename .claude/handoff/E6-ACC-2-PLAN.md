# E6-ACC-2 — план (code-architect, 2026-11-30)

Разбито: E6-ACC-2a (A7 «Войти на ПК»: describe/approve + rebind) → QA → security-auditor → E6-ACC-2b (A8 «Мои устройства»: my_pcs, rename, pc-unlink, сопоставление по pcId) → QA.
Полные блоки «Задание» и «Передача в QA» — в отчёте code-architect от 2026-11-30 (сессия claude/ecstatic-galileo-ocu7yc). Ключевое:
- 2a файлы: NexusKit AccountService/GoTrueAccountService/FakeAccountService(#if DEBUG)/PcLoginCode(нов.)+тесты; NexusPC PcLoginModel(нов.), PcLoginView(нов.), AccountView (NavRow), Localizable.xcstrings.
- Нормализация кода: алфавит 23456789ABCDEFGHJKMNPQRSTUVWXYZ, 8 символов, убрать пробелы/дефисы (U+2010–2015, U+2212), верхний регистр.
- AccountError += codeInvalid, pcsLimit, badRequest (2b: pcNotFound). approve только после успешного describe того же кода.
- rebind: true/nil → предупреждение; false → нет. pcs.limit на approve → остаёмся на шаге 2, код не очищать.
- Fake: 22222222 rebind=false, 33333333 rebind=true, 44444444 pcsLimit, прочие codeInvalid.
- Не делать: deep link/QR кода; не трогать протокол v1, сопряжение, pinning, backend, docs.
- 2b: перед реализацией сверить поля my_pcs и механизм rename с docs/BACKEND.md и миграциями; ThisPCView — переиспользовать, не переносить.

НУЖНО РЕШЕНИЕ владельца:
1. Текст и правило rebind (ui-ux-designer правит ios-account.md 2.8 + таблицу/раздел 7 про pcs.limit). Рек.: да, до 2a.
2. Deep link/QR кода входа ПК — рек.: не делать в E6-ACC-2.
3. Живые тесты iOS против облака — пока только заглушки + ручная проверка владельцем.

## E6-ACC-2b — блок восстановлен code-architect (2026-11-30, сессия claude/sweet-bardeen-169fay)
Полный текст «Задание»/«Передача в QA» — в отчёте этой сессии; ключевое: listPcs (GET my_pcs, order added_at.asc), renamePc (PATCH только display_name, [] → pcNotFound, 23514 → badRequest, ≤64 unicodeScalars без Cc/Cf/Zl/Zp), unlinkPc (POST pc-unlink {pcId lowercase}); PCL-1 (data(for:delegate:) без редиректов + тест 302 auth/rest/functions); PCL-2 (AccountPcName.sanitizedForDisplay, lineLimit(2)); RetryCountdown + тесты PcLoginFlow; MyDevicesModel/MyDevicesView, NavRow на ThisPCView без изменений; пункт 9 (дефис) — условный.
НУЖНО РЕШЕНИЕ: ThisPCView переиспользовать vs перенос (рек.: переиспользовать, ui-ux-designer правит ios-account.md 2.9); сопоставление только по pcId (рек.: да); дефис (рек.: да); порядок списка added_at asc (рек.: да); pc-login-reject — позже.
