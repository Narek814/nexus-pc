# Backend Nexus PC

## Назначение

Сервер аккаунтов, прав (entitlements) и оплаты. Провайдер — Supabase (Free, регион ЕС, Ireland / eu-west-1; решение владельца, `docs/COMMERCIAL_PLAN.md`, раздел 0). Облачный проект создаёт и настраивает только владелец; в репозитории — схема, миграции и локальные тесты.

## Главные правила

- **Аккаунт не даёт доступа к ПК.** Сервер хранит только «визитку» ПК: без IP, MAC, отпечатков и ключей сопряжения. Доступ к ПК по-прежнему даёт только сопряжение в локальной сети.
- **RLS deny by default + тест на каждую политику.** На каждой таблице включены `ENABLE` и `FORCE ROW LEVEL SECURITY`, у `anon` и `authenticated` отозваны все права, выдаются только нужные. Каждая политика покрыта тестом «чужой user_id → пусто или отказ».
- **Минимум личных данных.** В `public.profiles` нет email и других личных данных; email живёт только в `auth.users` (управляет Supabase Auth).
- **Секреты не хранятся в репозитории.** Ключи Supabase (`service_role`), приватный ключ подписи токена прав, пароли SMTP задаются только в окружении облака или в локальном `.env` (игнорируется git). Тестовые ключи генерируются в тестах.

## Структура `backend/`

| Путь | Что это |
|------|---------|
| `supabase/config.toml` | Минимальный конфиг Supabase CLI (`project_id = "nexus-pc-local"`), без ключей |
| `supabase/migrations/*.sql` | Миграции схемы, применяются по порядку имён |
| `tests/sql/00_supabase_stub.sql` | Заглушка окружения Supabase только для тестов: роли `anon`, `authenticated`, `service_role`, схема `auth`, `auth.users`, `auth.uid()`, default privileges как в Supabase (новые таблицы, функции и последовательности `public` выдаются `anon`/`authenticated`/`service_role`, поэтому миграции обязаны делать `revoke`) |
| `tests/sql/[1-9]*.sql` | Тесты RLS (`10_profiles_rls.sql`, `20_my_pcs_rls.sql`, `30_entitlements.sql`); при неудаче — `RAISE EXCEPTION 'FAIL <имя проверки>'`, в конце строка `PASSED <n>` |
| `tests/run_sql_tests.sh` | Запуск тестов на временном кластере PostgreSQL |
| `tests/race_tests.sh` | Тесты гонок параллельными `psql`; подключается из `run_sql_tests.sh` |
| `supabase/functions/_shared/entitlement.ts` | Подпись токена прав ES256 (WebCrypto) |
| `tests/ts/entitlement.test.ts` | Тесты подписи (`node --test`) |
| `tests/py/verify_tokens.py` | Эталонная Python-проверка токенов и сверка с фикстурами |
| `tests/run_ts_tests.sh` | Запуск TS-тестов и Python-сверки |
| `supabase/functions/_shared/{http,pop,codes,db,ratelimit}.ts` | Общие модули Edge (E3-7a, раздел «Edge Functions») |
| `supabase/functions/{pc-login-start,pc-login-poll,pc-token}/index.ts` | Эндпоинты службы ПК |
| `supabase/functions/delete-account/index.ts` | Удаление аккаунта (E3-8), клиент GoTrue |
| `tests/ts/*.test.ts`, `tests/ts/_helpers.ts` | Тесты Edge с подставной БД |
| `.gitignore` | Исключает локальный `.env` и служебные каталоги CLI |

Таблицы:

- `public.profiles` (`id` → `auth.users`, каскадное удаление; `created_at`; `locale` ∈ {`en`,`ru`}). Строка создаётся только триггером `on_auth_user_created` (SECURITY DEFINER, `search_path = ''`). Пользователь видит и меняет (только `locale`) свой профиль; вставка и удаление клиентом запрещены.
- `public.my_pcs` — «визитка» ПК в аккаунте:
  - `pc_id` (uuid, PK) — идентификатор ПК, как `pcId` в токене прав;
  - `user_id` (uuid, не null) → `auth.users`, каскадное удаление; владелец ПК;
  - `display_name` (text, 1..64 символа) — имя ПК для показа;
  - `platform` (text) ∈ {`windows`};
  - `added_at` (timestamptz, по умолчанию `now()`) — когда ПК привязан;
  - `last_seen_at` (timestamptz, может быть null) — последнее обращение ПК к серверу прав: вход или обновление токена (с агента 0.4.0 — примерно дважды в сутки, пока ПК включён).

  **Запрещено хранить** в этой и любой другой таблице сетевые и аппаратные данные ПК: IP-адреса, MAC, имена хостов в сети, отпечатки оборудования и сертификатов, ключи и токены сопряжения. Тест `exact_columns_no_network_data` сверяет точный список колонок через `information_schema`; новая колонка — только через решение владельца.

  Права: `authenticated` видит и переименовывает (только `display_name`) только свои ПК (политики `my_pcs_select_own`, `my_pcs_update_own`); прямого DELETE у клиента нет (ни права, ни политики) — ПК удаляется только через `pc_release`, который отзывает refresh-токены и аннулирует живые коды входа (E3-5c); вставка клиентом запрещена — запись создаёт сервер при входе ПК (E3-5, `service_role`). У `anon` прав нет. Лимит — не больше 20 ПК на пользователя: триггер `my_pcs_limit` (BEFORE INSERT / UPDATE OF `user_id`, функция `my_pcs_enforce_limit`, SECURITY DEFINER, `search_path = ''`, advisory-блокировка по пользователю против гонок) действует для всех ролей, включая `service_role` и владельца таблицы.
- `public.subscriptions` — подписки (заготовка под E7; данных карт нет): `id`, `user_id` → `auth.users` (каскад), `source` ∈ {`manual`,`web`,`appstore`}, `status` ∈ {`active`,`canceled`,`grace`,`billing_retry`,`refunded`,`revoked`,`expired`} (E7-1: плюс App Store-столбцы, см. раздел App Store), `product` ∈ {`pro_monthly`,`pro_yearly`}, `current_period_end`, `revoked_at`, `created_at`, `updated_at`. `authenticated` только читает свои строки (`subscriptions_select_own`); пишет только `service_role`; у `anon` прав нет.
- `public.payment_events` (`provider`, `event_id`, `received_at`; PK `(provider, event_id)`) — журнал идемпотентности webhooks для E7. Доступ только у `service_role` (select, insert), политик нет.

Функция `public.entitlement_for_pc(p_pc_id uuid) → (state, plan, features[])` — SECURITY DEFINER, `search_path = ''`, EXECUTE только у `service_role`. Права считаются **по владельцу ПК** (`my_pcs.user_id`), а не по подключившемуся:

| Условие | state | plan | features |
|---------|-------|------|----------|
| ПК не привязан | `unlinked` | `free` | `{}` |
| есть подписка `active`/`canceled` с `current_period_end > now()` | `active` | `pro` | `profiles`, `rgb.sync`, `automations`, `monitoring.extended`, `files.unlimited`, `screen.video` (BE-1, миграция `20261128000011`) |
| иначе, последняя подписка (по `updated_at`) `refunded`/`revoked` | `revoked` | `free` | `{}` |
| иначе (нет подписки, срок прошёл, `expired`) | `active` | `free` | `{}` |

Граничные случаи (тесты `period_end_equals_now_free`, `period_end_null_active_free`, `tie_broken_by_id_stable`):
- `current_period_end = now()` — срок уже не действует (сравнение строгое `>`): `active`/`free`.
- `active` с `current_period_end = NULL` — Pro **не** даётся (`NULL > now()` ложно): `active`/`free`. Подписка без даты окончания считается неоплаченной; сервер оплаты обязан всегда ставить дату.
- Несколько подписок с одинаковыми `updated_at` и `created_at` — «последняя» определяется по `id desc`; результат стабилен между вызовами.

## Вход ПК и лимиты частоты (миграция `20261123000005_pc_login.sql`)

Схема device-code: ПК показывает короткий код, пользователь вводит его в приложении, ПК опрашивает сервер. Коды генерирует Edge Function (E3-7); в базу попадают **только 32-байтные хэши** (`check`), открытые коды не хранятся. Хэш — **HMAC-SHA-256 с секретом (pepper) в секретах Supabase Edge**, переменная `CODE_HASH_PEPPER` (не в БД, не в репозитории): утечка таблицы не позволяет перебрать короткий `user_code` офлайн. Формат в SQL не меняется (32 байта); тесты используют SHA-256 как заменитель.

Миграция правится на месте, а не новой `…000005b`: она ещё не применялась в облаке, а смена сигнатур `pc_login_start`/`pc_login_consume` новой миграцией потребовала бы `drop function` и дублирования всего кода.

Таблицы (RLS включена и принудительна, политик нет, доступ только у `service_role`; `anon` и `authenticated` прав не имеют):

- `public.pc_keys` (`pc_id` PK → `my_pcs` с каскадным удалением, `public_key_spki` bytea, `created_at`) — публичный ключ ПК для подписи запросов. Это ключ входа в аккаунт, а не ключ сопряжения: доступа к ПК он не даёт.
- `public.pc_login_codes` (`id`, `pc_id`, `public_key_spki` — новый ключ, `prev_key_spki` — ключ из `pc_keys` на момент start или null при первой привязке, `display_name`, `device_code_hash` unique, `user_code_hash` unique, `described_by`/`described_at`, `approved_by`/`approved_at`, `consumed_at`, `created_at`, `expires_at = now() + 5 мин`, `last_poll_at`, `attempts` — число опросов).
- `public.pc_login_nonces` (`nonce` bytea 16..32 байт PK, `created_at`) — одноразовые nonce подписанных запросов start и consume (общее пространство).
- `public.rate_limits` (`bucket`, `key`, `window_start`, `count`; PK из трёх первых) — счётчики фиксированного окна.

`display_name` (1..64 символа) не может содержать символы категорий Unicode Cc, Cf, Zl и Zp (управляющие, bidi-переключатели U+202A..U+202E и U+2066..U+2069, нулевой ширины, BOM, теги U+E0000.., разделители строк и абзацев U+2028/U+2029; список — Unicode 15.1). Одинаковые ограничения: `pc_login_codes_display_name_printable` и `my_pcs_display_name_printable` (последнее действует и на переименование пользователем). Тестовый кластер создаётся в UTF-8, как в Supabase.

### Подписи запросов ПК

Подпись ECDSA P-256 (ключ ПК, SPKI DER) проверяет Edge Function; SQL получает от неё **ключ, которым подпись проверена** (`p_signer_spki`), `nonce` и `ts` из подписанной строки, и сам проверяет, что это правильный ключ, что `ts` в пределах ±300 с от времени сервера (`request.stale`) и что nonce не использовался (`nonce.replay`; nonce записывается даже при последующем отказе). Строки для подписи (ASCII, поля через `|`, `b64u` — base64url без `=`):

```
nexus-pc-login-v1|start|{pcId}|{spkiNewB64u}|{sha256hex(name)}|{nonceB64u}|{ts}
nexus-pc-login-v1|consume|{pcId}|{sha256hex(deviceCode)}|{nonceB64u}|{ts}
```

`pcId` — uuid в нижнем регистре, `ts` — секунды Unix, nonce — 16..32 случайных байт (SQL отвергает другую длину: `request.stale`), `sha256hex(name)` — SHA-256 от UTF-8 имени ПК в нижнем hex (имя подписано, подменить его по дороге нельзя). Edge перед вызовом SQL берёт ключ из `pc_keys` (если есть) и проверяет подпись start им, иначе — новым ключом `spkiNew`; consume — ключом из кода (новым).

Правила привязки (решение владельца, раздел 0):
- **Первая привязка** (нет строки `my_pcs`): start подписан новым ключом (`p_signer_spki = p_spki`).
- **Перепривязка** — только если start подписан **старым ключом** из `pc_keys`. Без подписи, с чужим или только новым ключом — `pc.key_required`, строка кода не создаётся, счётчик start не растёт. Строка `my_pcs` без `pc_keys` (сейчас невозможна) тоже даёт `pc.key_required`.
- Либо после того, как владелец **отпустил ПК** (`pc_release`) или удалил его из `my_pcs` (каскадно удаляется `pc_keys`) — тогда следующий start снова первая привязка. Отдельного «подтвердить перепривязку» нет: это и есть `pc_release`.
- **consume** требует подписи новым ключом кода (proof-of-possession), иначе `pc.key_required`.
- При consume привязка должна совпадать с той, что была при start (`prev_key_spki` = текущий ключ `pc_keys`; при первой привязке — нет `my_pcs`), иначе код аннулируется и `code.invalid`. Так второй код того же нового `pc_id` или код, выданный до `pc_release`, не перехватывает ПК.
- При `ok` (BE-3, миграция 000013) все прочие живые коды того же `pc_id` аннулируются (`expires_at = '-infinity'`) под уже взятой `pc_lock`. Не `now()`: это время начала транзакции, и параллельный consume другого кода, чья транзакция началась раньше, после получения `pc_lock` увидел бы свой код живым и получил второй `ok`. `'-infinity'` меньше любого `now()`, поэтому все проверки `> now()` / `<= now()` (describe, approve, consume, start, entitlement, `pc_cleanup`) считают код истёкшим, а очистка удаляет его при ближайшем запуске. Итог: describe, approve и consume по ним дают `code.invalid` (ответ describe такой же, как у истёкшего кода). Так второй код перепривязки тем же ключом, одобренный другим аккаунтом, не перехватывает ПК. На `pcs.limit`, `pending`, `slow_down`, `code.invalid` прочие коды не трогаются. `pc_login_start` не менялся. Тесты: `50_pc_login.sql` (`consume_revoke_*`), `52_describe_rebind.sql` (`voided_by_consume_describe_like_expired`), `race_tests.sh` (`race_two_codes`: два кода перепривязки, по 3 параллельных consume → ровно один `ok`, одна строка `my_pcs`, одна живая семья refresh, живых кодов ПК нет).

### Функции

Все SECURITY DEFINER, `search_path = ''`. Ошибки предметной области возвращаются **значением**, а не исключением: иначе откат транзакции стёр бы увеличение счётчика попыток и запись nonce.

| Функция | Кто вызывает | Результат |
|---------|--------------|-----------|
| `rate_limit_hit(bucket, key, limit, window_sec) → boolean` | `service_role` (Edge: вход, коды, refresh) | `true`, если попытка в пределах лимита; счётчик растёт при каждом вызове |
| `pc_login_start(pc_id, spki, name, device_code_hash, user_code_hash, signer_spki, nonce, ts) → table(status text, rebind boolean)` (BE-4, миграция 000014) | `service_role` | `rebind` = ПК уже привязан на момент старта (то же значение, что решает запись `prev_key_spki`), только при `ok`; на прочих статусах `false`. `status`: `ok` / `pc.key_required` / `request.stale` / `nonce.replay` / `rate.limited` (больше 5 принятых стартов за 10 мин на `pc_id` или уже 3 живых кода у `pc_id`) |
| `pc_login_describe(user_code_hash) → (status, display_name, requested_at, rebind)` | `authenticated` | шаг 1: `ok` с именем ПК, временем запроса и `rebind = (prev_key_spki is not null)` — снимок на момент start, вычисляется в том же `UPDATE … RETURNING`, без обращения к `my_pcs`/`pc_keys` (BE-2, миграция 000012; без `pc_id` и ключей) / `code.invalid` / `rate.limited` (у обоих `rebind = null`); помечает код `described_by = auth.uid()` |
| `pc_login_approve(user_code_hash) → text` | `authenticated` | шаг 2: `ok` / `code.invalid` / `rate.limited` / `pcs.limit`; только если тот же пользователь сделал describe. `pcs.limit` (BE-1) — у пользователя уже 20 ПК, кроме ПК этого кода (то же условие и та же advisory-блокировка по `user_id`, что у триггера `my_pcs_enforce_limit`); код не одобряется и остаётся живым. Лимит проверяется только для действительного кода, поэтому чужой и неизвестный код всегда дают `code.invalid`. Проверка в `pc_login_consume` остаётся (гонка approve → новый ПК → consume) |
| `pc_login_consume(device_code_hash, refresh_hash, signer_spki, nonce, ts) → (status, pc_id, user_id, rebound)` | `service_role` | `ok` / `pending` / `slow_down` / `code.invalid` / `pcs.limit` / `pc.key_required` / `request.stale` / `nonce.replay`; при `ok` сохраняет `refresh_hash` как первый refresh новой семьи (E3-6); `refresh_hash` не 32 байта — исключение |
| `pc_release(pc_id) → text` | `authenticated`, владелец | `ok` (удаляет `my_pcs` и каскадно `pc_keys`, вызывает `pc_revoke_refresh_tokens`, аннулирует живые коды ПК) / `pc.not_found` (и для чужого ПК) |
| `cleanup()` | `service_role`; расписание pg_cron — в облаке, позже | удаляет просроченные и использованные коды, nonce старше 1 ч, окна `rate_limits` старше суток, просроченные refresh-токены ПК, события `account_events` старше 90 дней (BE-4); использованные refresh-токены старше 7 дней удаляет сама ротация |
| `pc_revoke_refresh_tokens(pc_id, old_user)` | только изнутри `pc_login_consume` и `pc_release` | вызывает `pc_revoke_all(pc_id)` (E3-6) |
| `pc_nonce_use`, `pc_lock`, `pc_approve_gate` | только изнутри функций выше | проверка ts/nonce; advisory-блокировка по `pc_id`; общий лимит describe/approve |

Правила:
- **Одобрение в два шага.** describe и approve делят один лимит: 10 вызовов за 10 мин на пользователя, затем 10000 за 10 мин на всех (бакет `pc_login_approve_global`, тревожный предохранитель; основная защита — лимит по аккаунту и лимит по IP в Edge). Счётчик пользователя растёт при каждом вызове, неудачные тоже; глобальный — только если лимит пользователя пройден, поэтому один аккаунт не может заблокировать одобрение всем. describe не перехватывает код, уже помеченный другим пользователем (`described_by`): тот же `code.invalid`, тот же путь и счётчик. Неизвестный, просроченный, аннулированный, одобренный и использованный код дают одинаковый `code.invalid` одним путём (одна проба уникального индекса) — существование кода не раскрывается.
- **Опрос consume:** не чаще 1 раза в 5 с (иначе `slow_down`, опрос всё равно считается и `last_poll_at` обновляется), не больше 150 опросов на код — 151-й аннулирует код (`code.invalid`). Неподписанные опросы не считаются.
- `pc_login_consume` одноразовый: сначала `pc_id` сериализуется advisory-блокировкой (`pc_lock`, её же берут start и `pc_release`), затем строка кода блокируется `FOR UPDATE`. Порядок блокировок везде один (`pc_lock` → строки кодов), поэтому взаимной блокировки release ↔ consume нет. Из параллельных consume одного кода или разных кодов одного `pc_id` `ok` получает ровно один, остальные — `code.invalid`, без `unique_violation`.
- После consume создаётся или обновляется `my_pcs` (имя из кода, `platform = windows`) и `pc_keys`. Если ПК был привязан к другому аккаунту (start подписан старым ключом) — перепривязка к одобрившему, `rebound = true` и вызов `pc_revoke_refresh_tokens` для старой привязки.
- Лимит 20 ПК соблюдается и при consume: при переполнении — `pcs.limit`, код не тратится и годен до истечения срока.
- **Лимиты start:** счётчик на `pc_id` (5 за 10 мин) растёт только для запросов, прошедших проверку ключа, — чужой неподписанный трафик не может исчерпать лимит настоящего ПК; не больше 3 живых кодов на `pc_id`. **Лимит по IP делает Edge Function** (SQL IP не видит и не хранит; `rate_limit_hit` с ключом-хэшем IP, без записи самого IP).

### Требования к Edge (E3-7)

Обязательно реализовать в Edge Function до запуска входа ПК:

- `p_signer_spki` — только ключ, которым **реально проверена** подпись: для start — ключ из `pc_keys`, если он есть, иначе `spkiNew` из запроса; для consume — ключ кода (новый ключ из `pc_login_codes`). Не брать ключ из полей запроса без проверки подписи.
- `nonce` и `ts` передавать в SQL только из подписанной строки; nonce — 16..32 байт.
- Сверять `pcId` подписанной строки с запросом и с кодом; для consume — `sha256hex(deviceCode)` из подписанной строки с присланным `deviceCode`; для start — `sha256hex(name)` с присланным именем.
- Хэши кодов — HMAC-SHA-256 с `CODE_HASH_PEPPER` (секрет Edge, не в БД и не в репозитории).
- `user_code` — 8 символов из алфавита в 32 символа без похожих (без `0/O`, `1/I/L` и т. п.), генерация через CSPRNG с отбраковкой (rejection sampling, без смещения по модулю). `deviceCode` — не меньше 128 бит из CSPRNG.
- Лимиты по хэшу IP (`rate_limit_hit`, ключ — HMAC от IP, сам IP не хранится) для start, consume, describe и approve, плюс общий лимит start на всех.
- Строгий разбор SPKI: только `id-ecPublicKey` с кривой P-256 (`prime256v1`), несжатая точка на кривой, без лишних байт; другое — отказ до вызова SQL.
- До запуска — расписание `cleanup()` в pg_cron (например, раз в 10 мин).

Для refresh ПК (аудит E3-6):
- Подпись refresh-запроса проверяется **до вызова SQL**; `p_signer_spki` — только ключ, которым подпись реально проверена (ключ ПК из `pc_keys`), не из полей запроса.
- Новый refresh-токен генерирует сервер, не меньше 256 бит (`REFRESH_DERIVE_KEY`, схема выше); первый — CSPRNG. Хэши — `REFRESH_HASH_PEPPER`.
- Новый токен и токен прав отдаются ПК **только при `ok`**.
- Pro проверяется по `user_id`, возвращённому `pc_rotate_refresh`, при каждой выдаче токена прав. Сам `user_id` ПК не отдаётся.
- Ответы ПК: `revoked` — без уточнения причины. На любой не-`ok` (кроме `rate.limited`, `request.stale`, `nonce.replay` — их можно повторить позже с новым nonce) ПК стирает refresh; на `reuse.detected` — повторный вход и событие в журнал безопасности (Edge и агент).
- ПК хранит refresh защищённо: DPAPI (область пользователя службы) и ACL на файл.
- `cleanup()` по расписанию pg_cron (то же, что выше).

Тесты: `tests/sql/50_pc_login.sql` (105 проверок) и `tests/race_tests.sh` (вызывается из `run_sql_tests.sh`; параллельные сессии `psql`: 4 одновременных consume одного кода → ровно один `ok`; 25 одновременных consume для одного аккаунта → ровно 20 ПК; два одобренных кода одного нового `pc_id`, по два consume на каждый → ровно один `ok`, ни одного исключения; один nonce в 4 параллельных start → ровно один `ok`; `pc_release` владельцем параллельно с consume одобренного кода перепривязки, 16 ПК → без deadlock и ошибок, на каждый ПК выигрывает ровно одно из двух, итоговое состояние соответствует победителю, refresh старой привязки отозваны).

### Сверка `pcId` с ключом ПК (E4-2, миграция `20261124000010_pc_id_derive.sql`)

`pcId` выводится из постоянного ключа ПК (`docs/API.md`, «Идентификатор ПК»; тест-векторы — `shared/fixtures/pc-id/derive.v1.json`). Ключ не ротируется: потеря ключа = новый ПК с новым `pcId` (решение владельца, `docs/COMMERCIAL_PLAN.md`, раздел 0).

- `public.pc_id_from_spki(bytea) → uuid` — `immutable`, `set search_path = ''`, только `sha256()` из ядра PostgreSQL, без расширений. Для SPKI не ровно 91 байт с префиксом P-256 и `0x04` (сжатая точка, лишние байты, другой алгоритм, `null`) возвращает `null`. Выполнять может только `service_role`.
- `pc_login_start` заменена (`create or replace`, сигнатура, права и ответы прежние). Сразу после `pc_nonce_use`: если `p_pc_id` не равен `pc_id_from_spki(p_spki)` → `pc.key_required` — при первой привязке, при перепривязке и после `pc_release`. Если для `pc_id` в `pc_keys` уже есть ключ, `p_spki` обязан ему равняться (перепривязка с другим ключом → `pc.key_required`, даже если подписано старым ключом). Отказы не учитываются в лимите `pc_login_start` и не создают строк.
- Edge `pc-login-start`: та же проверка (`pcIdFromSpki` в `_shared/pop.ts`) сразу после разбора тела, до любого обращения к БД (до лимита по IP); ответ — `403 pc.key_required`, как при неверной подписи.
- Тесты: `tests/sql/55_pc_id_derive.sql` (13 проверок; все векторы фикстуры читаются из файла, путь передаёт `run_sql_tests.sh` через `-v pcid_fixture`), в `50_pc_login.sql` — перепривязка тем же ключом, отказ при смене ключа, повторная привязка после `pc_release` тем же ключом и отказ чужому ключу; TS — векторы фикстуры и отказ при чужом `pcId` без rpc. Тестовые ключи SQL — `префикс P-256 ‖ 0x04 ‖ 64 одинаковых байта`, `pcId` вычисляется через `pc_id_from_spki`; диапазоны байтов разведены по файлам, т. к. файлы делят одну БД.

## Refresh-токены ПК (миграция `20261123000006_pc_refresh.sql`, E3-6)

Решение владельца: срок refresh ПК — **90 дней, скользящий** (каждая ротация выдаёт новый токен на 90 дней). Токены генерирует сервер (Edge Function), не меньше 256 бит: первый — из CSPRNG, следующие — детерминированно из предыдущего (см. «Повтор после потерянного ответа»). В базу попадает только 32-байтный хэш: **HMAC-SHA-256 с отдельным секретом `REFRESH_HASH_PEPPER`** (не `CODE_HASH_PEPPER`; тесты используют SHA-256). Смена `REFRESH_HASH_PEPPER` делает недействительными **все** refresh: все ПК входят заново.

Таблица `public.pc_refresh_tokens` (`id`, `pc_id` → `my_pcs` с каскадным удалением, `family_id`, `token_hash` unique, `created_at`, `used_at`, `replaced_by_hash` (хэш токена, на который ротирован этот; только хэш), `late_retry_at` (когда для этого токена впервые принят поздний повтор, REF-1; иначе null), `revoked_at`, `expires_at = now() + 90 дней`). RLS включена и принудительна, политик нет, права только у `service_role`. Привязки к пользователю в строке нет: владелец берётся из `my_pcs`, поэтому смена владельца и удаление ПК сразу действуют на токены. У ПК одна живая семья: выдача новой семьи отзывает остальные.

| Функция | Кто вызывает | Результат |
|---------|--------------|-----------|
| `pc_rotate_refresh(old_hash, new_hash, pc_id, signer_spki, nonce, ts) → (status, user_id)` | `service_role` (Edge, подписанный запрос ПК) | `ok` + владелец ПК (Edge выдаёт по нему токен прав) / `reuse.detected` / `revoked` / `rate.limited` / `request.stale` / `nonce.replay`; `new_hash` не 32 байта — исключение |
| `pc_issue_refresh(pc_id, hash) → id` | только изнутри `pc_login_consume` при `ok` | новая семья с первым токеном; прочие семьи ПК отзываются |
| `pc_revoke_all(pc_id)` | только изнутри (`pc_issue_refresh`, `pc_revoke_refresh_tokens` ← перепривязка и `pc_release`) | отзывает все живые токены ПК |

Правила ротации:
- Действующий неиспользованный токен → `used_at` и `replaced_by_hash`, новый токен в той же семье, `ok`.
- Уже использованный, предъявленный **с тем же `new_hash`**, пока новый токен (той же семьи и того же ПК) существует, не использован, не отозван и не просрочен, — повтор после потерянного ответа (см. ниже; REF-1, миграция `20261222000019`, решение владельца 2026-12-22 вместо прежних «не позже 60 с»):
  - не позже 60 с после ротации → `ok` с тем же владельцем, в базе ничего не меняется;
  - позже 60 с, но поздний повтор этого же токена уже был принят → `ok`, ничего не меняется (долгий сбой сервера);
  - позже 60 с впервые → `ok` и отметка `late_retry_at`, если в семье меньше трёх токенов с отметкой за последние 7 дней; иначе отзывается вся семья, `reuse.detected`.
- Любое другое предъявление использованного (другой `new_hash`, новый токен уже использован или просрочен) → отзывается **вся семья**, `reuse.detected` (клон; нужен повторный вход ПК). Новый токен не выдаётся.
- Успешная ротация удаляет токены этого ПК, использованные больше 7 дней назад (кроме тех, у которых отметка `late_retry_at` моложе 7 дней). Предъявленный после чистки токен считается неизвестным: `revoked`, живая семья не отзывается.
- Отозванный, просроченный, неизвестный, чужого `pc_id`, ПК, удалённый из `my_pcs`, а также **подпись не ключом из `pc_keys`** (в том числе для привязанного ПК) → одинаковый `revoked`: по ответу нельзя узнать, привязан ли `pc_id`.
- Лимит — 30 попыток в час на `pc_id` (бакет `pc_refresh`). Считается **каждый** запрос, прошедший проверки nonce, `ts` и ключа, с любым исходом (`ok`, повтор, `reuse.detected`, `revoked`); запросы, отклонённые до проверки ключа, не считаются — чужой трафик без ключа ПК не исчерпает его лимит.
- Первый refresh выдаётся только в `pc_login_consume`, в той же транзакции, что возвращает `ok`: Edge генерирует токен на каждый опрос и передаёт его хэш; сохраняется он ровно один раз — при `ok`. Отдельной выдачи refresh для `service_role` нет. Edge отдаёт токен ПК только при `ok`.
- Перепривязка к другому аккаунту и `pc_release` отзывают токены старой привязки (`pc_revoke_refresh_tokens` → `pc_revoke_all`); удаление строки `my_pcs` удаляет их каскадно.

Подписанная строка ротации (проверяет Edge, E3-7): `nexus-pc-login-v1|refresh|{pcId}|{sha256hex(refreshToken)}|{nonceB64u}|{ts}`.

### Повтор после потерянного ответа (R-1, решение владельца E3-6; правило изменено в REF-1)

Выбранная схема — **детерминированный новый токен**: Edge вычисляет `new = HMAC-SHA-256(REFRESH_DERIVE_KEY, "nexus-pc-refresh-derive-v1|" || old)` (32 байта, base64url) и передаёт в SQL `new_hash = HMAC-SHA-256(REFRESH_HASH_PEPPER, new)`. ПК, не получивший ответ, повторяет запрос с тем же старым токеном — сразу или через дни, пока новый токен не использован (новый nonce и `ts`, новая подпись); Edge получает тот же `new`, его хэш совпадает с `replaced_by_hash`, и SQL возвращает `ok` (при первом повторе позже 60 с ставит отметку `late_retry_at`, иначе ничего не меняет). Edge отдаёт ПК тот же `new`.

Почему так:
- Открытый новый токен нигде не хранится (ни в БД, ни в кэше Edge); в БД — только хэш, как и для остальных токенов.
- Без ключа `REFRESH_DERIVE_KEY` из старого токена новый не вычислить: утечка базы или старого токена в логах не даёт нового.
- Повтор возможен только с ключом ПК (подпись) и только пока новый токен не использован; после его использования старый — `reuse.detected`.
- Обнаружение копии ПК медленнее, чем при прежнем окне 60 с. Копия с ключом ПК, которая обращается по очереди с оригиналом, несколько раз получит те же токены, что и он: поздний повтор принимается для трёх разных токенов семьи за 7 дней. На четвёртом — `reuse.detected`, семья отозвана. При обновлении примерно дважды в сутки копия обнаруживается за несколько дней (расчёт — 2–4 дня).
- Отдельный секрет, а не `REFRESH_HASH_PEPPER` с другим контекстом: разделение назначений; смена `REFRESH_DERIVE_KEY` ломает повтор после потерянного ответа (такие ПК получат `reuse.detected` и входят заново), а смена pepper отзывает всё.

Новый секрет Edge: **`REFRESH_DERIVE_KEY`** (≥ 32 байт из CSPRNG). В `.env.example` его добавляет главная сессия.

**Nonce — общий механизм E3-5** (`pc_nonce_use` + `pc_login_nonces`), а не отдельная таблица `pc_request_nonces(pc_id, nonce)`. Причины: те же требования (16..32 байт, ±300 с, одноразовость, очистка в `cleanup()` через 1 ч) уже реализованы и проверены; глобальная уникальность nonce строже уникальности в паре `(pc_id, nonce)` и при 128+ битах случайности не даёт ложных отказов; подписанная строка содержит имя операции, так что nonce одной операции не подходит к другой.

**Порядок блокировок** (как в E3-5d): `pc_lock(pc_id)` → строка `my_pcs` (`FOR KEY SHARE` в rotate, `FOR UPDATE` в consume, `DELETE` в release) → строки токенов (`FOR UPDATE`). Взаимной блокировки rotate ↔ consume ↔ release нет; из параллельных ротаций одного токена `ok` получает ровно одна.

Функции `000005` (`pc_login_consume`, `pc_revoke_refresh_tokens`, `cleanup`) ссылаются на объекты `000006`; plpgsql разрешает имена при вызове, миграции применяются вместе. Миграции ещё не выпущены, поэтому `000005` поправлена на месте (новый параметр consume).

Тесты: `tests/sql/60_pc_refresh.sql` (77 проверок: в том числе повтор до 60 с → тот же `ok` без изменений, повтор с другим `new_hash` или после использования нового → `reuse.detected`, граница 59 с / 61 с (`ok` без отметки / с отметкой); REF-1: 10 повторов через 30 суток, копия «в ногу» — четвёртый токен → `reuse.detected`, отметки старше 7 дней не в счёт, просроченный новый токен, чистка при ротации; неверный ключ → `revoked` и лимит не растёт) и `tests/race_tests.sh`, проверка 6: четыре сеанса ротируют один токен → ровно один `ok`, один `reuse.detected`, два `revoked`, семья отозвана; проверка 7: повтор старого токена параллельно с ротацией нового, оба порядка принудительно — «повтор первым» → `ok`, `ok`; «ротация первой» → `ok`, `reuse.detected`, семья отозвана. Проверки 5–7 **детерминированы**: на время теста `pc_lock` подменяется тестовой версией, которая после настоящей блокировки ждёт разделяемую advisory-блокировку 4242 (`nexus.barrier = on`); сеанс-контроллер держит её, пока нужное число сеансов не встанет в ожидание блокировки (`pg_stat_activity`), затем отпускает; в конце `pc_lock` восстанавливается из определения, сохранённого `pg_get_functiondef` до подмены, и сверяется с ним (`race_pc_lock_restored`). Хук отзыва `pc_revoke_refresh_tokens` проверяется по каталогу сразу после миграций, до тестов (`run_sql_tests.sh`, тело — ровно вызов `pc_revoke_all`): заглушка роняет прогон; `50_pc_login.sql` подменяет хук на время теста и возвращает оригинал из `pg_get_functiondef` с проверкой (`revoke_hook_restored`). В проверке 5 оба порядка (consume первым и release первым) задаются принудительно в каждом прогоне.

## Права по пользователю и функции чтения для Edge (миграция `20261123000007_entitlement_for_user.sql`, E3-7a)

| Функция | Кто вызывает | Результат |
|---------|--------------|-----------|
| `entitlement_for_user(user_id) → (state, plan, features[])` | `service_role` (Edge, по `user_id` из `pc_login_consume` / `pc_rotate_refresh`) | та же таблица истинности, что у `entitlement_for_pc` для владельца; `user_id = null` → `unlinked` |
| `entitlement_for_pc(pc_id)` | `service_role` | сигнатура и поведение прежние; теперь ищет владельца и вызывает `entitlement_for_user` |
| `pc_key_get(pc_id) → bytea` | `service_role` (Edge) | текущий ключ ПК из `pc_keys` или null; им Edge проверяет подпись refresh и start перепривязки |
| `pc_login_code_key(device_code_hash) → (pc_id, public_key_spki)` | `service_role` (Edge) | живой код (не использован, не истёк): `pc_id` и новый ключ кода для проверки подписи consume; иначе пусто |

Все SECURITY DEFINER, `search_path = ''`, только чтение; EXECUTE отозван у `public`, `anon`, `authenticated`.

Тесты: `tests/sql/70_entitlement_for_user.sql` — 20 проверок (Pro/Free/revoked/истёкший срок/неизвестный пользователь/null; `entitlement_for_pc` совпадает с `entitlement_for_user` владельца для всех ПК всех тестов и прежний `unlinked`; SECURITY DEFINER и `search_path`; EXECUTE только у `service_role` по каталогу и отказ при вызове `anon`/`authenticated`; функции чтения: ключ есть/нет, живой код, использованный/истёкший/неизвестный — пусто). Всего `run_sql_tests.sh`: **248** проверок (228 прежних + 20; с E3-7b — 250).

## App Store: подписки и журнал событий (E7-1, миграция `20261201000016_appstore.sql`)

Решения владельца: семейного доступа нет, пробного периода нет, sandbox разрешён (столбец `environment`), refresh token Apple не хранится.

- `subscriptions`: новые столбцы `original_transaction_id`, `environment` ∈ {`Sandbox`,`Production`}, `app_account_token` (uuid), `auto_renew`, `last_transaction_id`, `last_event_at` (signedDate последнего применённого события). Уникальный индекс `(source, original_transaction_id)` при непустом `original_transaction_id`.
- `status` дополнен: `grace` (льготный период, `current_period_end` = gracePeriodExpiresDate) и `billing_retry` (оплата не прошла, Pro нет). `active` = оплачено; `canceled` = автопродление выключено, период идёт; `expired`/`refunded`/`revoked` без изменений.
- `entitlement_for_user`: Pro дают `active`, `canceled`, `grace` при `current_period_end > now()`. Сигнатура и список фич прежние; `entitlement_for_pc` делегирует сюда.
- `payment_events`: nullable `notification_type`, `environment`. `user_id` и email не добавляются (E3-8).
- RLS и гранты таблиц не менялись: клиенты только читают свои строки `subscriptions`, пишет только `service_role`.

### `apply_appstore_event(...) → 'applied' | 'duplicate' | 'stale'`

Параметры: `p_event_id, p_env, p_type, p_user, p_otid, p_product, p_status, p_period_end, p_revoked_at, p_auto_renew, p_signed_at, p_txid` (`p_txid text default null` — transactionId, пишется в `last_transaction_id`; null оставляет прежнее значение). SECURITY DEFINER, `search_path = ''`, EXECUTE только у `service_role`. Один вызов — одна транзакция:
1. insert в `payment_events` (`provider='appstore'`); конфликт → `duplicate`, ничего не меняется.
2. `p_otid = null` (уведомление TEST) → только журнал, `applied`.
3. Advisory-lock по `original_transaction_id`, затем поиск строки `source='appstore'`. Есть строка и `p_signed_at < last_event_at` → `stale` (строка не меняется, событие остаётся в журнале). Иначе обновление статуса, продукта, срока, `environment`, `auto_renew`, `last_event_at`. Владелец (`user_id`) существующей строки событием не меняется.
4. Строки нет: при `p_user = null` — исключение `no_data_found` (откатывается и запись журнала, Apple сможет повторить); иначе создаётся строка с `user_id = app_account_token = p_user`.

Владелец существующей подписки событием App Store не меняется, даже если appAccountToken другой (решение владельца E7-1). Событие без пользователя для неизвестной подписки даёт исключение, Edge отвечает 500, Apple повторяет (решение E7-1). `account_delete` не менялся: строки `subscriptions` удаляются, как раньше.

**Изменено в E7-2 (миграция `20261201000017_appstore_fix.sql`, решения владельца по аудиту E7-1, B/C/D):** сигнатура и гранты те же, результат — `'applied' | 'duplicate' | 'stale' | 'owner_mismatch' | 'orphan' | 'rejected'`:
- `p_period_end > now() + 400 дней` → `rejected`, **ничего не пишется** (ни журнал, ни подписка); Edge отвечает 400.
- `p_auto_renew = null` не затирает сохранённое `auto_renew` (`coalesce`). `p_status = null` (`DID_CHANGE_RENEWAL_PREF`): статус, `current_period_end` и `revoked_at` остаются, обновляется продукт; без существующей строки → `orphan`.
- Строка есть и `p_user` ≠ её `user_id` (один Apple ID — несколько аккаунтов Nexus) → `owner_mismatch`: событие в журнале, подписка и `app_account_token` **не меняются**, Pro остаётся у первого покупателя. `app_account_token` событием больше не перезаписывается никогда. Проверка идёт до `stale`.
- Строки нет и `p_user = null`, или `p_user` нет в `auth.users` (удалённый аккаунт) → `orphan`: событие в журнале, строка не создаётся, исключения нет (Edge отвечает Apple 200). Пункт 4 выше и исключение `no_data_found` больше не действуют.

Тесты: `tests/sql/75_appstore.sql` — 34 проверки после E7-2 (`auto_renew` = null сохраняет значение; `p_status` = null сохраняет статус и срок, меняет продукт и не создаёт строку; `owner_mismatch` с журналом и неизменной строкой/токеном; `orphan` без пользователя и для несуществующего пользователя, повтор orphan → `duplicate`; предел 400 дней для новой и существующей подписки без записи, 399 дней принимается), `race_tests.sh` п. 9 — два параллельных вызова по одному `original_transaction_id` (обе `applied`, одна строка, без ERROR) и один `event_id` дважды параллельно (`applied` + `duplicate`). Исходные 25 проверок E7-1 (`p_txid`: запись, обновление, сохранение при null; гранты и SECURITY DEFINER; отказ `authenticated` в EXECUTE и в записи `subscriptions`/`payment_events`; новая строка и журнал; `duplicate` без изменений; обновление; `stale` без изменений; владелец не меняется; `p_user=null` без строки — теперь `orphan`; TEST — только журнал; неверный `environment`; уникальность; `grace` → pro, истёкший `grace` и `billing_retry` → free; refunded и revoked → `revoked`; RLS — чужие строки не видны). Всего `run_sql_tests.sh`: после E7-1 — 383, после E7-2 — **394** проверки.

## Edge Functions (E3-7a: `pc-login-start`, `pc-login-poll`, `pc-token`)

Контракт — `docs/API.md`, «Сервер прав (HTTPS, служба ПК и приложение)». Код — `supabase/functions/<имя>/index.ts`, общие модули — `supabase/functions/_shared/`. Только WebCrypto и `fetch`, без пакетов; код запускается в Deno (Supabase Edge) и в Node 22 (тесты). `index.ts` экспортирует `createHandler(deps)`; `Deno.serve` вызывается только в Deno (`serveOnDeno`), тесты подставляют поддельную БД.

### Общие модули

| Модуль | Что делает |
|--------|-----------|
| `http.ts` | только `POST` (иначе `405 bad.request`) и `Content-Type: application/json` (параметры вроде `charset` допускаются); тело читается потоком и обрывается после 8192 байт (`413 bad.request`), `Content-Length` больше 8192 — отказ сразу; строгий UTF-8 и собственный строгий разбор JSON (дубликат ключа на любом уровне, не-объект, лишнее/отсутствующее поле, неверный тип, нецелое число — `400 bad.request`); ответы `{...}` или `{"error":c[,"retryAfter":n]}` с `Retry-After`; любое исключение — `500 {"error":"internal"}` без текста; одна строка журнала на запрос: `{"fn","status","ms"}` |
| `pop.ts` | строгий b64u (алфавит base64url, без `=`, длина ≠ 1 mod 4, каноничность — повторное кодирование совпадает); SPKI — ровно 91 байт, побайтно равный префикс DER `id-ecPublicKey` + `prime256v1` + BIT STRING из 66 байт, затем `0x04‖X‖Y`, точка проверяется `importKey` (не на кривой — отказ); подпись — ровно 64 байта P1363, `crypto.subtle.verify` ECDSA P-256/SHA-256; строки подписи собирает сервер (раздел «Подписи запросов ПК»); `nonce` 16..32 байт, `pcId` — UUID в нижнем регистре, `ts` — целое 1..4102444800, `sha256hex` — нижний hex SHA-256 от UTF-8 строки |
| `codes.ts` | HMAC-SHA-256, коды, refresh (ниже) |
| `db.ts` | интерфейс `Db.rpc(name, args, {userJwt?})`; реализация — `fetch` к `SUPABASE_URL/rest/v1/rpc/<name>` с `service_role` (или JWT пользователя для E3-7b); `bytea` передаётся как `\x` + нижний hex; ошибка HTTP — исключение без тела и аргументов (→ 500); чтение конфигурации; выпуск токена прав |
| `ratelimit.ts` | лимиты по IP через `rate_limit_hit` |

### Коды и refresh в Edge

- Секреты `CODE_HASH_PEPPER`, `REFRESH_HASH_PEPPER`, `REFRESH_DERIVE_KEY`, `ENT_SUB_KEY` (E3-7c, E7-4) — **строгий стандартный base64** (RFC 4648 §4: алфавит `A–Z a–z 0–9 + /`, обязательное дополнение `=`, без пробелов и переводов строки, канонические хвостовые биты; b64u не принимается). После декодирования — **не меньше 32 байт**; ключ HMAC — декодированные байты. Генерация: `openssl rand -base64 32`. Читаются один раз на процесс (`configOnce`) вместе с `ENT_KID`, `ENT_SIGNING_KEY_PKCS8_B64` (ключ проверяется импортом), `ENT_ISS`; `SUPABASE_URL`, `SUPABASE_SERVICE_ROLE_KEY`, `SUPABASE_ANON_KEY` проверяются при создании клиента БД (`dbFromEnv`). Чего-то нет, секрет не base64 или короче — **любой** запрос получает `500 internal` до разбора тела и до SQL, имя переменной в ответ и журнал не попадает. Ключ подписи и `iss` проверяются заранее, чтобы `ok` в SQL (код использован, refresh сохранён) не закончился ошибкой подписи токена.
- **Алфавит `userCode` — 31 символ:** `23456789ABCDEFGHJKMNPQRSTUVWXYZ` (цифры 2–9 и латиница без `I`, `L`, `O`; без `0`, `1`). Из 36 символов `[0-9A-Z]` без пяти похожих остаётся ровно 31, поэтому 32 символа без смешения невозможны. Длина 8 символов (≈ 39,6 бита). Генерация — `crypto.getRandomValues`, отбраковка: байты ≥ 248 (= 8·31) отбрасываются, символ = байт mod 31 — смещения нет. Ввод нормализуется: верхний регистр, удаляются пробелы и дефисы, затем ровно 8 символов алфавита.
- `deviceCode` — 32 байта CSPRNG в b64u (256 бит).
- Хэши кодов: `HMAC-SHA-256(CODE_HASH_PEPPER, UTF-8 строки кода)` — для `deviceCode` это его b64u-строка, для `userCode` — нормализованные 8 символов. В подписанной строке consume — `sha256hex` той же b64u-строки `deviceCode`.
- Refresh: первый — 32 байта CSPRNG в b64u; новый — `b64u(HMAC-SHA-256(REFRESH_DERIVE_KEY, "nexus-pc-refresh-derive-v1|" ‖ old))`, где `old` — b64u-строка (ASCII) старого токена; хэш — `HMAC-SHA-256(REFRESH_HASH_PEPPER, b64u-строка токена)`. Побайтно совпадает со схемой «Повтор после потерянного ответа» (тест сверяет с `node:crypto`).
- В БД уходят только 32-байтные HMAC; открытые коды, refresh, токены прав, IP и `user_id` в журнал не пишутся (тесты перехватывают `console.*` и аргументы `rpc`).

### Лимиты по IP

Ключ — `b64u(HMAC-SHA-256(CODE_HASH_PEPPER, "nexus-ip-v1|" + ip))`; сам IP не хранится, не логируется и не передаётся в SQL. Проверяются после разбора тела и **до** проверки подписи и обращений к ключам.

| Бакет | Лимит | Эндпоинт |
|-------|-------|----------|
| `edge_ip_start` | 20 за 600 с на IP | `pc-login-start` |
| `edge_start_global` | 2000 за 600 с на всех (ключ `all`; только если лимит IP пройден) | `pc-login-start` |
| `edge_ip_poll` | 300 за 600 с на IP | `pc-login-poll` |
| `edge_ip_token` | 60 за 3600 с на IP | `pc-token` |
| `edge_ip_approve` | 30 за 600 с на IP (общий) | `pc-login-describe`, `pc-login-approve` |
| `edge_ip_unlink` | 30 за 600 с на IP | `pc-unlink` |

Превышение — `429 {"error":"rate.limited","retryAfter":<длина окна>}`. `rate.limited` из SQL: start — `retryAfter` 600, pc-token — 3600.

**IP клиента** (E3-7c, E7-1) — одна функция `clientIp(req)` в `_shared/ratelimit.ts`: 1) `cf-connecting-ip`, если это синтаксически верный IPv4/IPv6; 2) иначе **последний** элемент `X-Forwarded-For` (его дописывает ближайший прокси; первые элементы задаёт клиент и может подделать); 3) иначе общий бакет `unknown`. Тесты: клиентский `X-Forwarded-For: 1.2.3.4, <real>` → `<real>`; `cf-connecting-ip` приоритетнее; неверный `cf-connecting-ip` игнорируется.

**Проверить на стенде Supabase эхо-функцией до продакшена:** какие заголовки (`cf-connecting-ip`, `X-Forwarded-For`, их порядок) реально приходят в Edge Function при прямом запросе и при запросе с поддельными заголовками. **Лимиты по IP — вспомогательные**: основная защита — лимиты в SQL по `pc_id`/коду/пользователю и подписи ПК.

**Общий бакет `edge_start_global`** (E7-2) расходуется только после успешной проверки подписи start; лимит по IP — по-прежнему до подписи. Неподписанные и плохо подписанные запросы общий бакет не тратят (тест в `pc_login.test.ts`).

### Эндпоинты

Порядок во всех трёх: конфигурация → метод → тело → формат полей → лимит IP → выбор ключа и проверка подписи → SQL → ответ.

- **`pc-login-start`** `{pcId, spki, name, nonce, ts, sig}`. `name` — 1..64 символа, без непарных суррогатов и Cc/Cf/Zl/Zp (иначе `bad.request`, SQL-ограничение остаётся второй линией). Ключ подписи: `pc_key_get(pcId)`, если есть, иначе `spki`. Подпись неверна → `pc.key_required` **без** `pc_login_start`. Затем `deviceCode`, `userCode`, их HMAC и `pc_login_start(..., p_signer_spki = ключ проверки, p_nonce/p_ts — из подписанной строки)`. `ok` → `{deviceCode, userCode, expiresIn: 300, interval: 5, rebind}` (BE-4; строка SQL без булева `rebind` → `500 internal`, внутренняя ошибка `bad start row`; журнал по-прежнему только `fn`, `status`, `ms`); `pc.key_required`, `request.stale`, `nonce.replay`, `rate.limited` — как есть; любой другой ответ SQL — `500 internal`.
- **`pc-login-poll`** `{pcId, deviceCode, nonce, ts, sig}`. `deviceCode` — ровно 32 байта b64u. `pc_login_code_key(HMAC(deviceCode))`: нет живого кода или его `pc_id` ≠ `pcId` → `code.invalid`; подпись consume не ключом кода → `pc.key_required`; в обоих случаях `pc_login_consume` не вызывается. На каждый опрос — новый refresh из CSPRNG, в SQL — его HMAC. `ok` → токен прав по `user_id` из consume, ответ `{refreshToken, entitlement, entitlementState}` (без `user_id`, `rebound`); `pending` → `202 {"error":"pending"}`; `slow_down` → `retryAfter` 5; остальные статусы consume — как есть.
- **`pc-token`** `{pcId, refreshToken, nonce, ts, sig}`. `refreshToken` — ровно 32 байта b64u. Ключ — только `pc_key_get(pcId)`; нет ключа или подпись неверна → `revoked` без `pc_rotate_refresh`. `new = derive(old)`, `pc_rotate_refresh(HMAC(old), HMAC(new), pcId, ключ, nonce, ts)`. `ok` → токен прав по `user_id` из rotate и `{refreshToken: new, ...}`; повтор тем же старым токеном даёт тот же `new`. `revoked`, `reuse.detected`, `rate.limited`, `request.stale`, `nonce.replay` — как есть; на `reuse.detected` — строка журнала безопасности `{"security":"pc.refresh_reuse","pcId":...}` (`console.warn`, без токенов и `user_id`).

HTTP-статусы (вторичны, клиент смотрит на `error`): 200 — успех; 202 — `pending`; 400 — `bad.request`, `request.stale`, `code.invalid`; 401 — `revoked`, `reuse.detected`, `auth.required`; 403 — `pc.key_required`; 404 — `pc.not_found`; 405/413 — `bad.request`; 409 — `nonce.replay`, `pcs.limit`; 429 — `rate.limited`, `slow_down`; 500 — `internal`.

**Выпуск токена прав** (`issueEntitlement`): `entitlement_for_user(user_id)` — по `user_id`, который вернул consume или rotate, а не по текущему `my_pcs`; `signEntitlement` с `kid = ENT_KID`, ключом `ENT_SIGNING_KEY_PKCS8_B64`, `iss = ENT_ISS`, `sub = "u_" + b64u(HMAC-SHA-256(ENT_SUB_KEY, "nexus-ent-sub-v1|" + user_id + "|" + pcId))` (E3-7c, E7-3: непрозрачен, без ключа не обратим и не связывает разные ПК одного пользователя; стабилен для пары пользователь–ПК; смена `ENT_SUB_KEY` меняет `sub` во всех новых токенах), `pcId`, `plan`/`features`, `ttlSec = 86400`, `graceSec = 604800`. `state = revoked` → токен `plan: "free"`, `features: []` и `entitlementState: "revoked"`; `unlinked` → `revoked` без токена. Если после `ok` в SQL выпуск всё же падает (сбой БД), ответ `500`, выданный refresh теряется — ПК входит заново (для pc-token повтор с тем же старым токеном вернёт тот же `new`, пока `new` не использован).

- **pc-token** (E7-6): повтор с тем же старым токеном после `500` из-за сбоя выпуска идемпотентен, пока `new` не использован, — тот же `new` и новый токен прав (тест `audit_e3_7c.test.ts` с подставной БД: первый выпуск падает, второй нет; правило повтора в SQL проверяет `60_pc_refresh.sql`).
- **pc-login-poll**: сбой выпуска после `ok` в `pc_login_consume` (код уже использован, refresh сохранён) ведёт к `500`; ПК начинает **вход заново**. Принято: редкий случай, вход повторяется пользователем.

Тесты (`run_ts_tests.sh`, подставная БД): `http.test.ts`, `pop.test.ts`, `codes.test.ts`, `pc_login.test.ts`, `pc_token.test.ts` и прежний `entitlement.test.ts` — всего **47** тестов `node --test` (E3-7a; с E3-7b — 59); выданные токены (Pro, Free, revoked) проходят `verify_tokens.py` с `iss = nexus-test-issuer`. Вспомогательный модуль — `tests/ts/_helpers.ts` (секреты случайные на каждый прогон).

### Эндпоинты приложения (E3-7b: `pc-login-describe`, `pc-login-approve`, `pc-unlink`)

Порядок: конфигурация → метод → JWT → тело → лимит IP → SQL от имени пользователя → ответ.

- **JWT.** Нужен заголовок `Authorization: Bearer <JWT>`; Edge проверяет только форму (три части b64u, до 4096 символов) и передаёт JWT в PostgREST как есть (`rpc(..., {userJwt})`): `Authorization` — JWT пользователя, `apikey` — **публичный `SUPABASE_ANON_KEY`** (E3-7c, E7-5; `service_role` рядом с JWT пользователя не передаётся, он только для служебных вызовов, где стоит в обоих заголовках). Так `auth.uid()` работает в SQL. **Для стенда:** проверить, что `auth.uid()` в `pc_login_approve`/`pc_release` берётся из JWT пользователя, а запрос с anon-ключом без JWT получает отказ. Edge JWT не декодирует. Нет заголовка или форма неверна → `401 auth.required`, SQL не вызывается. PostgREST отверг JWT (401/403: истёк, чужая подпись, роль `anon`) → `401 auth.required` (`_shared/auth.ts`, `_shared/db.ts`). `rate_limit_hit` по-прежнему вызывается с `service_role`.
- **Лимит IP** (до SQL): `edge_ip_approve` — 30 за 600 с на IP, общий для describe и approve; `edge_ip_unlink` — 30 за 600 с. Лимит аккаунта (10 за 10 мин, `pc_approve_gate`) — в SQL; `rate.limited` из SQL — `retryAfter` 600.
- **`pc-login-describe`** `{userCode}`: нормализация (верхний регистр, без пробелов и дефисов). Не 8 символов алфавита → `code.invalid` (не `bad.request`), запрос уже учтён в лимите IP, SQL не вызывается. Иначе `pc_login_describe(HMAC(CODE_HASH_PEPPER, код))` → `{displayName, requestedAt, rebind}` (`requestedAt` — RFC 3339 UTC без долей секунды, `2026-11-23T10:00:00Z`; `rebind` — bool из SQL; если в строке `ok` он не bool — 500 `bad describe row`, значения по умолчанию нет; `rebind`, `userCode`, его хэш и `displayName` в журнал не пишутся). Неизвестный, чужой, просроченный, одобренный код — побайтно одинаковый `400 {"error":"code.invalid"}`.
- **`pc-login-approve`** `{userCode}`: то же, `pc_login_approve` → `{}` / `code.invalid` / `rate.limited`.
- **`pc-unlink`** `{pcId}` (UUID в нижнем регистре, иначе `bad.request`): `pc_release(pcId)` → `{}` / `404 pc.not_found` (и для чужого ПК).
- В ответах нет `pcId`, ключей и `user_id`; открытый `userCode`, JWT и IP не попадают в журнал и аргументы `rpc` (в SQL — только HMAC). Любой другой статус SQL — `500 internal`.

**Принятое исключение advisor (E7-2):** SECURITY DEFINER-функции `pc_login_describe`, `pc_login_approve` и `pc_release` доступны роли `authenticated` **намеренно**: они вызываются от имени пользователя через PostgREST, сами берут `auth.uid()` и проверяют владельца/код внутри. Предупреждение Supabase advisor «security definer function executable by authenticated» для них принято владельцем и не исправляется.

### App Store: `appstore-notify` и `appstore-verify` (E7-2)

Общий модуль `_shared/appstore.ts` (без зависимостей, WebCrypto + собственный минимальный разбор DER):
- **Проверка JWS Apple** (`verifyAppleJws`): `alg = ES256`, `x5c` ровно из 3 сертификатов [лист, промежуточный, корень]. SHA-256 DER корня сравнивается с закреплённой константой `APPLE_ROOT_CA_G3_SHA256` = `63343abf…3e9179` (Apple Root CA - G3, ECDSA P-384, до 2039 г.). Все три сертификата действительны на текущий момент; у промежуточного есть OID `1.2.840.113635.100.6.2.1`, у листа — `1.2.840.113635.100.6.11.1`; подписи корень→корень, корень→промежуточный, промежуточный→лист (ecdsa-with-SHA256/384, P-256/P-384, совпадение issuer/subject); подпись JWS — ключом листа P-256. Отпечаток корня в тестах подменяется только параметром функции (`rootSha256`), переменной окружения для этого нет. X.509 (E7-2-FIX L-3): `basicConstraints cA = true` обязателен у корня и промежуточного, у листа `cA = true` запрещён (расширение может отсутствовать); неизвестное critical-расширение (известны basicConstraints, keyUsage, extKeyUsage, маркеры Apple) → отказ; дубли расширений → отказ. Результат проверки подписей цепочки кэшируется на время жизни процесса по SHA-256 конкатенации `x5c` и отпечатку корня (не более 64 записей, вытеснение самой старой); сроки, OID, basicConstraints и подпись самого JWS проверяются при каждом вызове.
- **JWT для App Store Server API** (`ascJwt`): ES256, `kid = ASC_KEY_ID`, `iss = ASC_ISSUER_ID`, `aud = "appstoreconnect-v1"`, `bid = APPLE_BUNDLE_ID`, `exp − iat = 300 с`. Ключ — PEM `.p8` из `ASC_PRIVATE_KEY_P8` (допускаются буквальные `\n`). Значения не логируются.
- **Продукты:** `<APPLE_BUNDLE_ID>.pro.monthly` → `pro_monthly`, `<APPLE_BUNDLE_ID>.pro.yearly` → `pro_yearly`; другие продукты игнорируются.
- **Окружение:** `Production` всегда; `Sandbox` — только при `APPSTORE_ALLOW_SANDBOX=true` (ровно эта строка; решение владельца — до релиза). `environment` всегда пишется в журнал и подписку. Для `Production`-уведомлений обязателен `APPLE_APP_APPLE_ID` и совпадение `appAppleId`.

Источник данных (решение D): статус, срок, `original_transaction_id`, `transactionId`, продукт берутся **только** из проверенных `signedTransactionInfo`/`signedRenewalInfo`; пользователь (`p_user`) — **только** из `appAccountToken` внутри проверенной транзакции (в нижнем регистре). В `appstore-verify` id пользователя из GoTrue используется лишь для сравнения.

**`POST /functions/v1/appstore-notify`** (`verify_jwt = false`, вызывает Apple). Сначала лимит IP `edge_ip_appstore_notify` — 300 за 60 с (высокий порог: Apple повторяет; превышение → 429). Тело `{"signedPayload"}` (строгий JSON, до 64 КиБ — три JWS с цепочками не помещаются в общий лимит 8 КиБ). Проверка внешнего JWS → `bundleId`, `environment`, `appAppleId` → `notificationUUID` (= `event_id`), `signedDate` → проверка вложенных JWS (тот же корень; `bundleId` и `environment` транзакции, `environment` и `originalTransactionId` renewal info совпадают) → продукт → статус:

| notificationType / subtype | статус | `current_period_end` |
|---|---|---|
| `SUBSCRIBED`, `DID_RENEW`, `RENEWAL_EXTENDED`, `REFUND_REVERSED`, `OFFER_REDEEMED` | `active` (предел 400 дней в SQL) | `expiresDate` |
| `DID_CHANGE_RENEWAL_PREF` | статус, срок и `revoked_at` не меняются (`p_status = null`), обновляется `product`; новую строку не создаёт (`orphan`) | — |
| `DID_CHANGE_RENEWAL_STATUS` / `AUTO_RENEW_DISABLED` | `canceled` | `expiresDate` |
| `DID_CHANGE_RENEWAL_STATUS` / `AUTO_RENEW_ENABLED` | `active` | `expiresDate` |
| `DID_CHANGE_RENEWAL_STATUS` при `isInBillingRetryPeriod = true` | `grace` (если есть `gracePeriodExpiresDate`), иначе `billing_retry` | grace-дата / `expiresDate` |
| `DID_FAIL_TO_RENEW` / `GRACE_PERIOD` | `grace` | `gracePeriodExpiresDate` |
| `DID_FAIL_TO_RENEW` без grace | `billing_retry` | `expiresDate` |
| `GRACE_PERIOD_EXPIRED`, `EXPIRED` | `expired` | `expiresDate` |
| `REFUND` | `refunded`, `revoked_at = revocationDate` | `expiresDate` |
| `REVOKE` | `revoked` | `expiresDate` |
| `TEST` | только журнал (`p_otid = null`) | — |
| прочие типы, неизвестный продукт, нет транзакции, нет `data` | игнор, 200, без записи | — |

`auto_renew = (autoRenewStatus == 1)` при наличии renewal info, иначе null; null в SQL не затирает сохранённое значение (`coalesce`). Если в транзакции нет `appAccountToken`, `p_user = null` и строка находится по `original_transaction_id` в SQL.

Ответы: `200 {}` — `applied`, `duplicate`, `stale`, `owner_mismatch`, `orphan`, игнорируемые события; `400 {"error":"bad.request"}` — тело, подпись/цепочка/корень, `bundleId`, `environment` (в т.ч. Sandbox без разрешения), `appAppleId`, `rejected` из SQL (запись не выполняется); `413` — тело больше 64 КиБ; `500 {"error":"internal"}` — нет конфигурации (в т.ч. `APPLE_APP_APPLE_ID` для Production) или сбой базы — Apple повторит. Тела ответов без деталей.

**`POST /functions/v1/appstore-verify`** (`verify_jwt = false`, JWT пользователя проверяется внутри через GoTrue `GET /auth/v1/user`). Тело `{"transactionId": "<цифры, до 32>"}`. Порядок: конфигурация → JWT (форма) → тело → лимит IP `edge_ip_appstore_verify` 60/600 с (до GoTrue) → GoTrue → лимит пользователя `edge_user_appstore_verify` 30/600 с (ключ HMAC от user id) → Get Transaction Info (`api.storekit.itunes.apple.com`; при `errorCode 4040010` или HTTP 401 от Production (невыпущенное приложение) — `api.storekit-sandbox.itunes.apple.com`, только если разрешён Sandbox; при неудаче после 401 diag-строка содержит `prodStatus`) → проверка JWS → `environment` совпадает с опрошенным сервером и разрешён, `bundleId`, `transactionId` → `appAccountToken == uid`, иначе `403 appstore.account_mismatch` без записи → `apply_appstore_event` (`event_id = 'verify:' + transactionId + ':' + signedDate`, `p_type = 'VERIFY'`, `p_auto_renew = null` — прежнее значение сохраняется) → `entitlement_for_user(uid)`.
- **verify никогда не понижает статус (E7-2-FIX M-1):** транзакция с `revocationDate`, с `isUpgraded = true` или с прошедшим `expiresDate` не применяется вовсе — ответ 200 с текущими `{plan,state,expires}` из `entitlement_for_user`. Применяется только неотозванная, не апгрейднутая, неистёкшая транзакция, всегда как `active`. Возврат и отзыв — только уведомлениями `REFUND`/`REVOKE`.
- SQL `owner_mismatch` → `403 appstore.account_mismatch`; `rejected` → `400`; `orphan` (аккаунт удалён между GoTrue и SQL) → `401 auth.required`; прочее → `500`.
- Ответ `200 {"plan":"pro"|"free","state":"active"|"revoked","expires": RFC 3339 | null}` (`expires` — `expiresDate` этой транзакции, если она активна и план pro).
- **Диагностика 503 (2026-12-13):** перед каждым `503 appstore.unavailable` пишется одна дополнительная строка лога `{"fn":"appstore-verify","diag":...}`: `apple_api` — ошибка Get Transaction Info (`env`, `status` — HTTP-код или `network`/`too_large`/`bad_id`, `errorCode` Apple, если есть); `jws` — класс и сообщение ошибки проверки JWS (до 120 символов, без данных JWS); `env` — `txEnvironment` и ожидаемый `expected`. Токены, тела ответов, `transactionId`, id пользователя не пишутся. Ответ клиенту не меняется.

Коды ошибок App Store (приняты владельцем, включая 400 `bad.request` для транзакции, не найденной у Apple, и 503 `appstore.unavailable` для ответа Apple без валидной подписи или с неверным `environment`). Production-уведомление без `APPLE_APP_APPLE_ID` → 500 (решение владельца):

| Код | HTTP | Когда |
|---|---|---|
| `bad.request` | 400 | тело, `transactionId`, транзакция не найдена, чужой `bundleId`/продукт; в notify — подпись, окружение, `rejected` |
| `auth.required` | 401 | нет/неверный JWT (verify) |
| `appstore.account_mismatch` | 403 | `appAccountToken` транзакции ≠ вызывающий или подписка уже у другого аккаунта (verify) |
| `rate.limited` | 429 | лимит пользователя или IP (verify), с `retryAfter` |
| `appstore.unavailable` | 503 | ошибка/недоступность App Store Server API или ответ без валидной подписи Apple (verify) |
| `internal` | 500 | конфигурация, база |

После `REFUND` следующий `pc-token` выдаёт `state: revoked`: статус `refunded` без активной подписки даёт `revoked` в `entitlement_for_user` (проверка `refunded_revoked` в `75_appstore.sql`).

Тесты: `tests/ts/appstore.test.ts` — 37 тестов (`node --test`): тестовая цепочка (`tests/ts/_appstore_chain.ts`, корень и промежуточный P-384, лист P-256, ключи генерируются при запуске) — валидный JWS, подделка payload, чужой ключ, чужой корень, подмена листа/промежуточного при закреплённом корне, неверный OID промежуточного, нет OID листа, истёкший лист/промежуточный/корень, неверный заголовок; маппинг всех типов; продукты; claims и подпись JWT для API; notify — все ветки выше, идемпотентность на моке журнала; verify с моком fetch — production 200, 4040010 → sandbox и отказ без разрешения, mismatch, ошибки Apple, неприменение истёкшей, апгрейднутой и отозванной транзакции (Pro не снимается), orphan → 401, порядок лимитов IP → GoTrue → пользователь; basicConstraints и critical-расширения; ограниченный кэш цепочки; лимит IP в notify; журнал через console без JWT, transactionId, uid, PEM и signedPayload при битом payload и битом ключе; секреты, JWT и id не попадают в журнал и ответы.

### Перепривязка: `rebind` в start и журнал `account_events` (BE-4, миграция `20261129000014_start_rebind_events.sql`)

- `pc_login_start` пересоздана (`drop` + `create`: тип возврата `text` → `table(status text, rebind boolean)`), тело из 000010 без изменений логики, кроме формы `return`. Права прежние: EXECUTE только у `service_role`. Edge `pc-login-start` читает первую строку (`firstRow`) и добавляет `rebind` в ответ `ok`.
- Таблица `public.account_events(id, user_id → auth.users on delete cascade, kind = 'pc.rebound', pc_display_name, created_at)`, индекс `(user_id, created_at desc)`. RLS включён; единственная политика — `select` для `authenticated` по `user_id = auth.uid()`. У `authenticated` только `SELECT`, у `anon` ничего; пишут только функции SECURITY DEFINER. `pc_id` и данные нового владельца не хранятся.
- `pc_login_consume` (тело 000013, порядок блокировок `pc_lock` → строка кода, `'-infinity'` и права сохранены): при успешной перепривязке к **другому** аккаунту в той же транзакции пишется ровно одна строка для прежнего владельца с прежним `display_name` из `my_pcs`. Первая привязка, перепривязка к тому же аккаунту, `pending`, `pcs.limit`, `code.invalid` строк не создают.
- `cleanup()` дополнительно удаляет события старше 90 дней. При удалении аккаунта события уходят каскадом от `auth.users`; `account_purge` не менялась.
- Тесты: `tests/sql/54_account_events.sql` (24 проверки: `rebind` у start при первой привязке/перепривязке/ошибках, событие и его поля, отсутствие события в прочих случаях, RLS свой/чужой/anon, запрет записи, `kind`, граница 89/91 день, каскад, каталог прав; байты ключей `0xe8..0xf7`), `race_tests.sh` (`race_two_codes`: ровно одно событие прежнему владельцу), `tests/ts/pc_login.test.ts` (`rebind` в ответе, `bad start row` → 500, журнал без данных). Остальные SQL-тесты вызывают start как `(select t.status from public.pc_login_start(...) t)`.
- Итого после BE-4: `run_sql_tests.sh` — **350** проверок (326 + 24), `run_ts_tests.sh` — **86** тестов (84 + 2). После BE-AAL2: `run_ts_tests.sh` — **88** тестов (86 + 2), SQL не менялся. После BE-AAL2b: **90** тестов (88 + 2: `getUser` бросает при не-массиве `factors`; обработчик с `GoTrueApi` — 500 без rpc, нет поля/`[]` + свежий вход → 200, проверенный фактор + `aal1` → 401).

### Подготовка к первому деплою (BE-DEPLOY-PREP, 2026-11-29)

- `config.toml`: `[db] major_version = 17` (облако — Postgres 17); для всех 7 функций `verify_jwt = false` (решение владельца): ПК аутентифицируется подписью ECDSA, пользователь — проверкой JWT внутри функции через PostgREST/GoTrue.
- Миграция `000015_lock_rls_auto_enable.sql` (идемпотентна): если есть созданная Supabase функция `public.rls_auto_enable()` (SECURITY DEFINER), у `public`, `anon`, `authenticated` отзывается EXECUTE; функция и event trigger остаются. Там же `account_events` — `force row level security` и `revoke all ... from public`; политика «свои строки», SELECT для `authenticated` и права `service_role` не меняются. Одна миграция, а не две: обе правки — замечания одного аудита, применяются вместе и независимы от данных.
- Тест `tests/sql/56_deploy_prep.sql` (8 проверок): локально функции нет — миграция ничего не делает; имитация облачной функции с правами `public/anon/authenticated` и двойное повторное применение миграции → EXECUTE нет ни у кого из них; FORCE RLS, нет прав PUBLIC и `anon`, у `authenticated` только SELECT, политика на месте. Итого `run_sql_tests.sh` — **358** проверок.

### Расписание cleanup (миграция `20261123000008_cleanup_schedule.sql`)

`public.cleanup()` запускается pg_cron каждые 10 минут (задание `nexus-cleanup`, `*/10 * * * *`; при повторном применении задание заменяется). Если расширения `pg_cron` нет (локальный PostgreSQL в тестах), миграция ничего не делает и пишет `NOTICE`. В облаке Supabase pg_cron включается этой же миграцией (`create extension ... with schema pg_catalog`); проверить при первом развёртывании. Тест — `tests/sql/80_cleanup_schedule.sql` (2 проверки: без pg_cron — пустая операция, либо задание есть ровно одно; `cleanup()` — только `service_role`).

Тесты E3-7b — `tests/ts/pc_app.test.ts` (12 тестов): JWT (нет/неверная форма → без SQL), JWT пользователя в `rpc` (и в `PostgrestDb` через подставной `fetch`), отказ PostgREST → `auth.required`, бакеты IP, побайтное совпадение `code.invalid`, требования `http.ts`, перехват `console.*`. Всего (после E3-8b) `run_ts_tests.sh`: **78** тестов; `run_sql_tests.sh`: **269** проверок.

## Удаление аккаунта (E3-8: миграция `20261123000009_account_delete.sql`, Edge `delete-account`)

### `public.account_purge(p_user_id uuid) → 'ok'` (только `service_role`, security definer, пустой `search_path`)

Удаляет все строки пользователя в схеме `public`:
1. коды входа ПК, которые он описал или одобрил (`described_by`/`approved_by`) — первыми, чтобы идущий `pc_login_consume` дождался блокировки строки и его результат увидело следующее удаление;
2. для каждого его ПК под `pc_lock` (тот же порядок блокировок, что у `pc_release` и consume): отзыв всех refresh (`pc_revoke_all`), удаление кодов этого ПК, удаление `my_pcs` (каскадом уходят `pc_keys` и `pc_refresh_tokens`);
3. `subscriptions`, `profiles`;
4. строки `rate_limits` с ключом = `user_id` (лимит одобрения `pc_login_approve`). Бакеты с HMAC-ключом (лимит `delete-account`, лимиты IP) не удаляются и истекают через `cleanup()` — так лимит 3/час сохраняется при повторе (кроме возврата попытки при сбое admin delete, см. ниже).

`payment_events` не трогается: там нет `user_id`, а срок хранения платёжных записей по закону — **НУЖНО РЕШЕНИЕ** (решение владельца: до E7 не удаляются). Строка `auth.users` остаётся до удаления через GoTrue; после него каскады FK убирают всё, что могло появиться между purge и удалением.

Идемпотентна: повторный вызов (в т. ч. для уже удалённого пользователя) — `'ok'`, ничего не меняет. `null` — ошибка `invalid_parameter_value`. Бывшие ПК пользователя: `pc_rotate_refresh` → `revoked`, `entitlement_for_pc` → `unlinked`, значит `pc-token` отвечает `401 revoked`, новый токен прав не выдаётся. Сопряжения ПК с телефонами не затрагиваются: их на сервере нет.

### `POST /functions/v1/delete-account`

Тело — ровно `{}` или, с E7-3, `{"apple_authorization_code": "..."}` (см. ниже) (строгий JSON из `http.ts`; любое поле, в т. ч. `userId`, → `400 bad.request`). `user_id` из тела не принимается никогда.

Порядок: конфигурация → метод → форма JWT → тело → **GoTrue `GET /auth/v1/user`** (JWT пользователя в `Authorization`, `apikey` — anon) → свежесть входа → лимит пользователя → лимит IP → `account_purge` (`service_role`) → **GoTrue `DELETE /auth/v1/admin/users/{id}`** (`service_role` в `apikey` и `Authorization`) → `200 {}`.

- **Проверка JWT.** Подпись и срок проверяет GoTrue; `user_id` берётся из его ответа (`id`, UUID). 401/403 от GoTrue (истёк, чужая подпись, anon-ключ вместо JWT) → `401 auth.required`; иной сбой → `500 internal`.
- **Свежесть (`reauth.required`, E3-8b S-1).** Только после того, как GoTrue принял JWT, Edge читает из него `sub`, `iat` и `amr`. Требуется всё сразу: `sub` = `id` от GoTrue; в `amr` есть элемент с `method` = `password` или `otp` и `timestamp` не старше 300 с (и не позже чем через 60 с — допуск часов); `iat` в тех же границах; `last_sign_in_at` из ответа GoTrue не старше 300 с. Иначе (в т. ч. нет `amr` или подходящего элемента) → `401 {"error":"reauth.required"}` без лимитов и SQL. Почему `amr`: `iat` обновляется при каждом refresh, а `last_sign_in_at` — одно на пользователя (свежий вход в другой сессии делал свежей и старую). `amr` принадлежит сессии и при refresh не меняется. Другие методы (`oauth`, `sso/saml`, `magiclink`, `totp`, `recovery`, `anonymous`) не считаются повторным входом: продукт входит только по паролю и коду из письма, OAuth — фактор третьей стороны, второй фактор сам по себе не подтверждает владение учётной записью. Клиент перед удалением заново входит паролем (или кодом) и сразу вызывает `delete-account`. **Второй фактор (BE-AAL2).** Edge дополнительно разбирает `factors` из ответа GoTrue `GET /auth/v1/user`: если есть элемент-объект со `status` = `verified` (проверенный TOTP), то в JWT должно быть `aal` = `"aal2"`; иначе (в т. ч. `aal` нет или не строка) → `401 {"error":"reauth.required"}` в той же проверке свежести, без лимитов и SQL. Новых кодов ошибок нет: клиент уже проходит TOTP после пароля и обрабатывает `reauth.required`. Без проверенного фактора (поля `factors` нет, `[]`, только `unverified`; элементы неверной формы игнорируются) `aal1` допустим, как раньше. **Fail-closed (BE-AAL2b, решение владельца, вариант A):** если `factors` есть, но не массив (`null`, строка, объект, число), `GoTrueApi.getUser` бросает ошибку без тела и id → `500 {"error":"internal"}`, БД не вызывается. Отсутствие поля — это «нет факторов», потому что GoTrue сериализует его с `omitempty` (`internal/models/user.go`: `Factors []Factor json:"factors,omitempty"`): у пользователя без факторов ключа в ответе нет. `aal2` не заменяет свежесть входа: `amr`/`iat`/`last_sign_in_at` проверяются как прежде. **Для стенда:** подтвердить формат `amr` (`[{method, timestamp}]`, timestamp в секундах) и что `last_sign_in_at` не обновляется при `grant_type=refresh_token`.
- **Лимиты** (`rate_limit_hit`, `service_role`): `edge_user_delete` — 3 за 3600 с, ключ `b64u(HMAC(CODE_HASH_PEPPER, "nexus-user-v1|" + user_id))`; затем `edge_ip_delete` — 10 за 3600 с на IP (`clientIp`, ключ как у остальных лимитов IP). Отказ → `429 rate.limited`, `retryAfter` 3600; purge не вызывается.
- **Сбой удаления в GoTrue после purge (E3-8b S-2).** Admin delete повторяется внутри запроса: 3 попытки, паузы 250 и 750 мс (итого 1 с). Если все три неудачны → `500 internal`, и попытка возвращается в лимит пользователя: `rate_limit_refund(edge_user_delete, ключ, 3600)` (только `service_role`, только этот бакет, счётчик текущего окна −1, не ниже 0; сбой возврата игнорируется, ответ всё равно 500). Лимит IP не возвращается. Почему возврат, а не короткий `Retry-After`: purge уже прошла, данных пользователя нет, а сбой — на стороне GoTrue; три сбоя не должны блокировать удаление на час, а массовые повторы ограничивает лимит IP (10/час) и требование свежего входа. Повтор безопасен: purge идемпотентна, `404` от admin API — «уже удалён».
- Журнал — только `{fn, status, ms}`: без JWT, email, `user_id`, IP. В аргументах `rpc` лимитов нет ни `user_id`, ни IP.

Новый код ошибки: **`reauth.required`** (401) — вход старше 5 минут; клиент просит ввести пароль снова.

### Удаление Apple-аккаунта (E7-3, модуль `_shared/apple_auth.ts`, миграция `20261201000018_account_subscription_active.sql`)

- **Кто считается Apple-пользователем:** в ответе GoTrue `GET /auth/v1/user` в `identities` есть элемент с `provider` = `apple`. `identities` нет или `null` (nil-срез Go) → не Apple; не массив иного вида → `500 internal` (fail-closed, как `factors`).
- **Тело:** `{}` или `{"apple_authorization_code": "<code>"}` (строгий JSON, других ключей нет; код — `[A-Za-z0-9._-]{1,1024}`, иначе `400 bad.request`). Код — одноразовый `authorizationCode` из `ASAuthorizationAppleIDCredential`, полученный при повторном входе через Apple прямо перед удалением. Для не-Apple пользователя поле допускается и игнорируется.
- **Свежесть:** для Apple-пользователя кроме `password`/`otp` принимается `amr` `method` = `oauth` с тем же порогом 300 с; `iat`, `last_sign_in_at`, `aal2` — как раньше. Значение `oauth` взято из исходников GoTrue (`supabase/auth`, `internal/api/token_oidc.go`: вход `grant_type=id_token` выдаёт сессию с `models.OAuth`); список — константа `APPLE_REAUTH_METHODS`. Для пользователя без Apple-идентичности `oauth` по-прежнему не повторный вход. **F2 (аудит):** `oauth` засчитывается, только если `last_sign_in_at` самой Apple-идентичности (`identities[].last_sign_in_at`) не старше 300 с (не позже +60 с); иначе `401 reauth.required`. Допущение: других OAuth-провайдеров и связывания identities в продукте нет; при их включении правило нужно пересмотреть (`oauth` в `amr` не говорит, какой провайдер). **Для стенда:** подтвердить `amr` после `signInWithIdToken({provider:"apple"})`.
- **Вход через Google (G-1).** `amr` `oauth` засчитывается также, если у пользователя есть идентичность `provider = "google"` (`googleIdentity` в `_shared/apple_auth.ts`), чей собственный `last_sign_in_at` не старше 300 с (не позже +60 с). Итог: множество методов = `password`/`otp` + `oauth`, если (Apple и `appleLastSignInAt` свежий) или (Google и `googleLastSignInAt` свежий) — функция `oauthFresh`. Это закрывает и e-mail-аккаунт с автоматически связанной Google-идентичностью (решение владельца П2: автосвязывание принято). Google-пользователь без Apple шлёт `{}`, токен Google не отзывается (решение П2), в ответе нет `google_revoke`. Требование `apple_authorization_code` — только при Apple-идентичности (Apple + Google без кода → `400 apple.code_required`). `oauth` без Apple- и Google-идентичности → `401 reauth.required`. `iat`, `last_sign_in_at`, `aal2` — без изменений. Допущение F2 выше пересмотрено: провайдеры `oauth` — Apple и Google. **Для стенда:** подтвердить `amr` = `oauth` и обновление `identities[google].last_sign_in_at` после входа через Google (PKCE). Тесты: `tests/ts/delete_account_google.test.ts` (8).
- **Исправление G-1 (прод).** GoTrue при повторном входе через Google (PKCE) не обновляет `identities[google].last_sign_in_at`, обновляет только `identities[].updated_at` (поле `UpdatedAt`, `json:"updated_at"` в `models.Identity`, отдаётся в `admin getUser`), поэтому свежесть Google = max(`last_sign_in_at`, `updated_at`) идентичности; Apple — только `last_sign_in_at`, без изменений. Тесты: `tests/ts/delete_account_google.test.ts` (+2, всего 10).
- **Порядок:** … → свежесть → Apple-пользователь без кода → `400 {"error":"apple.code_required"}` (без лимитов и SQL) → нет ключа SIWA → `500 internal` (без лимитов и SQL) → лимиты → `account_subscription_active` → обмен кода и отзыв у Apple → `account_purge` → admin delete.
- **Обмен и отзыв:** `POST https://appleid.apple.com/auth/token` (`client_id` = `APPLE_BUNDLE_ID`, `client_secret`, `code`, `grant_type=authorization_code`), затем `POST https://appleid.apple.com/auth/revoke` (`token` = `refresh_token`, если его нет — `access_token`, и соответствующий `token_type_hint`). Хосты фиксированы, редиректы запрещены, тайм-аут 5 с на запрос, ответ ≤ 16 КБ. `client_secret` — JWT ES256: заголовок `kid` = `APPLE_SIWA_KEY_ID`; `iss` = `APPLE_TEAM_ID`, `sub` = `client_id`, `aud` = `https://appleid.apple.com`, `exp − iat` = 300 с. Хелперы `importP8` и `es256Jwt` вынесены в `_shared/appstore.ts` (общие с ключом App Store Server API). **Токены Apple не сохраняются нигде** (ни в БД, ни в журнале, ни в ответе).
- **Код отклонён** (решение владельца E7-3): `/auth/token` ответил 4xx (`invalid_grant` и др.) → `400 {"error":"apple.code_invalid"}`, аккаунт **не** удаляется, revoke не вызывается; клиент заново входит через Apple и повторяет запрос (попытка уже учтена в лимите 3/час).
- **Привязка кода к пользователю (F1):** из ответа `/auth/token` (получен от Apple напрямую по TLS, подпись повторно не проверяется) разбирается payload `id_token`: `sub` = sub Apple-идентичности пользователя (`provider_id`, иначе `identity_data.sub`; если оба есть и различаются — sub нет), `aud` = `APPLE_BUNDLE_ID` (строка или массив из одного элемента), `iss` = `https://appleid.apple.com`, `exp` > now. Несовпадение, нет `id_token` или он не разбирается → `400 apple.code_invalid`, revoke не вызывается, аккаунт не удаляется.
- **Чтение ответа Apple (F5):** тело читается потоком с пределом 16 КБ; при превышении (с `content-length` или без) поток отменяется → сбой `token` (status 0).
- **Сбой после отзыва (F3):** если revoke прошёл, а `account_purge` упал → `500 internal`, аккаунт не удалён. Код Apple одноразовый, поэтому клиент заново входит через Apple и повторяет запрос с новым кодом: новый обмен и отзыв, затем удаление (`account_purge` идемпотентен).
- **Без конфигурации SIWA** — `500 internal` без удаления (решение владельца): без отзыва токена удалять нельзя.
- **Apple-пользователь, вошедший паролем/кодом,** всё равно присылает код Apple (решение владельца): без него токен не отозвать.
- **Сбой Apple** (сеть, тайм-аут, 5xx или неверный ответ `/auth/token`; любой сбой `/auth/revoke`): удаление всё равно выполняется, ответ `200 {"apple_revoke":"failed", ...}`; в журнал безопасности (`secLog`, по умолчанию `console.warn`) пишется одна строка `{fn, event:"apple_revoke_failed", stage:"token"|"revoke", status}` — без кода, токенов, `client_secret`, `user_id`. Успех → `"apple_revoke":"ok"`.
- **Подписка:** `public.account_subscription_active(p_user_id) → boolean` (только `service_role`, security definer, пустой `search_path`) — есть подписка `source = 'appstore'` в статусе `active`/`canceled`/`grace` с `current_period_end > now()`. Удаление не блокируется; при `true` в ответ добавляется `"subscription_active": true` — клиент показывает ссылку на управление подписками Apple (отменить подписку Apple с сервера нельзя).
- **Ответ 200:** `{}` для обычного пользователя без подписки (как раньше); иначе `{"apple_revoke": "ok"|"failed"}` и/или `"subscription_active": true`.
- **Секреты Edge (только имена):** `APPLE_TEAM_ID`, `APPLE_SIWA_KEY_ID`, `APPLE_SIWA_PRIVATE_KEY_P8` (PEM ключа Sign in with Apple, `.p8`), плюс `APPLE_BUNDLE_ID`.

Тесты: `tests/sql/92_account_subscription_active.sql` (5 проверок: статусы/срок/источник, null, права, definer + `search_path`, отказ `authenticated`); `tests/ts/delete_account_apple.test.ts` (22 теста; по аудиту добавлены: F1 — чужой `sub`, неверные `aud`/`iss`, истёкший или без `exp`, нет/битый `id_token`, нет sub у пользователя → `code_invalid`; F2 — свежий `oauth` при давнем `last_sign_in_at` Apple-идентичности → `reauth.required`, разбор `provider_id`/`identity_data.sub`; F3 — purge 500 после revoke → повтор с новым кодом → успех; F5 — поток без `content-length` больше предела, `readLimited`; прежние: 4xx от `/auth/token` → `apple.code_invalid` без удаления; несвежий Apple-вход → `reauth.required`; `oauth` у не-Apple → `reauth.required`; без кода → `apple.code_required`; код → token + revoke (мок `fetch`) и удаление; только `access_token`; claims и подпись `client_secret`; 6 видов сбоя → удалён и `apple_revoke:"failed"`; подписка; нет конфигурации SIWA → 500; форма тела; `siwaKeyFromEnv`; фиксированные хосты; `identities`; перехват `console` — нет утечек). В `tests/ts/delete_account.test.ts` ожидаемый порядок rpc дополнен `account_subscription_active`.

Тесты: `tests/sql/90_account_delete.sql` (19 проверок: права, null, 0 строк A во всех таблицах, отпечаток данных B и `payment_events` не изменился, бывшие ПК A → `revoked`/`unlinked`, ПК B работает, идемпотентность, повтор после удаления `auth.users`; E3-8b: `rate_limit_refund` (права, −1, не ниже 0, только свой бакет), удаление `auth.users` только каскадом → `pc_rotate_refresh` бывшего ПК `revoked`, consume кода, одобренного удалённым, → `code.invalid` без привязки); `tests/ts/delete_account.test.ts` (15 тестов; BE-AAL2b добавил 2 — fail-closed для `factors`, см. выше; BE-AAL2 добавил 2: проверенный фактор + `aal1`/нет `aal`/неверный тип → `reauth.required` без лимитов и rpc, проверенный фактор + `aal2` → 200, только `unverified` или нет фактора + `aal1` → 200, `aal2` при несвежем `amr` → `reauth.required`; разбор `factors` в `GoTrueApi` при неверной форме; прежние 11: успех и порядок вызовов, anon/неверный JWT → `auth.required`, несвежий вход → `reauth.required`, `amr` (свежий `iat` и старый `amr`; свежий `amr` и старый `last_sign_in_at`; оба свежие; иные методы; неверная форма; границы), лимиты, повтор admin delete с паузами, возврат лимита после трёх сбоев, сбой admin delete → 500 и успешный повтор, `GoTrueApi`, журнал). Мутации (E3-8b: 4 в Edge, 2 в SQL) ловятся тестами.

## Токен прав (`supabase/functions/_shared/entitlement.ts`)

`signEntitlement({kid, privateKeyPkcs8B64, iss, sub, pcId, plan, features, now, ttlSec, graceSec})` → `kid "." b64u(payload) "." b64u(sig)` по `docs/API.md` («Токен прав»). Только WebCrypto (`crypto.subtle`), без пакетов; работает в Deno и Node 22. Payload — ровно 12 полей схемы, `iat = now`, `exp = iat + ttlSec`, `graceUntil = exp + graceSec`, `jti = crypto.randomUUID()`. Подпись ES256 (P1363, 64 байта) над ASCII `kid "." payload_b64`. Исключение при `ttlSec` вне 1..86400, `graceSec` вне 0..604800, `kid` не `[A-Za-z0-9_-]{1,64}`, полях не по схеме, токене длиннее 4096 символов; текст исключения ключ не содержит. Free тоже получает токен (`plan: "free"`, `features: []`). Рабочий `iss` — `nexus-pc-entitlements` (см. «Издатель и ключи подписи»); в тестах — `nexus-test-issuer`.

### Издатель и ключи подписи (ENT-ON-2)

Согласовано с `windows/Nexus.Core/Entitlements/EntitlementTrust.cs` (`PinnedEntitlementKeys`).

- `ENT_ISS = nexus-pc-entitlements` — нейтральная строка, **не URL**; при переезде сервера на свой домен не меняется (агент сверяет `iss` с зашитым значением).
- `ENT_KID = ent-2026-12` — рабочий ключ; `ENT_SIGNING_KEY_PKCS8_B64` — его приватный ключ (только в секретах Edge).
- Запасные kid `ent-spare-a`, `ent-spare-b`: публичные ключи зашиты в агент, приватные хранятся **офлайн у владельца**, в секреты и репозиторий не попадают до ротации.
- Старый Debug-kid `ent-2026-11` больше не доверенный: после смены секретов Debug-агенты со старым набором ключей получают отказ проверки токена (агент считает токен недействительным, Pro недоступен) до обновления агента.
- `PRINTABLE_RE` и `KID_RE` (`_shared/db.ts`, `_shared/entitlement.ts`) принимают эти значения; тесты: `entitlement.test.ts` («production iss and kid values…») и `audit_e3_7c.test.ts` («loadConfig: production ENT_ISS and kids…») — только с тестовым ключом.

Токены выдают функции **`pc-login-poll`** и **`pc-token`** (через `issueEntitlement`); остальные функции (`pc-login-start`, `pc-login-describe`, `pc-login-approve`, `pc-unlink`, `delete-account`, `appstore-notify`, `appstore-verify`) загружают ту же общую конфигурацию с `ENT_*` (без корректного секрета отвечают `500`). После смены `ENT_*` обязателен redeploy `pc-login-poll` и `pc-token`; остальные функции с общим `configOnce` — тоже redeploy, чтобы процессы не держали старую конфигурацию.

**Порядок включения:** 1) секреты Edge (`ENT_ISS`, `ENT_KID`, `ENT_SIGNING_KEY_PKCS8_B64`) → 2) redeploy функций → 3) e2e: токен от сервера принимается Release-агентом → 4) публикация агента.

**Ротация на запасной kid** (например, при компрометации `ent-2026-12`): 1) заменить `ENT_SIGNING_KEY_PKCS8_B64` приватным ключом `ent-spare-a` и `ENT_KID = ent-spare-a`; 2) redeploy `pc-login-poll`, `pc-token` (и остальных функций с `configOnce`); 3) выпустить агент, где старый kid внесён в `RevokedKids`. Отзыв действует **только после обновления агента**: старые агенты продолжают принимать токены старого kid до истечения их срока и льготы.

Эталонная проверка — `tests/py/verify_tokens.py` (Python, `cryptography`): порядок проверок из `docs/API.md`, ключ A выводится из публичной строки, как в `tools/gen_entitlement_fixtures.py`; приватных ключей в репозитории нет.

`state` согласован с `entitlementState` из `docs/API.md` («Планы»): `active` — сервер выдаёт действующий токен (Pro или Free); `revoked` — токен Pro не выдаётся, агент сразу переходит на Free. `grace`, `expired`, `none` вычисляет агент, сервер их не возвращает. `unlinked` — внутреннее значение сервера, агенту не передаётся (токен не выдаётся).

## Как запустить тесты

```
bash backend/tests/run_sql_tests.sh
```

Нужен только PostgreSQL 16 (бинарники; путь меняется через `PG_BIN`, по умолчанию `/usr/lib/postgresql/16/bin`). Сеть и Docker не нужны. Скрипт создаёт кластер (UTF-8, `--locale=C`) в `mktemp -d` вне репозитория, слушает только Unix-сокет на свободном порту, применяет заглушку, миграции и тесты с `ON_ERROR_STOP`, печатает число пройденных проверок и удаляет кластер при выходе. Под root запускает PostgreSQL от пользователя `postgres`.

Код выхода 0 — все проверки прошли; иначе — ненулевой код и имя упавшей проверки.

```
bash backend/tests/run_ts_tests.sh
```

Нужны Node 22 (`node --test`, `.ts` без сборки) и Python 3 с `cryptography` (ставится во временный venv вне репозитория; путь к интерпретатору — `PYTHON`). Сначала `verify_tokens.py --fixtures` сверяет все кейсы `shared/protocol/fixtures/entitlements.v1.json` с ожидаемыми `ok`/`reason`, затем `tests/ts/*.test.ts` (162 теста, из них 8 в `audit_e3_7c.test.ts` и 38 в `appstore.test.ts`): `entitlement.test.ts` подписывает токены и отдаёт 12 из них на Python-проверку, тесты Edge — см. «Edge Functions».

## Переменные окружения

Имена (значения — только вне репозитория): `SUPABASE_URL`, `SUPABASE_SERVICE_ROLE_KEY`, `SUPABASE_ANON_KEY` (публичный, для вызовов с JWT пользователя), `ENT_SIGNING_KEY_PKCS8_B64`, `ENT_KID`, `ENT_ISS`, `ENT_SUB_KEY` (HMAC для `sub` токена прав; строгий base64, ≥ 32 байт, `openssl rand -base64 32`).
Для входа ПК (E3-7) нужны ещё секреты Edge (в `.env.example` их добавляет главная сессия):
- `CODE_HASH_PEPPER` — HMAC для хэшей кодов входа;
- `REFRESH_HASH_PEPPER` — HMAC для хэшей refresh-токенов ПК (смена отзывает все refresh, все ПК входят заново);
- `REFRESH_DERIVE_KEY` — вывод нового refresh из старого для идемпотентного повтора (смена ломает повтор после потерянного ответа: такие ПК входят заново).

Для App Store (E7-2; в `.env.example` добавляет главная сессия — охранник не даёт агенту менять этот файл): `APPLE_BUNDLE_ID`, `APPLE_APP_APPLE_ID` (числовой Apple ID приложения, обязателен для Production), `APPSTORE_ALLOW_SANDBOX` (`true` до релиза), `ASC_ISSUER_ID`, `ASC_KEY_ID`, `ASC_PRIVATE_KEY_P8` (PEM ключа In-App Purchase, `.p8`).

Для удаления Apple-аккаунта (E7-3; в `.env.example` добавляет главная сессия): `APPLE_TEAM_ID`, `APPLE_SIWA_KEY_ID`, `APPLE_SIWA_PRIVATE_KEY_P8` (PEM ключа Sign in with Apple, `.p8`); `client_id` = `APPLE_BUNDLE_ID`.
