# Week 7: t2 sleep timer under a show, k1 type from the phone, x1 twenty photos at once, d1 one day with Nexus PC,
# p2 the Developer profile (Pro), v1 Free or Pro, n2 a quiet night (two automations, Pro), f2 "any PC?" (Windows).
# Voice lines in say.py (one phrase per speaking scene).
# python3 -B episodes/w07/make.py -> episodes/w07/*.json (run from marketing/reels). Times as in w02 ("@word|beats").
import json, os, sys

D = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, D)
from say import SAY, END

MID = {'cpu': 34, 'gpu': 22, 'ram': 48, 'temp': 52}

def L(en, ru): return {'en': en, 'ru': ru}
def ep(id, scenes):
    en, ru = SAY[id]
    talk = [s for s in scenes if s.get('talk')]
    assert len(talk) == len(en) == len(ru), id
    for k, s in enumerate(talk):
        del s['talk']; s['say'] = L(en[k], ru[k])
    return {'id': f'w07-{id}', 'series': 'scenario', 'scenes': scenes + [{'type': 'end', 'd': 8, 'say': END}]}

E = {}
E['t2-sleep'] = ep('t2-sleep', [
    {'type': 'title', 'd': 5, 'talk': 1, 'movie': True, 'mood': 'night', 'screen': 'home',
     'l1': L('Falling asleep', 'Засыпаешь'), 'l2': L('to a show?', 'под сериал?')},
    {'type': 'sleep', 'd': 9, 'talk': 1, 'movie': 'cont', 'mood': 'night', 'timer': 45, 'tapAt': 1.4, 'cardAt': 0.3,
     'tag': L('SLEEP TIMER', 'ТАЙМЕР СНА'), 'l1': L('Set a timer —', 'Поставь таймер —'), 'l2': L('and sleep', 'и спи'), 'hi2': True},
    {'type': 'title', 'd': 5, 'talk': 1, 'mood': 'night', 'asleep': True, 'screen': 'home',
     'l1': L('It sleeps', 'ПК уснёт'), 'l2': L('on its own', 'сам'), 'hi2': True},
])
E['k1-type'] = ep('k1-type', [
    {'type': 'title', 'd': 6, 'talk': 1, 'screen': 'keyboard',
     'l1': L('Need to type', 'Напечатать'), 'l2': L('on your PC?', 'на ПК?')},
    {'type': 'keyboard', 'd': 7, 'talk': 1, 'msg': L('weather tomorrow', 'погода на завтра'), 'tag': L('KEYBOARD', 'КЛАВИАТУРА'),
     'l1': L('Type it', 'Печатай'), 'l2': L('from your phone', 'с телефона'), 'hi2': True},
    {'type': 'title', 'd': 5, 'talk': 1, 'screen': 'keyboard',
     'l1': L('Without leaving', 'Не вставая'), 'l2': L('the couch', 'с дивана'), 'hi2': True},
])
E['x1-batch'] = ep('x1-batch', [
    {'type': 'title', 'd': 5, 'talk': 1, 'screen': 'files',
     'l1': L('20 photos', '20 фото'), 'l2': L('to your PC?', 'на ПК?')},
    {'type': 'files', 'd': 10, 'talk': 1, 'batch': 20, 'tapAt': 1.2, 'tag': L('FILES', 'ФАЙЛЫ'),
     'l1': L('Pick them all —', 'Выбери все —'), 'l2': L('and send', 'и отправь'), 'hi2': True},
    {'type': 'title', 'd': 5, 'talk': 1, 'screen': 'files', 'tag': L('FILES', 'ФАЙЛЫ'),
     'l1': L('Over', 'По домашнему'), 'l2': L('home Wi-Fi', 'Wi-Fi'), 'hi2': True},
])
E['d1-day'] = ep('d1-day', [
    {'type': 'title', 'd': 4, 'talk': 1, 'screen': 'home',
     'l1': L('One day with', 'Один день'), 'l2': L('Nexus PC', 'с Nexus PC'), 'hi2': True},
    {'type': 'profile', 'd': 5, 'talk': 1, 'prof': 1, 'pro': True, 'tapAt': 1.2, 'cardAt': 0.2, 'tag': L('09:00', '09:00'),
     'l1': L('Morning —', 'Утро —'), 'l2': L('a profile', 'профиль'), 'hi2': True},
    {'type': 'files', 'd': 5, 'talk': 1, 'tapAt': 0.9, 'tag': L('14:00', '14:00'),
     'l1': L('Afternoon —', 'День —'), 'l2': L('photos', 'фото'), 'hi2': True},
    {'type': 'rgb', 'd': 5, 'talk': 1, 'pro': True, 'colors': [{'at': 1.0, 'hex': '#FF4D9A'}], 'tag': L('20:00', '20:00'),
     'l1': L('Evening —', 'Вечер —'), 'l2': L('lights', 'подсветка'), 'hi2': True},
    {'type': 'power', 'd': 7, 'talk': 1, 'mood': 'night', 'timer': 30, 'tapAt': 1.0, 'cardAt': 0.2, 'tag': L('23:30', '23:30'),
     'l1': L('Night —', 'Ночь —'), 'l2': L('a timer', 'таймер'), 'hi2': True},
])
E['p2-work'] = ep('p2-work', [
    {'type': 'title', 'd': 4, 'talk': 1, 'screen': 'home',
     'l1': L('Starting', 'Садишься'), 'l2': L('work?', 'работать?')},
    {'type': 'profile', 'd': 10, 'talk': 1, 'prof': 1, 'pro': True, 'tapAt': L('@tap|1.8', '@касание|1.8'), 'tag': L('PROFILES', 'ПРОФИЛИ'),
     'l1': L('One tap —', 'Одно касание —'), 'l2': L('ready to work', 'всё для работы'), 'hi2': True},
])
FREE = L(['Shut down, restart, sleep', 'Monitoring', 'Touchpad & keyboard', 'File transfer', 'Launch apps'],
         ['Выключение, перезагрузка, сон', 'Мониторинг', 'Тачпад и клавиатура', 'Передача файлов', 'Запуск программ'])
PRO = L(['RGB lighting control', 'Automations', 'Extended monitoring', 'Extended file transfer'],
        ['Управление RGB-подсветкой', 'Автоматизации', 'Расширенный мониторинг', 'Расширенная передача файлов'])
E['v1-pro'] = ep('v1-pro', [
    {'type': 'title', 'd': 3, 'talk': 1, 'screen': 'home', 'l1': L("What's", 'Что'), 'l2': L('free?', 'бесплатно?'), 'hi2': True},
    {'type': 'list', 'd': 8, 'talk': 1, 'gap': 0.7, 'tag': L('FREE', 'БЕСПЛАТНО'),
     'items': {lang: [{'t': t} for t in FREE[lang]] for lang in ('en', 'ru')}, 'l1': L('Free', 'Бесплатно')},
    {'type': 'title', 'd': 3, 'talk': 1, 'screen': 'home', 'l1': L('And', 'А в'), 'l2': L('with Pro?', 'версии Pro?'), 'hi2': True},
    {'type': 'list', 'd': 9, 'talk': 1, 'gap': 0.9, 'pro': True, 'tag': L('PRO', 'PRO'),
     'items': {lang: [{'t': t, 'pro': True} for t in PRO[lang]] for lang in ('en', 'ru')}, 'l1': L('Pro', 'Pro')},
    {'type': 'title', 'd': 4, 'talk': 1, 'screen': 'home', 'l1': L('Start', 'Начни'), 'l2': L('free', 'бесплатно'), 'hi2': True},
])
E['n2-night'] = ep('n2-night', [
    {'type': 'title', 'd': 5, 'talk': 1, 'mood': 'night', 'bright': True, 'hum': True, 'screen': 'auto',
     'l1': L('Loud and glowing', 'Ночью ПК шумит'), 'l2': L('at night?', 'и светится?')},
    {'type': 'sched', 'd': 6, 'talk': 1, 'mood': 'night', 'pro': True, 'act': 'off', 'from': '22:59', 'clock': '23:00',
     'clockAt': L('@eleven|2.5', '@двадцать|2.5'), 'tag': L('AUTOMATION', 'АВТОМАТИЗАЦИЯ'),
     'l1': L('23:00 —', '23:00 —'), 'l2': L('lights off', 'подсветка гаснет'), 'hi2': True},
    {'type': 'sched', 'd': 9, 'talk': 1, 'mood': 'night', 'pro': True, 'act': 'shut', 'unlit': True, 'from': '00:59', 'clock': '01:00',
     'clockAt': L('@one|2.5', '@час|2.5'), 'tag': L('AUTOMATION', 'АВТОМАТИЗАЦИЯ'),
     'l1': L('01:00 —', '01:00 —'), 'l2': L('PC shuts down', 'ПК выключается'), 'hi2': True},
])
E['f2-faq'] = ep('f2-faq', [
    {'type': 'title', 'd': 5, 'talk': 1, 'bubble': 'comment', 'screen': 'home',
     'l1': L('Does it work', 'А с любым ПК'), 'l2': L('with any PC?', 'работает?')},
    {'type': 'title', 'd': 4, 'talk': 1, 'tag': L('ANSWER', 'ОТВЕТ'), 'screen': 'home',
     'l1': L('With', 'С ПК'), 'l2': L('Windows PCs', 'на Windows'), 'hi2': True},
    {'type': 'monitor', 'd': 8, 'talk': 1, 'values': MID, 'tag': L('HOME WI-FI', 'ДОМАШНИЙ WI-FI'),
     'l1': L('iPhone + PC', 'iPhone + ПК'), 'l2': L('on home Wi-Fi', 'по домашнему Wi-Fi'), 'hi2': True},
])
for k, v in E.items():
    with open(os.path.join(D, f'{k}.json'), 'w') as f: json.dump(v, f, ensure_ascii=False, indent=1)
print(len(E), 'episodes')
