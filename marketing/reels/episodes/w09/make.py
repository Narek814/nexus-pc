# Week 9: a4 the PC gets ready for work at 09:00 (automation runs a profile, Pro), t3 10/30/60-minute timers,
# and four silent reels (captions + SFX, no voice): s7 the sound of one tap, c5 a colour for every weekday (Pro),
# r5 speedrun: shut down the PC, m4 morning in five seconds.
# Voice lines in say.py (one phrase per speaking scene; silent reels have none).
# python3 -B episodes/w09/make.py -> episodes/w09/*.json (run from marketing/reels). Times as in w02 ("@word|beats").
import json, os, sys

D = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, D)
from say import SAY, END

MID = {'cpu': 34, 'gpu': 22, 'ram': 48, 'temp': 52}

def L(en, ru): return {'en': en, 'ru': ru}
def ep(id, scenes):
    en, ru = SAY.get(id, ([], []))
    talk = [s for s in scenes if s.get('talk')]
    assert len(talk) == len(en) == len(ru), id
    for k, s in enumerate(talk):
        del s['talk']; s['say'] = L(en[k], ru[k])
    end = {'type': 'end', 'd': 8, **({'say': END} if en else {})}
    return {'id': f'w09-{id}', 'series': 'scenario', 'scenes': scenes + [end]}

E = {}
E['a4-workday'] = ep('a4-workday', [
    {'type': 'title', 'd': 4, 'talk': 1, 'screen': 'auto',
     'l1': L('Ready for work —', 'ПК готов'), 'l2': L('on its own', 'к работе сам')},
    {'type': 'sched', 'd': 9, 'talk': 1, 'pro': True, 'act': 'profile', 'from': '08:59', 'clock': '09:00',
     'clockAt': L('@nine|2.5', '@девять|2.5'), 'tag': L('AUTOMATION', 'АВТОМАТИЗАЦИЯ'),
     'l1': L('09:00 —', '09:00 —'), 'l2': L('work profile', 'рабочий профиль'), 'hi2': True},
    {'type': 'title', 'd': 5, 'talk': 1, 'screen': 'home',
     'l1': L('Editor, browser, chat —', 'Редактор, браузер, чат —'), 'l2': L('already open', 'уже открыты'), 'hi2': True},
])
E['t3-timers'] = ep('t3-timers', [
    {'type': 'title', 'd': 4, 'talk': 1, 'screen': 'home',
     'l1': L('10, 30', '10, 30'), 'l2': L('or 60 minutes?', 'или 60 минут?')},
    {'type': 'title', 'd': 6, 'talk': 1, 'game': True, 'screen': 'home',
     'count': L([[0.5, 10, 'MATCH'], [1.9, 30, 'EPISODE'], [3.5, 60, 'DOWNLOAD']],
                [[0.5, 10, 'МАТЧ'], [1.7, 30, 'СЕРИЯ'], [3.1, 60, 'ЗАГРУЗКА']]),   # on the words
     'l1': L('Match. Episode.', 'Матч. Серия.'), 'l2': L('Download.', 'Загрузка.'), 'hi2': True},
    {'type': 'power', 'd': 9, 'talk': 1, 'mood': 'night', 'timer': 30, 'tapAt': 1.2, 'cardAt': 0.2, 'tag': L('TIMER', 'ТАЙМЕР'),
     'l1': L('Set a timer —', 'Поставь таймер —'), 'l2': L('PC shuts down', 'ПК выключится сам'), 'hi2': True},
])
E['s7-asmr'] = ep('s7-asmr', [
    {'type': 'title', 'd': 6, 'mood': 'night', 'heat': True, 'hum': True, 'screen': 'home',
     'l1': L('The best sound', 'Самый приятный'), 'l2': L('of the evening', 'звук вечера')},
    {'type': 'power', 'd': 8, 'mood': 'night', 'cool': True, 'tapAt': 2.6, 'cardAt': 0.5, 'tag': L('SHUT DOWN', 'ВЫКЛЮЧЕНИЕ'),
     'l1': L('One tap.', 'Одно касание.'), 'l2': L('Click.', 'Щёлк.'), 'hi2': True},
    {'type': 'title', 'd': 5, 'mood': 'night', 'asleep': True, 'screen': 'home',
     'l1': L('And', 'И'), 'l2': L('silence', 'тишина'), 'hi2': True},
])
DAYS = L(['MON', 'TUE', 'WED', 'THU', 'FRI', 'SAT', 'SUN'], ['ПН', 'ВТ', 'СР', 'ЧТ', 'ПТ', 'СБ', 'ВС'])
HEX = ['#00DCFF', '#3CE07A', '#9B5CFF', '#FF9A3C', '#FF4D9A', '#FFD23C', '#5C7CFF']
AT = [0.6 + k * 1.6 for k in range(7)]
E['c5-week'] = ep('c5-week', [
    {'type': 'title', 'd': 4, 'screen': 'rgb',
     'l1': L('A color', 'Цвет'), 'l2': L('for every day', 'на каждый день')},
    {'type': 'rgb', 'd': 13, 'pro': True, 'tag': L('RGB', 'ПОДСВЕТКА'),
     'colors': [{'at': a, 'hex': h} for a, h in zip(AT, HEX)],
     'count': {lang: [[a, dd, ''] for a, dd in zip(AT, DAYS[lang])] for lang in ('en', 'ru')},
     'l1': L('Monday to Sunday —', 'С понедельника по воскресенье —'), 'l2': L('from your phone', 'с телефона'), 'hi2': True},
    {'type': 'title', 'd': 5, 'screen': 'rgb',
     'l1': L('Which one', 'А твой —'), 'l2': L('is yours?', 'какой?'), 'hi2': True},
])
E['r5-speedrun'] = ep('r5-speedrun', [
    {'type': 'title', 'd': 4, 'game': True, 'screen': 'home',
     'l1': L('Speedrun:', 'Спидран:'), 'l2': L('shut down the PC', 'выключить ПК'), 'hi2': True},
    {'type': 'title', 'd': 9, 'game': 'cont', 'walk': {'m': 6}, 'screen': 'home', 'tag': L('ON FOOT', 'ПЕШКОМ'),
     'count': L([[0.5 + k * 0.9, k + 1, 'SEC'] for k in range(8)], [[0.5 + k * 0.9, k + 1, 'СЕК'] for k in range(8)]),
     'l1': L('On foot:', 'Пешком:'), 'l2': L('8 seconds', '8 секунд')},
    {'type': 'power', 'd': 6, 'game': 'cont', 'tapAt': 1.0, 'cardAt': 0.2, 'tag': L('NEXUS PC', 'NEXUS PC'),
     'l1': L('Nexus PC:', 'Nexus PC:'), 'l2': L('one tap', 'одно касание'), 'hi2': True},
    {'type': 'title', 'd': 4, 'screen': 'home', 'tag': L('RESULT', 'ИТОГ'), 'count': L([[0.3, '0.8', 'SEC']], [[0.3, '0,8', 'СЕК']]),
     'l1': L('New', 'Новый'), 'l2': L('record', 'рекорд'), 'hi2': True},
])
E['m4-morning'] = ep('m4-morning', [
    {'type': 'title', 'd': 4, 'screen': 'home',
     'l1': L('Morning', 'Утро'), 'l2': L('in 5 seconds', 'за 5 секунд'), 'hi2': True},
    {'type': 'profile', 'd': 5, 'prof': 1, 'tapAt': 1.0, 'cardAt': 0.2, 'tag': L('1 / 3', '1 / 3'),
     'l1': L('Profile —', 'Профиль —'), 'l2': L('apps open', 'программы открыты'), 'hi2': True},
    {'type': 'rgb', 'd': 4, 'pro': True, 'colors': [{'at': 0.9, 'hex': '#FF9A3C'}], 'tag': L('2 / 3', '2 / 3'),
     'l1': L('Lights —', 'Подсветка —'), 'l2': L('warm', 'тёплая'), 'hi2': True},
    {'type': 'monitor', 'd': 5, 'values': MID, 'tag': L('3 / 3', '3 / 3'),
     'l1': L('PC —', 'ПК —'), 'l2': L('all good', 'в порядке'), 'hi2': True},
    {'type': 'title', 'd': 4, 'screen': 'home',
     'l1': L('Ready.', 'Готово.'), 'l2': L('Coffee?', 'Кофе?'), 'hi2': True},
])
for k, v in E.items():
    with open(os.path.join(D, f'{k}.json'), 'w') as f: json.dump(v, f, ensure_ascii=False, indent=1)
print(len(E), 'episodes')
