# Week 5: o1 four steps or one (shut down), k1 render done? (monitoring), n1 lights brighter than a nightlight
# (RGB brightness, Pro), q1 guess the GPU temp (monitoring), d1 a day with Nexus PC, t1 ASMR taps (no voice),
# h1 meme to the PC (files), z1 falling asleep to a show (sleep timer). p1 profiles and l1 app launch wait for screens.
# python3 episodes/w05/make.py -> episodes/w05/*.json (run from marketing/reels). Times as in w02 ("@word|beats").
import json, os

D = os.path.dirname(os.path.abspath(__file__))
SAY_END = {'en': 'Nexus PC. On the App Store.', 'ru': 'Нексус Пи-Си. Ссылка в профиле.'}
HOT = {'cpu': 64, 'gpu': 97, 'ram': 71, 'temp': 84}
REND = {'cpu': 98, 'gpu': 41, 'ram': 63, 'temp': 82}
IDLE = {'cpu': 12, 'gpu': 3, 'ram': 41, 'temp': 48}

def L(en, ru): return {'en': en, 'ru': ru}
def ep(id, scenes, voice=True):
    end = {'type': 'end', 'd': 8, **({'say': SAY_END} if voice else {})}
    return {'id': f'w05-{id}', 'series': 'scenario', 'scenes': scenes + [end]}

E = {}
E['o1-steps'] = ep('o1-steps', [
    {'type': 'oldway', 'd': 8, 'tag': L('THE OLD WAY', 'КАК РАНЬШЕ'),
     'steps': L(['Get up', 'Start', 'Power', 'Shut down'], ['Встать', 'Пуск', 'Завершение работы', 'Выключить']),
     'say': L('Shutting down takes four steps.', 'Выключить ПК — четыре шага.')},
    {'type': 'power', 'd': 6, 'tapAt': 1.4, 'cardAt': 0.3, 'tag': L('SHUT DOWN', 'ВЫКЛЮЧЕНИЕ'),
     'l1': L('Or one.', 'Или один.'), 'hi2': True,
     'say': L('Or one.', 'Или один.')},
    {'type': 'title', 'd': 5, 'screen': 'home',
     'l1': L('From any room', 'Из любой комнаты'), 'l2': L('at home', 'дома'), 'hi2': True,
     'say': L('From any room at home.', 'Из любой комнаты дома.')},
])
E['k1-kitchen'] = ep('k1-kitchen', [
    {'type': 'title', 'd': 6, 'heat': True, 'render': {'from': 62, 'to': 74}, 'screen': 'home',
     'l1': L('Is the render', 'Дорендерилось'), 'l2': L('done yet?', 'уже?'),
     'say': L('Is the render done yet?', 'Дорендерилось уже?')},
    {'type': 'monitor', 'd': 9, 'values': REND, 'valuesTo': IDLE, 'dropAt': L('@kitchen+1.5|5', '@кухни+1.5|5'),
     'render': {'from': 74, 'to': 100}, 'tag': L('MONITORING', 'МОНИТОРИНГ'),
     'l1': L('Check the load', 'Проверь загрузку'), 'l2': L('from the kitchen', 'с кухни'), 'hi2': True,
     'say': L('Check the load from the kitchen.', 'Проверь загрузку с кухни.')},
    {'type': 'title', 'd': 6, 'render': {'from': 100, 'to': 100}, 'values': IDLE, 'screen': 'monitor', 'tag': L('MONITORING', 'МОНИТОРИНГ'),
     'l1': L('CPU is idle —', 'Процессор отдыхает —'), 'l2': L("it's done", 'готово'), 'hi2': True,
     'say': L("CPU is idle — it's done.", 'Процессор отдыхает — готово.')},
])
E['n1-glow'] = ep('n1-glow', [
    {'type': 'title', 'd': 6, 'mood': 'night', 'bright': True, 'screen': 'rgb',
     'l1': L('Brighter than', 'ПК светится'), 'l2': L('a nightlight?', 'ярче ночника?'),
     'say': L('Your PC glows brighter than your nightlight?', 'ПК светится ярче ночника?')},
    {'type': 'rgb', 'd': 8, 'mood': 'night', 'pro': True, 'dim': {'at': 1.0}, 'tag': L('RGB', 'ПОДСВЕТКА'),
     'l1': L('Lights off', 'Погаси подсветку'), 'l2': L('from bed', 'из кровати'), 'hi2': True,
     'say': L('Turn the lights off from bed.', 'Погаси подсветку из кровати.')},
    {'type': 'title', 'd': 5, 'mood': 'night', 'dark': True, 'screen': 'rgb',
     'l1': L('Good night', 'Спокойной ночи'), 'hi2': True,
     'say': L('Good night.', 'Спокойной ночи.')},
])
E['q1-guess'] = ep('q1-guess', [
    {'type': 'title', 'd': 6, 'game': True, 'screen': 'home',
     'l1': L('Guess my', 'Угадай температуру'), 'l2': L('GPU temp', 'видеокарты'), 'hi2': True,
     'say': L('Guess my GPU temperature. Answer at the end.', 'Угадай температуру видеокарты. Ответ в конце.')},
    {'type': 'quiz', 'd': 8, 'game': 'cont', 'l1': L('Your guess?', 'Твой вариант?'), 'choices': ['60°', '75°', '90°'],
     'at': L(['@sixty|0.8', '@seventy|2.2', '@ninety|3.6'], ['@шестьдесят|0.8', '@семьдесят|2.2', '@девяносто|3.6']),
     'say': L('Sixty? Seventy-five? Ninety?', 'Шестьдесят? Семьдесят пять? Девяносто?')},
    {'type': 'monitor', 'd': 8, 'game': 'cont', 'values': HOT, 'tag': L('MONITORING', 'МОНИТОРИНГ'),
     'l1': L('84 °C', '84 °C'), 'l2': L('live on iPhone', 'вживую на айфоне'), 'hi2': True,
     'say': L('Eighty-four. My iPhone shows it live.', 'Восемьдесят четыре. Айфон показывает это вживую.')},
])
E['d1-day'] = ep('d1-day', [
    {'type': 'title', 'd': 5, 'screen': 'home',
     'l1': L('My PC day,', 'Весь день с ПК —'), 'l2': L('all from my phone', 'с телефона'), 'hi2': True,
     'say': L('My PC day, all from my phone.', 'Весь день с ПК — с телефона.')},
    {'type': 'files', 'd': 7, 'pick': True, 'n': '09:00', 'tag': L('MORNING', 'УТРО'),
     'l1': L('Photos', 'Фото'), 'l2': L('to the PC', 'на ПК'), 'hi2': True,
     'say': L('Morning: photos to the PC.', 'Утро: фото на ПК.')},
    {'type': 'monitor', 'd': 6, 'n': '14:00', 'tag': L('AFTERNOON', 'ДЕНЬ'),
     'l1': L('Checking', 'Смотрю'), 'l2': L('the load', 'загрузку'), 'hi2': True,
     'say': L('Afternoon: check the load.', 'День: смотрю загрузку.')},
    {'type': 'rgb', 'd': 6, 'pro': True, 'n': '19:00', 'tag': L('EVENING', 'ВЕЧЕР'),
     'colors': [{'at': 1.0, 'hex': '#FF4D9A'}],
     'l1': L('Game', 'Игровая'), 'l2': L('lights', 'подсветка'), 'hi2': True,
     'say': L('Evening: game lights.', 'Вечер: игровая подсветка.')},
    {'type': 'power', 'd': 8, 'mood': 'night', 'timer': 30, 'n': '23:30', 'tag': L('NIGHT', 'НОЧЬ'),
     'l1': L('Shutdown', 'Таймер'), 'l2': L('timer', 'выключения'), 'hi2': True,
     'say': L('Night: shutdown timer.', 'Ночь: таймер выключения.')},
])
E['t1-tap'] = ep('t1-tap', [
    {'type': 'touchpad', 'd': 6, 'tag': L('TOUCHPAD', 'ТАЧПАД'),
     'l1': L('Turn', 'Включи'), 'l2': L('sound on', 'звук'), 'hi2': True,
     'extraHits': [[0.7, 'tick', {'gain': 0.8}], [1.7, 'tick', {'gain': 0.8}], [2.7, 'click', {'gain': 0.7}], [3.7, 'tick', {'gain': 0.8}], [4.7, 'click', {'gain': 0.7}]]},
    {'type': 'keyboard', 'd': 6, 'msg': L('click clack', 'клик-клак'), 'tag': L('KEYBOARD', 'КЛАВИАТУРА'),
     'l1': L('Click.', 'Клик.'), 'hi2': True},
    {'type': 'rgb', 'd': 7, 'pro': True, 'tag': L('RGB', 'ПОДСВЕТКА'),
     'colors': [{'at': 0.6, 'hex': '#00DCFF'}, {'at': 1.8, 'hex': '#9B5CFF'}, {'at': 3.0, 'hex': '#FF4D9A'}, {'at': 4.2, 'hex': '#3CE07A'}],
     'l1': L('Glow.', 'Свет.'), 'hi2': True},
], voice=False)
E['h1-meme'] = ep('h1-meme', [
    {'type': 'title', 'd': 6, 'screen': 'files',
     'l1': L('Meme on your phone,', 'Мем на телефоне,'), 'l2': L('need it on your PC?', 'а нужен на ПК?'),
     'say': L('Meme on your phone, need it on your PC?', 'Мем на телефоне, а нужен на ПК?')},
    {'type': 'files', 'd': 7, 'pick': True, 'pic': 'cat', 'tag': L('FILES', 'ФАЙЛЫ'),
     'l1': L('One tap —', 'Одно касание —'), 'l2': L("and it's there", 'и он там'), 'hi2': True,
     'say': L("One tap — and it's there.", 'Одно касание — и он там.')},
    {'type': 'title', 'd': 5, 'screen': 'files', 'tag': L('FILES', 'ФАЙЛЫ'),
     'l1': L('Over', 'По домашнему'), 'l2': L('home Wi-Fi', 'Wi-Fi'), 'hi2': True,
     'say': L('Over your home Wi-Fi.', 'По домашнему вай-фаю.')},
])
E['z1-late'] = ep('z1-late', [
    {'type': 'title', 'd': 6, 'mood': 'night', 'movie': True, 'screen': 'home', 'n': '00:50',
     'l1': L('Falling asleep', 'Опять уснёшь'), 'l2': L('to a show again?', 'под сериал?'),
     'say': L('Falling asleep to a show again?', 'Опять уснёшь под сериал?')},
    {'type': 'sleep', 'd': 9, 'mood': 'night', 'movie': 'cont', 'timer': 30, 'tag': L('SLEEP TIMER', 'ТАЙМЕР СНА'),
     'l1': L('Set', 'Поставь'), 'l2': L('a timer', 'таймер'), 'hi2': True,
     'say': L('Set a timer.', 'Поставь таймер.')},
    {'type': 'title', 'd': 6, 'mood': 'night', 'asleep': True, 'screen': 'home',
     'l1': L('It sleeps', 'ПК уснёт'), 'l2': L('after you do', 'следом за тобой'), 'hi2': True,
     'say': L('The PC sleeps after you do.', 'ПК уснёт следом за тобой.')},
])
os.makedirs(D, exist_ok=True)
for k, v in E.items():
    with open(os.path.join(D, f'{k}.json'), 'w') as f: json.dump(v, f, ensure_ascii=False, indent=1)
print(len(E), 'episodes')
