# Week 6: f1 "does it work over the internet?" (honest answer: home Wi-Fi), c1 how many times you get up,
# m1 "turn off the computer!", s1 stress test, g1 three touchpad gestures, r1 colour for your mood (Pro),
# w1 a paper to the PC, b1 before / after (metres on foot), a2 lights off at 23:00 (automation, Pro),
# p1 profiles, l1 launch an app. Voice lines in say.py (one phrase per speaking scene).
# python3 episodes/w06/make.py -> episodes/w06/*.json (run from marketing/reels). Times as in w02 ("@word|beats").
import json, os, sys

D = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, D)
from say import SAY, END

MID = {'cpu': 71, 'gpu': 64, 'ram': 58, 'temp': 68}
HOT = {'cpu': 100, 'gpu': 99, 'ram': 74, 'temp': 92}

def L(en, ru): return {'en': en, 'ru': ru}
def ep(id, scenes):
    en, ru = SAY[id]
    talk = [s for s in scenes if s.get('talk')]
    assert len(talk) == len(en) == len(ru), id
    for k, s in enumerate(talk):
        del s['talk']; s['say'] = L(en[k], ru[k])
    return {'id': f'w06-{id}', 'series': 'scenario', 'scenes': scenes + [{'type': 'end', 'd': 8, 'say': END}]}

E = {}
E['f1-faq'] = ep('f1-faq', [
    {'type': 'title', 'd': 6, 'talk': 1, 'bubble': 'comment', 'screen': 'home',
     'l1': L('Does it work', 'Работает'), 'l2': L('over the internet?', 'через интернет?')},
    {'type': 'title', 'd': 5, 'talk': 1, 'tag': L('ANSWER', 'ОТВЕТ'),
     'l1': L('No —', 'Нет —'), 'l2': L('home Wi-Fi only', 'только дома по Wi-Fi'), 'hi2': True},
    {'type': 'power', 'd': 6, 'talk': 1, 'tapAt': 1.4, 'cardAt': 0.3, 'tag': L('SHUT DOWN', 'ВЫКЛЮЧЕНИЕ'),
     'l1': L('From any room —', 'Из любой комнаты —'), 'l2': L('one tap', 'одно касание'), 'hi2': True},
])
STEPS = L(['PAUSE', 'VOLUME', 'NEXT', 'PAUSE', 'VOLUME', 'LOCK', 'SHUT DOWN'],
          ['ПАУЗА', 'ГРОМКОСТЬ', 'ДАЛЬШЕ', 'ПАУЗА', 'ГРОМКОСТЬ', 'БЛОКИРОВКА', 'ВЫКЛЮЧИТЬ'])
E['c1-count'] = ep('c1-count', [
    {'type': 'title', 'd': 8, 'talk': 1, 'movie': True, 'screen': 'home',
     'count': {lang: [[0.6 + k * 0.8, k + 1, lab] for k, lab in enumerate(STEPS[lang])] for lang in ('en', 'ru')},
     'l1': L('How many times', 'Сколько раз'), 'l2': L('do you get up?', 'встаёшь к ПК?')},
    {'type': 'touchpad', 'd': 5, 'talk': 1, 'movie': 'cont', 'tag': L('TOUCHPAD', 'ТАЧПАД'),
     'l1': L('Pause —', 'Пауза —'), 'l2': L('from the couch', 'с дивана'), 'hi2': True},
    {'type': 'power', 'd': 6, 'talk': 1, 'mood': 'night', 'tapAt': 1.2, 'cardAt': 0.2, 'tag': L('SHUT DOWN', 'ВЫКЛЮЧЕНИЕ'),
     'l1': L('Shut down —', 'Выключение —'), 'l2': L('from bed', 'из кровати'), 'hi2': True},
    {'type': 'title', 'd': 5, 'talk': 1, 'screen': 'home', 'count': [[0.8, 0, '']],
     'l1': L('Got up:', 'Встал:'), 'l2': L('0 times', '0 раз'), 'hi2': True},
])
E['m1-shout'] = ep('m1-shout', [
    {'type': 'title', 'd': 6, 'talk': 1, 'bubble': 'shout', 'game': True, 'screen': 'home',
     'l1': L('Turn off', 'Выключи'), 'l2': L('the computer!', 'компьютер!')},
    {'type': 'power', 'd': 5, 'talk': 1, 'game': 'cont', 'tapAt': 1.0, 'cardAt': 0.2, 'tag': L('SHUT DOWN', 'ВЫКЛЮЧЕНИЕ'),
     'l1': L('One tap.', 'Одно касание.'), 'hi2': True},
    {'type': 'title', 'd': 5, 'talk': 1, 'screen': 'home',
     'l1': L('Done —', 'Готово —'), 'l2': L('without getting up', 'не вставая'), 'hi2': True},
])
E['s1-stress'] = ep('s1-stress', [
    {'type': 'title', 'd': 5, 'talk': 1, 'heat': True, 'screen': 'home',
     'l1': L('Stress test', 'Идёт'), 'l2': L('running', 'стресс-тест')},
    {'type': 'monitor', 'd': 9, 'talk': 1, 'values': MID, 'valuesTo': HOT, 'dropAt': L('@live|2', '@температурой|2'),
     'tag': L('MONITORING', 'МОНИТОРИНГ'),
     'l1': L('Watch it live', 'Следи вживую'), 'l2': L('from the couch', 'с дивана'), 'hi2': True},
    {'type': 'power', 'd': 6, 'talk': 1, 'cool': True, 'tapAt': L('@shut+0.3|2', '@выключи|2'), 'cardAt': 0.3,
     'tag': L('SHUT DOWN', 'ВЫКЛЮЧЕНИЕ'), 'l1': L('Too hot?', 'Горячо?'), 'l2': L('Shut it down', 'Выключи'), 'hi2': True},
])
E['g1-gestures'] = ep('g1-gestures', [
    {'type': 'title', 'd': 5, 'talk': 1, 'screen': 'touchpad',
     'l1': L('Three touchpad', 'Три жеста'), 'l2': L('tricks', 'тачпада'), 'hi2': True},
    {'type': 'touchpad', 'd': 6, 'talk': 1, 'gesture': 'scroll', 'n': '1', 'tag': L('SCROLL', 'ПРОКРУТКА'),
     'l1': L('Two fingers', 'Два пальца —'), 'l2': L('to scroll', 'прокрутка'), 'hi2': True},
    {'type': 'touchpad', 'd': 5, 'talk': 1, 'gesture': 'right', 'n': '2', 'tag': L('RIGHT CLICK', 'ПРАВЫЙ КЛИК'),
     'l1': L('Two-finger tap —', 'Касание двумя —'), 'l2': L('right click', 'правый клик'), 'hi2': True},
    {'type': 'touchpad', 'd': 6, 'talk': 1, 'gesture': 'drag', 'n': '3', 'tag': L('DRAG', 'ПЕРЕТАСКИВАНИЕ'),
     'l1': L('Hold', 'Удержание —'), 'l2': L('to drag', 'перетаскивание'), 'hi2': True},
])
E['r1-mood'] = ep('r1-mood', [
    {'type': 'rgb', 'd': 8, 'talk': 1, 'pro': True, 'tag': L('RGB', 'ПОДСВЕТКА'),
     'colors': [{'at': 0.6 + k, 'hex': h} for k, h in enumerate(['#00DCFF', '#9B5CFF', '#FF4D9A', '#3CE07A', '#FF9A3C'])],
     'l1': L('Pick a color', 'Выбери цвет'), 'l2': L('for your mood', 'под настроение'), 'hi2': True},
    {'type': 'title', 'd': 5, 'talk': 1, 'screen': 'rgb',
     'l1': L('Which one', 'А твой —'), 'l2': L('is yours?', 'какой?'), 'hi2': True},
])
E['w1-doc'] = ep('w1-doc', [
    {'type': 'title', 'd': 5, 'talk': 1, 'screen': 'files',
     'l1': L('Need a paper', 'Нужен документ'), 'l2': L('on your PC?', 'на ПК?')},
    {'type': 'files', 'd': 7, 'talk': 1, 'pick': True, 'pic': 'doc', 'tag': L('FILES', 'ФАЙЛЫ'),
     'l1': L('Snap it —', 'Сфоткай —'), 'l2': L("it's on the PC", 'и он уже там'), 'hi2': True},
    {'type': 'title', 'd': 5, 'talk': 1, 'screen': 'files', 'tag': L('FILES', 'ФАЙЛЫ'),
     'l1': L('Over', 'По домашнему'), 'l2': L('home Wi-Fi', 'Wi-Fi'), 'hi2': True},
])
E['b1-before'] = ep('b1-before', [
    {'type': 'title', 'd': 8, 'talk': 1, 'walk': {'m': 12}, 'screen': 'home', 'tag': L('BEFORE', 'ДО'),
     'l1': L('To the PC', 'До ПК'), 'l2': L('and back', 'и обратно')},
    {'type': 'power', 'd': 6, 'talk': 1, 'tapAt': 1.0, 'cardAt': 0.2, 'tag': L('AFTER', 'ПОСЛЕ'),
     'l1': L('0 meters', '0 метров'), 'hi2': True},
])
E['a2-auto'] = ep('a2-auto', [
    {'type': 'title', 'd': 5, 'talk': 1, 'mood': 'night', 'bright': True, 'screen': 'auto',
     'l1': L('Lights still on', 'Подсветка горит'), 'l2': L('at night?', 'всю ночь?')},
    {'type': 'sched', 'd': 10, 'talk': 1, 'mood': 'night', 'pro': True, 'act': 'off', 'from': '22:59', 'clock': '23:00',
     'clockAt': L('@eleven|5', '@двадцать|5'), 'tag': L('AUTOMATION', 'АВТОМАТИЗАЦИЯ'),
     'l1': L('Set it once —', 'Настрой раз —'), 'l2': L('off at 23:00', 'гаснет в 23:00'), 'hi2': True},
])
E['p1-profile'] = ep('p1-profile', [
    {'type': 'title', 'd': 4, 'talk': 1, 'screen': 'home',
     'l1': L('Gaming', 'Вечер'), 'l2': L('night?', 'игр?')},
    {'type': 'profile', 'd': 9, 'talk': 1, 'tapAt': L('@tap|1.8', '@касание|1.8'), 'tag': L('PROFILES', 'ПРОФИЛИ'),
     'l1': L('One tap —', 'Одно касание —'), 'l2': L('all apps open', 'всё открыто'), 'hi2': True},
])
E['l1-launch'] = ep('l1-launch', [
    {'type': 'title', 'd': 5, 'talk': 1, 'screen': 'apps',
     'l1': L('Need an app', 'Нужна программа'), 'l2': L('on your PC?', 'на ПК?')},
    {'type': 'launch', 'd': 8, 'talk': 1, 'row': 1, 'app': L('Music', 'Музыка'), 'kind': 'music',
     'tapAt': L('@one|2', '@одно|2'), 'tag': L('APPS', 'ПРОГРАММЫ'),
     'l1': L('Open it', 'Запусти'), 'l2': L('from your phone', 'с телефона'), 'hi2': True},
])
for k, v in E.items():
    with open(os.path.join(D, f'{k}.json'), 'w') as f: json.dump(v, f, ensure_ascii=False, indent=1)
print(len(E), 'episodes')
