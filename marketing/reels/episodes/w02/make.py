# Week 2: how-to reels. One template: 1) the topic, then install Nexus PC, 2) where to tap, 3) what happens, then the end card.
# python3 episodes/w02/make.py  -> episodes/w02/i*.json  (run from marketing/reels)
# Times "@word|beats" land on that word of the scene's voice phrase (engine/build.mjs), the number is used
# until the take is cut. Screen coordinates are 592x1280 still pixels (engine/tools/prep_stills.py).
import json, os

D = os.path.dirname(os.path.abspath(__file__))
TAB = {'home': (98, 1200), 'control': (189, 1200), 'pc': (279, 1200), 'autos': (388, 1200)}
BAR = [32, 1154, 528, 100]
ROW = {1: ([30, 280, 532, 112], (240, 336)), 2: ([30, 416, 532, 114], (240, 473)), 3: ([30, 552, 532, 114], (240, 609))}
SHEET_ROW, SHEET_TAP = [12, 1046, 568, 86], [430, 1089]
INSTALL = {'en': 'Install Nexus PC on your PC and iPhone.', 'ru': 'Установи Нексус Пи-Си на ПК и айфон.'}
END = {'type': 'end', 'd': 8, 'say': {'en': 'Nexus PC. On the App Store.', 'ru': 'Нексус Пи-Си. Ссылка в профиле.'}}

def tab(at, name):
    x, y = TAB[name]
    return {'at': at, 'tap': [x, y], 'card': BAR, 'go': name if name != 'autos' else 'autos', 'kind': 'tab'}

def row(at, n, go):
    rect, (x, y) = ROW[n]
    return {'at': at, 'tap': [x, y], 'card': rect, 'go': go}

HOOK = {'i1-timer': 'home_shut', 'i2-sleep': 'home_sleep', 'i3-gpu': 'monitor', 'i4-touchpad': 'touchpad', 'i5-keyboard': 'keyboard',
        'i6-photo': 'files', 'i7-rgb': 'rgb', 'i8-night': 'auto_night'}

def ep(id, tag, topic, s2, s3, pro=False):
    # scene 1 says the topic first ("PC lighting from your phone."), then "Install Nexus PC ..."; topic[2] is the spoken topic
    say = {k: f'{topic[2][k]} {INSTALL[k]}' for k in ('en', 'ru')}
    t1 = {'type': 'install', 'd': 8, 'tag': {'en': 'HOW TO', 'ru': 'КАК'}, 'l1': topic[0], 'l2': topic[1], 'say': say,
          'installAt': {'en': '@Install|3.0', 'ru': '@Установи|3.0'}, 'hookScreen': HOOK[id]}
    for s in (t1, s2, s3):
        if pro: s['pro'] = True
        if s is not t1: s['tag'] = tag
    s2.update(n='2'); s3.update(n='3')
    return {'id': f'w02-{id}', 'series': 'how-to', 'scenes': [t1, s2, s3, END]}

def L(en, ru): return {'en': en, 'ru': ru}

E = {}
E['i1-timer'] = ep('i1-timer', L('TIMER', 'ТАЙМЕР'), (L('Shut down your PC', 'Выключить ПК'), L('on a timer', 'по таймеру'),
    L('Shut down your PC on a timer — from your phone.', 'Выключить ПК по таймеру — с телефона.')),
    {'type': 'step', 'd': 5, 'screen': 'home', 'l1': L('Tap', 'Нажми'), 'l2': L('Shut Down', 'Выключить'), 'hi2': True,
     'acts': [{'at': L('@Shut|2.2', '@Выключить|2.2'), 'tap': [160, 496], 'card': [30, 437, 260, 118], 'tw': 520, 'go': 'home_shut', 'kind': 'up'}],
     'say': L('On the home screen, tap Shut Down.', 'На главной нажми Выключить.')},
    {'type': 'power', 'd': 8, 'timer': 30, 'screen': 'home_shut', 'own': False, 'tapAt': L('@in|2.0', '@через|2.0'),
     'l1': L('Choose', 'Выбери'), 'l2': L('In 30 Minutes', 'Через 30 минут'), 'hi2': True,
     'acts': [{'at': L('@in|2.0', '@через|2.0'), 'tap': SHEET_TAP, 'card': SHEET_ROW, 'tw': 880, 'go': 'home', 'kind': 'fade', 'send': True}],
     'say': L('Pick in thirty minutes — and the PC shuts down on its own.', 'Выбери через тридцать минут — компьютер выключится сам.')})

E['i2-sleep'] = ep('i2-sleep', L('SLEEP', 'СОН'), (L('Too lazy', 'Лень'), L('to get up?', 'вставать?'),
    L('Too lazy to get up? Put your PC to sleep from your phone.', 'Лень вставать? Усыпи ПК с телефона.')),
    {'type': 'step', 'd': 5, 'screen': 'home', 'l1': L('Tap', 'Нажми'), 'l2': L('Sleep', 'Сон'), 'hi2': True,
     'acts': [{'at': L('@Sleep|2.2', '@Сон|2.2'), 'tap': [160, 633], 'card': [30, 575, 260, 118], 'tw': 520, 'go': 'home_sleep', 'kind': 'up'}],
     'say': L('On the home screen, tap Sleep.', 'На главной нажми Сон.')},
    {'type': 'sleep', 'd': 7, 'screen': 'home_sleep', 'own': False, 'tapAt': L('@Confirm+0.6|1.6', '@Подтверди+0.6|1.6'),
     'l1': L('Confirm', 'Подтверди'), 'l2': L('Sleep', 'Сон'), 'hi2': True,
     'acts': [{'at': L('@Confirm+0.6|1.6', '@Подтверди+0.6|1.6'), 'tap': SHEET_TAP, 'card': SHEET_ROW, 'tw': 880, 'go': 'home', 'kind': 'fade', 'send': True}],
     'say': L('Confirm — and your PC falls asleep.', 'Подтверди — компьютер уснёт.')})

E['i3-gpu'] = ep('i3-gpu', L('GPU', 'ВИДЕОКАРТА'), (L('Check your', 'Температура'), L('GPU temperature', 'видеокарты'),
    L('Check your GPU temperature from your phone.', 'Температура видеокарты — на телефоне.')),
    {'type': 'step', 'd': 6, 'screen': 'home', 'l1': L('PC →', 'ПК →'), 'l2': L('PC Monitor', 'Мониторинг'), 'hi2': True,
     'acts': [tab(L('@PC|1.6', '@ПК|1.6'), 'pc'), row(L('@Monitor|3.6', '@Мониторинг|3.6'), 1, 'monitor')],
     'say': L('Open the PC tab, then PC Monitor.', 'Открой вкладку ПК, затем Мониторинг.')},
    {'type': 'monitor', 'd': 7, 'l1': L('GPU temp', 'Температура'), 'l2': L('and load', 'и загрузка'),
     'say': L('GPU temperature and load, right on your screen.', 'Температура и загрузка видеокарты — прямо на экране.')})

E['i4-touchpad'] = ep('i4-touchpad', L('TOUCHPAD', 'ТАЧПАД'), (L('Your iPhone', 'Айфон как'), L('as a touchpad', 'тачпад для ПК'),
    L('Use your iPhone as a touchpad for your PC.', 'Айфон как тачпад для ПК.')),
    {'type': 'step', 'd': 6, 'screen': 'home', 'l1': L('Control →', 'Управление →'), 'l2': L('Touchpad', 'Тачпад'), 'hi2': True,
     'acts': [tab(L('@Control|1.4', '@Управление|1.4'), 'control'), row(L('@Touchpad|3.4', '@Тачпад|3.4'), 2, 'touchpad')],
     'say': L('Open Control, then Touchpad.', 'Открой Управление, затем Тачпад.')},
    {'type': 'touchpad', 'd': 8, 'l1': L('Slide to move,', 'Веди — курсор,'), 'l2': L('tap to click', 'касание — клик'),
     'say': L('One finger moves the cursor, tap to click, two fingers scroll.', 'Один палец — курсор, касание — клик, два пальца — прокрутка.')})

E['i5-keyboard'] = ep('i5-keyboard', L('KEYBOARD', 'КЛАВИАТУРА'), (L('Type on your PC', 'Печатай на ПК'), L('from your phone', 'с телефона'),
    L('Type on your PC from your phone.', 'Печатай на ПК с телефона.')),
    {'type': 'step', 'd': 6, 'screen': 'home', 'l1': L('Control →', 'Управление →'), 'l2': L('Keyboard', 'Клавиатура'), 'hi2': True,
     'acts': [tab(L('@Control|1.4', '@Управление|1.4'), 'control'), row(L('@Keyboard|3.4', '@Клавиатура|3.4'), 3, 'keyboard')],
     'say': L('Open Control, then Keyboard.', 'Открой Управление, затем Клавиатура.')},
    {'type': 'keyboard', 'd': 7, 'l1': L('Type —', 'Печатай —'), 'l2': L("it's on the PC", 'текст уже на ПК'),
     'say': L('Type — the text shows up on your PC right away.', 'Печатай — текст сразу появляется на компьютере.')})

E['i6-photo'] = ep('i6-photo', L('PHOTOS', 'ФОТО'), (L('Send a photo', 'Фото с айфона'), L('to your PC', 'на ПК'),
    L('Send a photo from your iPhone to your PC.', 'Фото с айфона на ПК.')),
    {'type': 'step', 'd': 7, 'screen': 'home', 'l1': L('PC →', 'ПК →'), 'l2': L('Files', 'Файлы'), 'hi2': True,
     'acts': [tab(L('@PC|1.4', '@ПК|1.4'), 'pc'), row(L('@Files|3.0', '@Файлы|3.0'), 3, 'files'),
              {'at': L('@Photos|4.8', '@Фото|4.8'), 'tap': [172, 314], 'card': [38, 272, 524, 86]}],
     'say': L('Open PC, then Files, then Photos and Videos.', 'Открой ПК, затем Файлы, затем Фото и видео.')},
    {'type': 'files', 'd': 8, 'own': False, 'pick': True, 'flyAt': L('@lands|2.6', '@сразу|2.6'),
     'l1': L('Pick a photo —', 'Выбери фото —'), 'l2': L("it's on your PC", 'оно уже на ПК'),
     'say': L('Pick a photo — it lands on your PC, in the Downloads folder.', 'Выбери фото — оно сразу появится на компьютере, в папке Загрузки.')})

E['i7-rgb'] = ep('i7-rgb', L('RGB', 'ПОДСВЕТКА'), (L('PC lighting', 'Подсветка ПК'), L('from your phone', 'с телефона'),
    L('Control your PC lighting from your phone.', 'Подсветка ПК с телефона.')),
    {'type': 'step', 'd': 6, 'screen': 'home', 'l1': L('PC →', 'ПК →'), 'l2': L('RGB Lighting', 'Подсветка'), 'hi2': True,
     'acts': [tab(L('@PC|1.4', '@ПК|1.4'), 'pc'), row(L('@RGB|3.4', '@Подсветка|3.4'), 2, 'rgb')],
     'say': L('Open PC, then RGB Lighting.', 'Открой ПК, затем Подсветка.')},
    {'type': 'rgb', 'd': 8, 'tapAt': L('@Apply|3.0', '@Применить|3.0'), 'l1': L('Pick a color,', 'Выбери цвет,'), 'l2': L('tap Apply', 'нажми Применить'), 'hi2': True,
     'say': L('Pick a color and tap Apply — every device changes at once.', 'Выбери цвет и нажми Применить — сразу на всех устройствах.')},
    pro=True)

E['i8-night'] = ep('i8-night', L('AUTOMATION', 'АВТОМАТИЗАЦИЯ'), (L('Your PC sleeps', 'ПК засыпает'), L('on its own', 'сам по ночам'),
    L('Your PC goes to sleep on its own every night.', 'Компьютер сам засыпает по ночам.')),
    {'type': 'step', 'd': 8, 'screen': 'home', 'l1': L('Automations', 'Автоматизации'), 'l2': L('+ → Night', '+ → Ночь'), 'hi2': True,
     'acts': [tab(L('@Automations|1.4', '@Автоматизации|1.4'), 'autos'),
              {'at': L('@plus|3.4', '@плюс|3.4'), 'tap': [534, 122], 'card': [190, 80, 390, 84], 'go': 'autos_menu', 'kind': 'fade'},
              {'at': L('@Night|5.4', '@Ночь|5.4'), 'tap': [310, 218], 'card': [193, 186, 377, 64], 'go': 'auto_night', 'kind': 'up'}],
     'say': L('Open Automations, tap plus, and choose the Night template.', 'Открой Автоматизации, нажми плюс и выбери шаблон Ночь.')},
    {'type': 'night', 'd': 11, 'tapAt': L('@Save|1.0', '@Сохрани|1.0'),
     'lightsAt': L('@lights|3.0', '@подсветку|3.0'), 'sleepAt': L('@asleep|4.8', '@засыпает|4.8'), 'l1': L('Save —', 'Сохрани —'), 'l2': L('the PC does the rest', 'ПК всё сделает'),
     'acts': [{'at': L('@Save|1.0', '@Сохрани|1.0'), 'tap': L([514, 145], [487, 145]), 'card': [16, 96, 560, 96], 'send': True}],
     'say': L('Save it — now your PC turns off the lights and falls asleep, even without your phone.',
              'Сохрани — теперь компьютер сам гасит подсветку и засыпает, даже без телефона.')},
    pro=True)

for k, v in E.items():
    with open(os.path.join(D, f'{k}.json'), 'w') as f: json.dump(v, f, ensure_ascii=False, indent=1)
print(len(E), 'episodes')
