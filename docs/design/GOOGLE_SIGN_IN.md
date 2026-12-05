# Вход через Google — кнопка и тексты (iOS)

План: `.claude/handoff/NP-G-PLAN.md`. Код: `ios/NexusPC/Views/Account/GoogleSignInButton.swift`, `SignInView.swift`.

> Источник: Google, «Sign in with Google branding guidelines», https://developers.google.com/identity/branding-guidelines. В этой сессии сайт был недоступен (домен не разрешён в сети), поэтому значения ниже взяты из известной редакции правил (Material 3, 2023+). **Перед приёмкой исполнитель или QA сверяет цвета, отступы и русские тексты с первоисточником** (пункт приёмки 6).

## 1. Цель
Кнопка входа и регистрации через Google на экранах A1 (вход и регистрация) и A9 (подтверждение удаления). Она стоит рядом с Sign in with Apple и выглядит так же заметно, не сильнее и не слабее (App Store Review 4.8, HIG «Sign in with Apple»).

## 2. Структура

```
┌───────────────────────────────────────────┐
│  [Apple]  Sign in with Apple              │  50 pt, радиус Theme.Radius.control
└───────────────────────────────────────────┘
                 12 pt
┌───────────────────────────────────────────┐
│ 12 [G 20×20] 10  Sign in with Google   12 │  50 pt, тот же радиус и ширина
└───────────────────────────────────────────┘
```
Знак «G» и текст стоят вместе по центру, как у кнопки Apple (`ASAuthorizationAppleIDButton` центрирует логотип и текст). Google разрешает центрировать содержимое на кнопке, растянутой на всю ширину.

Состояния:
| Состояние | Вид |
|---|---|
| обычное | см. цвета ниже |
| нажатое | наложение чёрного 8 % (светлая) / белого 8 % (тёмная); знак не меняется |
| выключено (идёт запрос) | весь контент opacity 0.38, кнопка Apple выключается тоже |
| загрузка | вместо текста `ProgressView`, знак «G» остаётся; ширина не прыгает |
| ошибка | кнопка обычная, под кнопками текст `account.error.google` (Theme цвет ошибки) |
| нет сети | общий баннер экрана, кнопка выключена |

## 3. Компонент и токены

### Знак «G»
- Только официальный многоцветный знак из архива Google «signin-assets.zip» на странице правил (раздел Download). Не перерисовывать, не перекрашивать, не брать из сторонних иконочных наборов, не делать одноцветным.
- Формат: SVG из архива → Assets.xcassets, imageset `GoogleG`, «Preserve Vector Data» = on, «Render As» = Original Image, «Single Scale». Если SVG не подходит Xcode — PDF той же векторной формы.
- Размер 20×20 pt (не масштабировать с Dynamic Type выше 24 pt; ограничить через `@ScaledMetric(relativeTo: .body)` с потолком 24).
- Знак всегда на белом/светлом квадрате: в тёмной теме у знака нет своей подложки, правила допускают его на тёмной заливке кнопки (#131314) без изменений.
- Знак декоративный для VoiceOver (`accessibilityHidden(true)`); подпись даёт текст.

### Цвета (официальные темы Google)
| Тема | Заливка | Обводка | Текст |
|---|---|---|---|
| Light | #FFFFFF | 1 pt #747775 | #1F1F1F |
| Dark | #131314 | 1 pt #8E918F | #E3E3E3 |
| Neutral | #F2F2F2 | нет | #1F1F1F |

Выбор для Nexus PC: приложение тёмное, кнопка Apple белая (`.white`). Чтобы обе кнопки были одинаково заметны, **Google тоже Light** (белая заливка, обводка #747775, текст #1F1F1F). Когда появится светлая тема: Apple → `.black`, Google → Dark. Токены завести в Theme как `Theme.Brand.googleFill/googleStroke/googleText` (светлый и тёмный вариант), не хардкодить в View.

### Шрифт и размеры
- Google рекомендует Roboto Medium 14. На iOS ради одинакового веса с кнопкой Apple используем системный шрифт: `.body`, `.semibold` — так же, как текст Apple-кнопки сейчас. Это допускается (правила требуют читаемый текст и неизменный знак; шрифт кнопки Apple задаёт система).
- Высота 50 pt (как Apple; минимум Google 40 pt выполнен), ширина = ширине Apple-кнопки, радиус = `Theme.Radius.control` у обеих.
- Отступы: слева/справа не меньше 12 pt, между знаком и текстом 10 pt.
- `minimumScaleFactor(0.7)` убрать: при AX-размерах текст переносится в 2 строки (`lineLimit(2)`, `fixedSize(horizontal:false, vertical:true)`), высота растёт; кнопка Apple в этом случае тоже растягивается по высоте до той же (`.frame(minHeight:)` общий для обеих).

### Тексты (правила Google)
Разрешены только: «Sign in with Google», «Sign up with Google», «Continue with Google» (и короткий «Sign in» с логотипом — не используем). Слово Google не переводится и не склоняется. Русские формулировки Google в своей кнопке GIS: «Войти с аккаунтом Google», «Зарегистрироваться с аккаунтом Google», «Продолжить с аккаунтом Google» (сверить с первоисточником / живой кнопкой GIS с `hl=ru`). Текст выбирается в пару к Apple: если Apple показывает «Sign up with Apple» / «Continue with Apple», Google — тот же глагол.

## 4. Тексты EN/RU (вычитка)

| Ключ | Текущее EN / RU | Предложение EN / RU | Причина |
|---|---|---|---|
| account.google.signIn | Sign in with Google / Войти через Google | Sign in with Google / Войти с аккаунтом Google | EN ок; RU — формулировка Google |
| account.google.signUp | Sign up with Google / Регистрация через Google | Sign up with Google / Зарегистрироваться с аккаунтом Google | Кнопка — действие (глагол), а не существительное; формулировка Google. Длинно: при узкой ширине — перенос, не сжатие |
| account.google.continue | Continue with Google / Продолжить с Google | Continue with Google / Продолжить с аккаунтом Google | «с Google» звучит неестественно; формулировка Google |
| account.error.google | Couldn't sign in with Google. Try again. / Не удалось войти через Google. Повторите. | Couldn't sign in with Google. Try again. / Не удалось войти через Google. Попробуйте ещё раз. | «Повторите.» обрывочно; единообразно с другими ошибками |
| account.method.google | Signed in with Google / Вход через Google | Signed in with Google / Вы вошли через Google | RU не совпадает по смыслу с EN (статус, а не способ) |
| account.security.googleOnly | You sign in with Google. Google protects this sign-in. / Вы входите через Google. Этот вход защищает Google. | You sign in with Google, so there's no password here. Manage security in your Google Account. / Вы входите через Google, поэтому пароля здесь нет. Безопасностью входа управляйте в аккаунте Google. | Текущий текст не объясняет, почему нет настроек пароля, и не говорит, что делать |
| account.delete.google.body | Confirm with Google to delete the account. / Подтвердите через Google, чтобы удалить аккаунт. | To delete your account, confirm it's you with Google. / Чтобы удалить аккаунт, подтвердите через Google, что это вы. | Ясно, что именно подтверждаем; «your» вместо «the» |
| account.delete.google.button | Confirm with Google and delete the account / Подтвердить через Google и удалить аккаунт | Confirm with Google and delete account / Подтвердить через Google и удалить аккаунт | Мелочь: короче для VoiceOver; RU ок |
| account.delete.google.again | For your security, sign in with Google again. / В целях безопасности войдите через Google ещё раз. | For your security, sign in with Google again. Your account wasn't deleted. / В целях безопасности войдите через Google ещё раз. Аккаунт не удалён. | По комментарию ничего не удалено — пользователь должен это знать |
| account.delete.google.totp | Enter the code from your authenticator app, then sign in with Google again. / Введите код из приложения-аутентификатора, затем снова войдите через Google. | Enter the code from your authenticator app, then sign in with Google again. Your account wasn't deleted. / Введите код из приложения-аутентификатора и снова войдите через Google. Аккаунт не удалён. | То же; RU немного проще |
| account.delete.google.otherAccount | Sign in with the Google account you used to create this account. / Войдите тем аккаунтом Google, с которым создан этот аккаунт. | That's a different Google account. Sign in with the one linked to Nexus PC. Your account wasn't deleted. / Это другой аккаунт Google. Войдите тем, что привязан к Nexus PC. Аккаунт не удалён. | «аккаунт … аккаунт» путает; объясняем причину и что ничего не удалено |

Комментарии в каталоге: убрать «draft, review by ui-ux-designer», оставить место показа (A1/A5/A6/A9).

## 5. Доступность
- VoiceOver: подпись = текст кнопки (signIn/signUp/continue), трейт Button; знак скрыт. В A9 — `account.delete.google.button`.
- Порядок фокуса: Apple → Google → остальные способы входа.
- Область касания ≥ 44 pt (высота 50).
- Dynamic Type до AX5: перенос в 2 строки, без сжатия и обрезки; знак до 24 pt.
- Контраст: #1F1F1F на #FFFFFF ≈ 16:1; обводка #747775 на белом ≈ 4.6:1 (граница элемента ≥ 3:1 по WCAG 1.4.11).
- Reduce Motion: анимаций нет, кроме системного `ProgressView`.

## 6. ЗАДАНИЕ для ios-developer

**Задание: кнопка Google по правилам бренда и вычитанные тексты**
- Спецификация: `docs/design/GOOGLE_SIGN_IN.md`.
- Зона записи: `ios/NexusPC/Views/Account/GoogleSignInButton.swift`, `SignInView.swift` (только общий minHeight/отступы кнопок), `ios/NexusPC/Views/DesignSystem/Theme.swift`, `ios/NexusPC/Assets.xcassets/GoogleG.imageset/`, `ios/NexusPC/Siri/Localizable.xcstrings` (11 ключей из раздела 4).
- Сделать:
  1. Добавить официальный знак «G» из signin-assets.zip (SVG, Preserve Vector Data, Original) как `GoogleG`. Не перерисовывать.
  2. Кнопка: знак 20 pt (потолок 24 через @ScaledMetric) + 10 pt + текст, по центру; отступы ≥ 12 pt; заливка #FFFFFF, обводка 1 pt #747775, текст #1F1F1F через новые токены `Theme.Brand.google*`; высота и радиус как у Apple-кнопки.
  3. Состояния нажатое/выключено/загрузка — раздел 2.
  4. Убрать `minimumScaleFactor`; перенос до 2 строк, обе кнопки одной высоты.
  5. Знак `accessibilityHidden(true)`.
  6. Обновить 11 ключей EN/RU по таблице раздела 4, убрать пометку draft в comment.
- Критерии приёмки:
  1. Знак «G» векторный, многоцветный, без изменений; 20 pt при стандартном размере текста.
  2. Обе кнопки одной ширины, высоты, радиуса; Google не заметнее Apple (скриншот A1 EN и RU).
  3. AX5: текст не обрезан и не сжат, обе кнопки остаются одинаковой высоты.
  4. VoiceOver читает только текст кнопки, порядок Apple → Google.
  5. Тексты совпадают с таблицей раздела 4.
  6. Цвета/отступы/RU-формулировки сверены с developers.google.com/identity/branding-guidelines; расхождения — в отчёт с пометкой НУЖНО РЕШЕНИЕ, а не молча.
- Передача в QA: сборка, снапшоты A1 (EN/RU, стандарт и AX5), проверка VoiceOver, сверка ключей xcstrings.
