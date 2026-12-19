# Week 4: g1 GPU hot mid-game (monitoring), f1 still emailing files to yourself (files), c1 couch remote
# (touchpad + keyboard), r1 restart from bed, a1 game lights at 7 PM (schedule, Pro), b1 setup before/after
# (RGB + night, Pro), s5 five things, m1 POV silent hook (shut down). p1 profiles and l1 app launch wait for screens.
# python3 episodes/w04/make.py -> episodes/w04/*.json (run from marketing/reels). Times as in w02 ("@word|beats").
import json, os

D = os.path.dirname(os.path.abspath(__file__))
END = {'type': 'end', 'd': 8, 'say': {'en': 'Nexus PC. On the App Store.', 'ru': 'Нексус Пи-Си. Ссылка в профиле.'}}
HOT = {'cpu': 64, 'gpu': 97, 'ram': 71, 'temp': 84}

def L(en, ru): return {'en': en, 'ru': ru}
def ep(id, scenes): return {'id': f'w04-{id}', 'series': 'scenario', 'scenes': scenes + [END]}

E = {}
E['g1-game'] = ep('g1-game', [
    {'type': 'title', 'd': 6, 'heat': True, 'game': True, 'screen': 'home',
     'l1': L('GPU running hot', 'Видеокарта'), 'l2': L('mid-game?', 'греется в игре?'),
     'say': L('GPU running hot mid-game?', 'Видеокарта греется в игре?')},
    {'type': 'monitor', 'd': 7, 'game': 'cont', 'values': HOT, 'tag': L('MONITORING', 'МОНИТОРИНГ'),
     'l1': L('Check it without', 'Проверь, не'), 'l2': L('leaving the game', 'сворачивая игру'), 'hi2': True,
     'say': L('Check it without leaving the game.', 'Проверь, не сворачивая игру.')},
    {'type': 'title', 'd': 5, 'game': 'cont', 'screen': 'monitor',
     'l1': L('Your iPhone is', 'Айфон — твой'), 'l2': L('a second screen', 'второй экран'), 'hi2': True,
     'say': L('Your iPhone is your second screen.', 'Айфон — твой второй экран.')},
])
E['f1-email'] = ep('f1-email', [
    {'type': 'oldway', 'd': 7, 'tag': L('THE OLD WAY', 'КАК РАНЬШЕ'),
     'steps': L(['Open your email', 'Send the file to yourself', 'Download it on the PC'],
                ['Открыть почту', 'Отправить файл себе', 'Скачать на ПК']),
     'say': L('Still emailing files to yourself?', 'До сих пор шлёшь файлы себе на почту?')},
    {'type': 'files', 'd': 7, 'pick': True, 'tag': L('FILES', 'ФАЙЛЫ'),
     'l1': L('iPhone → PC', 'Айфон → ПК'), 'l2': L('in one tap', 'в одно касание'), 'hi2': True,
     'say': L('Send it from your iPhone straight to your PC.', 'Отправь с айфона прямо на ПК.')},
    {'type': 'title', 'd': 5, 'screen': 'files', 'tag': L('FILES', 'ФАЙЛЫ'),
     'l1': L('Over home Wi-Fi.', 'По домашнему Wi-Fi.'), 'l2': L('No cable.', 'Без кабеля.'), 'hi2': True,
     'say': L('Over your home Wi-Fi. No cable, no cloud.', 'По домашнему Wi-Fi. Без кабеля и облака.')},
])
E['c1-couch'] = ep('c1-couch', [
    {'type': 'title', 'd': 6, 'mood': 'night', 'movie': True, 'screen': 'touchpad',
     'l1': L('Movie on your PC,', 'Фильм с ПК,'), 'l2': L('you on the couch?', 'а ты на диване?'),
     'say': L('Watching a movie on your PC from the couch?', 'Смотришь фильм с ПК на диване?')},
    {'type': 'touchpad', 'd': 6, 'mood': 'night', 'movie': 'cont', 'tag': L('TOUCHPAD', 'ТАЧПАД'),
     'l1': L('Your iPhone', 'Айфон —'), 'l2': L('is the touchpad', 'это тачпад'), 'hi2': True,
     'say': L('Your iPhone is the touchpad…', 'Айфон — это тачпад…')},
    {'type': 'keyboard', 'd': 6, 'mood': 'night', 'movie': 'cont', 'msg': L('comedy', 'комедия'), 'tag': L('KEYBOARD', 'КЛАВИАТУРА'),
     'l1': L('…and the', '…и'), 'l2': L('keyboard', 'клавиатура'), 'hi2': True,
     'say': L('…and the keyboard.', '…и клавиатура.')},
])
E['r1-restart'] = ep('r1-restart', [
    {'type': 'title', 'd': 6, 'mood': 'night', 'dialog': True, 'screen': 'home', 'n': '00:40',
     'l1': L('Update wants', 'Обновление просит'), 'l2': L('a restart?', 'перезагрузку?'),
     'say': L('Update wants a restart?', 'Обновление просит перезагрузку?')},
    {'type': 'power', 'd': 8, 'mood': 'night', 'dialog': 'cont', 'restart': True, 'tapAt': 2.0, 'tag': L('RESTART', 'ПЕРЕЗАГРУЗКА'),
     'l1': L('Do it', 'Сделай это'), 'l2': L('from bed', 'из кровати'), 'hi2': True,
     'say': L('Do it from bed.', 'Сделай это из кровати.')},
    {'type': 'title', 'd': 5, 'mood': 'night', 'screen': 'home',
     'l1': L('No need', 'Вставать'), 'l2': L('to get up', 'не нужно'), 'hi2': True,
     'say': L('No need to get up.', 'Вставать не нужно.')},
])
E['a1-evening'] = ep('a1-evening', [
    {'type': 'title', 'd': 6, 'pro': True, 'unlitUntil': 9.1, 'screen': 'auto', 'tag': L('AUTOMATIONS', 'АВТОМАТИЗАЦИИ'),
     'l1': L('Game lights at 7 PM', 'В 19:00 — игровая'), 'l2': L('— on their own', 'подсветка. Сама'), 'hi2': True,
     'say': L('Game lights at 7 PM — on their own.', 'В девятнадцать ноль-ноль — игровая подсветка. Сама.')},
    {'type': 'sched', 'd': 7, 'pro': True, 'clock': '19:00', 'from': '18:59', 'hex': '#FF4D9A', 'clockAt': 3.0, 'tag': L('AUTOMATIONS', 'АВТОМАТИЗАЦИИ'),
     'l1': L('Set it once', 'Настрой один раз'), 'l2': L('in Automations', 'в Автоматизациях'), 'hi2': True,
     'say': L('Set it once in Automations.', 'Настрой один раз в Автоматизациях.')},
    {'type': 'title', 'd': 5, 'pro': True, 'screen': 'auto', 'tag': L('AUTOMATIONS', 'АВТОМАТИЗАЦИИ'),
     'l1': L('Every evening,', 'Каждый вечер,'), 'l2': L('right on time', 'точно по времени'), 'hi2': True,
     'say': L('Every evening, right on time.', 'Каждый вечер, точно по времени.')},
])
E['b1-setup'] = ep('b1-setup', [
    {'type': 'title', 'd': 5, 'unlitUntil': 6.8, 'screen': 'rgb',
     'l1': L('My setup', 'Мой сетап'), 'l2': L('before…', 'до…'),
     'say': L('My setup before…', 'Мой сетап до…')},
    {'type': 'rgb', 'd': 7, 'pro': True, 'tag': L('RGB', 'ПОДСВЕТКА'),
     'colors': [{'at': 1.0, 'hex': '#00DCFF'}, {'at': 2.6, 'hex': '#9B5CFF'}, {'at': 4.2, 'hex': '#FF4D9A'}],
     'l1': L('…and after', '…и после'), 'hi2': True,
     'say': L('…and after.', '…и после.')},
    {'type': 'night', 'd': 8, 'mood': 'night', 'pro': True, 'tag': L('NIGHT', 'НОЧЬ'),
     'l1': L('At night it sleeps', 'А ночью сам'), 'l2': L('on its own', 'засыпает'), 'hi2': True,
     'say': L('And at night it sleeps on its own.', 'А ночью сам засыпает.')},
])
E['s5-five'] = ep('s5-five', [
    {'type': 'title', 'd': 6, 'screen': 'home', 'l1': L('5 things your iPhone', '5 вещей, которые'), 'l2': L('does with your PC', 'айфон делает с ПК'),
     'say': L('Five things your iPhone can do with your PC.', 'Пять вещей, которые айфон делает с ПК.')},
    {'type': 'power', 'd': 8, 'timer': 30, 'n': '1', 'tag': L('TIMER', 'ТАЙМЕР'),
     'l1': L('Shutdown', 'Выключение'), 'l2': L('timer', 'по таймеру'),
     'say': L('One: a shutdown timer.', 'Раз: выключение по таймеру.')},
    {'type': 'monitor', 'd': 6, 'n': '2', 'tag': L('MONITORING', 'МОНИТОРИНГ'),
     'l1': L('Live', 'Температура'), 'l2': L('temperatures', 'и загрузка'),
     'say': L('Two: live temperatures.', 'Два: температура и загрузка.')},
    {'type': 'files', 'd': 7, 'n': '3', 'pick': True, 'tag': L('PHOTOS', 'ФОТО'),
     'l1': L('Photos', 'Фото'), 'l2': L('to your PC', 'на ПК'),
     'say': L('Three: photos to your PC.', 'Три: фото на ПК.')},
    {'type': 'touchpad', 'd': 5, 'n': '4', 'tag': L('TOUCHPAD', 'ТАЧПАД'),
     'l1': L('A touchpad', 'Тачпад'), 'l2': L('in your hand', 'в руке'),
     'say': L('Four: a touchpad in your hand.', 'Четыре: тачпад в руке.')},
    {'type': 'rgb', 'd': 6, 'n': '5', 'pro': True, 'tag': L('RGB', 'ПОДСВЕТКА'),
     'colors': [{'at': 1.0, 'hex': '#00DCFF'}, {'at': 2.8, 'hex': '#FF4D9A'}],
     'l1': L('Lighting', 'Подсветка'), 'l2': L('in one tap', 'в одно касание'),
     'say': L('Five: lighting in one tap.', 'Пять: подсветка в одно касание.')},
])
E['m1-pov'] = ep('m1-pov', [
    {'type': 'title', 'd': 6, 'mood': 'night', 'heat': True, 'hum': True, 'screen': 'home', 'n': '01:30',
     'l1': L("POV: you're in bed,", 'POV: ты уже лёг,'), 'l2': L('the PC is still humming', 'а комп всё гудит')},
    {'type': 'power', 'd': 7, 'mood': 'night', 'cool': True, 'tapAt': 1.6, 'tag': L('SHUT DOWN', 'ВЫКЛЮЧЕНИЕ'),
     'l1': L('Shut it down', 'Выключи его'), 'l2': L('from your phone', 'с телефона'), 'hi2': True,
     'say': L('Shut it down from your phone.', 'Выключи его с телефона.')},
])
os.makedirs(D, exist_ok=True)
for k, v in E.items():
    with open(os.path.join(D, f'{k}.json'), 'w') as f: json.dump(v, f, ensure_ascii=False, indent=1)
print(len(E), 'episodes')
