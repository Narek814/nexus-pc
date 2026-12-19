# Week 3: life scenarios. s1 fell asleep to a movie (timer), s2 PC loud and hot (monitoring),
# s3 lighting for every mood (RGB, Pro), s4 three things your iPhone does with your PC.
# python3 episodes/w03/make.py -> episodes/w03/s*.json (run from marketing/reels). Times as in w02 ("@word|beats").
import json, os

D = os.path.dirname(os.path.abspath(__file__))
TAB = {'home': (98, 1200), 'control': (189, 1200), 'pc': (279, 1200), 'autos': (388, 1200)}
BAR = [32, 1154, 528, 100]
ROW = {1: ([30, 280, 532, 112], (240, 336)), 2: ([30, 416, 532, 114], (240, 473)), 3: ([30, 552, 532, 114], (240, 609))}
SHEET_ROW, SHEET_TAP = [12, 1046, 568, 86], [430, 1089]
END = {'type': 'end', 'd': 8, 'say': {'en': 'Nexus PC. On the App Store.', 'ru': 'Нексус Пи-Си. Ссылка в профиле.'}}

def L(en, ru): return {'en': en, 'ru': ru}
def tab(at, name):
    x, y = TAB[name]; return {'at': at, 'tap': [x, y], 'card': BAR, 'go': name, 'kind': 'tab'}
def row(at, n, go):
    rect, (x, y) = ROW[n]; return {'at': at, 'tap': [x, y], 'card': rect, 'go': go}
def ep(id, scenes): return {'id': f'w03-{id}', 'series': 'scenario', 'scenes': scenes + [END]}

E = {}
E['s1-movie'] = ep('s1-movie', [
    {'type': 'title', 'd': 6, 'mood': 'night', 'movie': True, 'screen': 'home', 'n': '23:40',
     'l1': L('Falling asleep', 'Засыпаешь'), 'l2': L('to a movie?', 'под фильм?'),
     'say': L('Falling asleep to a movie?', 'Засыпаешь под фильм?')},
    {'type': 'step', 'd': 7, 'mood': 'night', 'movie': 'cont', 'screen': 'home', 'tag': L('TIMER', 'ТАЙМЕР'),
     'l1': L('Shut Down →', 'Выключить →'), 'l2': L('In 30 Minutes', 'Через 30 минут'), 'hi2': True,
     'acts': [{'at': L('@shut|1.6', '@выключение|1.6'), 'tap': [160, 496], 'card': [30, 437, 260, 118], 'tw': 520, 'go': 'home_shut', 'kind': 'up'},
              {'at': L('@minutes|3.6', '@минут|3.6'), 'tap': SHEET_TAP, 'card': SHEET_ROW, 'tw': 880, 'go': 'home', 'kind': 'fade', 'send': True}],
     'say': L('Set your PC to shut down in thirty minutes.', 'Поставь выключение через тридцать минут.')},
    {'type': 'power', 'd': 7, 'mood': 'night', 'movie': 'cont', 'timer': 30, 'own': False, 'tapAt': 0.2, 'tag': L('TIMER', 'ТАЙМЕР'),
     'l1': L('It shuts down', 'Компьютер'), 'l2': L('on its own', 'выключится сам'),
     'say': L('It shuts down on its own.', 'Компьютер выключится сам.')},
])
E['s2-heat'] = ep('s2-heat', [
    {'type': 'title', 'd': 6, 'heat': True, 'screen': 'home',
     'l1': L('PC loud', 'Комп шумит'), 'l2': L('and hot?', 'и греется?'),
     'say': L('PC loud and hot?', 'Комп шумит и греется?')},
    {'type': 'step', 'd': 6, 'screen': 'home', 'tag': L('MONITORING', 'МОНИТОРИНГ'),
     'l1': L('PC →', 'ПК →'), 'l2': L('PC Monitor', 'Мониторинг'), 'hi2': True,
     'acts': [tab(L('@temps|1.4', '@температуру|1.4'), 'pc'), row(L('@phone|3.4', '@телефона|3.4'), 1, 'monitor')],
     'say': L('Check temps and load from your phone.', 'Смотри температуру и загрузку с телефона.')},
    {'type': 'monitor', 'd': 7, 'calm': True, 'tag': L('MONITORING', 'МОНИТОРИНГ'),
     'l1': L('CPU, GPU, RAM', 'Процессор, видеокарта,'), 'l2': L('at a glance', 'память — сразу'),
     'say': L('CPU, GPU, RAM — all at a glance.', 'Всё видно сразу: процессор, видеокарта, память.')},
])
E['s3-mood'] = ep('s3-mood', [
    {'type': 'title', 'd': 6, 'pro': True, 'screen': 'rgb', 'tag': L('RGB', 'ПОДСВЕТКА'),
     'l1': L('Same color', 'Одна подсветка'), 'l2': L('every day?', 'на все случаи?'),
     'say': L('Same RGB color every day?', 'Одна подсветка на все случаи?')},
    {'type': 'rgb', 'd': 8, 'pro': True, 'tag': L('RGB', 'ПОДСВЕТКА'),
     'colors': [{'at': 1.0, 'hex': '#00DCFF'}, {'at': 2.8, 'hex': '#FF4D9A'}, {'at': 4.6, 'hex': '#FFB040'}],
     'l1': L('Pick a color —', 'Выбери цвет —'), 'l2': L('the PC follows', 'ПК меняется'), 'hi2': True,
     'say': L('Pick a color — your PC changes instantly.', 'Выбери цвет — ПК меняется сразу.')},
    {'type': 'title', 'd': 5, 'pro': True, 'screen': 'rgb', 'tag': L('RGB', 'ПОДСВЕТКА'),
     'l1': L('Every device', 'Все устройства'), 'l2': L('at once', 'разом'),
     'say': L('Every device at once.', 'Все устройства разом.')},
])
E['s4-three'] = ep('s4-three', [
    {'type': 'title', 'd': 7, 'screen': 'home', 'l1': L('3 things your iPhone', '3 вещи, которые'), 'l2': L('does with your PC', 'айфон делает с ПК'),
     'say': L('Three things your iPhone can do with your PC. Wait for the third one.', 'Три вещи, которые твой айфон делает с ПК. Дождись третьей.')},
    {'type': 'power', 'd': 9, 'timer': 30, 'n': '1', 'tag': L('TIMER', 'ТАЙМЕР'),
     'l1': L('Shuts it down', 'Выключает'), 'l2': L('on a timer', 'по таймеру'),
     'say': L('One: shuts it down on a timer.', 'Раз: выключает по таймеру.')},
    {'type': 'monitor', 'd': 6, 'n': '2', 'tag': L('MONITORING', 'МОНИТОРИНГ'),
     'l1': L('Shows the', 'Показывает'), 'l2': L('temperature', 'температуру'),
     'say': L('Two: shows the temperature.', 'Два: показывает температуру.')},
    {'type': 'files', 'd': 7, 'n': '3', 'tag': L('PHOTOS', 'ФОТО'),
     'l1': L('Sends photos', 'Отправляет'), 'l2': L('to your PC', 'фото на ПК'),
     'say': L('Three: sends photos to your PC.', 'Три: отправляет фото на ПК.')},
])
for k, v in E.items():
    with open(os.path.join(D, f'{k}.json'), 'w') as f: json.dump(v, f, ensure_ascii=False, indent=1)
print(len(E), 'episodes')
