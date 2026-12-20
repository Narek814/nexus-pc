# Week 8: q2 quiz "what can your phone do" (all three), a3 warm lights at 07:00 (Pro), w3 school night: shut down
# at 22:00 (Pro), p3 party colours (Pro), m3 a friend asks how (free), s6 sleep or shut down (free).
# Voice lines in say.py (one phrase per speaking scene).
# python3 -B episodes/w08/make.py -> episodes/w08/*.json (run from marketing/reels). Times as in w02 ("@word|beats").
import json, os, sys

D = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, D)
from say import SAY, END

def L(en, ru): return {'en': en, 'ru': ru}
def ep(id, scenes):
    en, ru = SAY[id]
    talk = [s for s in scenes if s.get('talk')]
    assert len(talk) == len(en) == len(ru), id
    for k, s in enumerate(talk):
        del s['talk']; s['say'] = L(en[k], ru[k])
    return {'id': f'w08-{id}', 'series': 'scenario', 'scenes': scenes + [{'type': 'end', 'd': 8, 'say': END}]}

AUTO = L('AUTOMATION', 'АВТОМАТИЗАЦИЯ')
E = {}
E['q2-quiz'] = ep('q2-quiz', [
    {'type': 'title', 'd': 5, 'talk': 1, 'screen': 'home',
     'l1': L('What can your phone', 'Что телефон умеет'), 'l2': L('do with your PC?', 'с твоим ПК?'), 'hi2': True},
    {'type': 'quiz', 'd': 8, 'talk': 1, 'l1': L('Your guess?', 'Твой вариант?'),
     'choices': L(['Sleep timer', 'RGB lights', 'Typing'], ['Таймер сна', 'Подсветка', 'Печать']),
     'at': L(['@sleep|0.8', '@lights|2.2', '@typing|3.4'], ['@таймер|0.8', '@подсветку|2.2', '@печатать|3.4'])},
    {'type': 'title', 'd': 5, 'talk': 1, 'tag': L('ANSWER', 'ОТВЕТ'), 'screen': 'home',
     'l1': L('All three —', 'Всё это —'), 'l2': L('Nexus PC', 'Nexus PC'), 'hi2': True},
])
E['a3-morning'] = ep('a3-morning', [
    {'type': 'title', 'd': 5, 'talk': 1, 'screen': 'auto',
     'l1': L('Wake up', 'Проснуться'), 'l2': L('with your room?', 'вместе с комнатой?')},
    {'type': 'sched', 'd': 8, 'talk': 1, 'pro': True, 'unlit': True, 'from': '06:59', 'clock': '07:00', 'hex': '#FF9A3C',
     'clockAt': L('@seven|2.5', '@семь|2.5'), 'tag': AUTO,
     'l1': L('07:00 —', '07:00 —'), 'l2': L('warm light', 'тёплый свет'), 'hi2': True},
    {'type': 'title', 'd': 5, 'talk': 1, 'screen': 'auto',
     'l1': L('Every morning', 'Каждое утро'), 'l2': L('on its own', 'само'), 'hi2': True},
])
E['w3-school'] = ep('w3-school', [
    {'type': 'title', 'd': 6, 'talk': 1, 'mood': 'night', 'game': True, 'screen': 'auto',
     'l1': L('School night —', 'Завтра в школу,'), 'l2': L('PC still on?', 'а ПК включён?')},
    {'type': 'sched', 'd': 8, 'talk': 1, 'mood': 'night', 'pro': True, 'act': 'shut', 'from': '21:59', 'clock': '22:00',
     'clockAt': L('@ten|2.5', '@десять|2.5'), 'tag': AUTO,
     'l1': L('22:00 —', '22:00 —'), 'l2': L('PC shuts down', 'ПК выключается'), 'hi2': True},
    {'type': 'title', 'd': 4, 'talk': 1, 'mood': 'night', 'asleep': True, 'screen': 'auto',
     'l1': L('Set it', 'Настрой'), 'l2': L('once', 'один раз'), 'hi2': True},
])
E['p3-party'] = ep('p3-party', [
    {'type': 'title', 'd': 4, 'talk': 1, 'screen': 'rgb',
     'l1': L('Friends', 'Друзья'), 'l2': L('coming over?', 'в гостях?')},
    {'type': 'rgb', 'd': 9, 'talk': 1, 'pro': True, 'tag': L('RGB', 'ПОДСВЕТКА'),
     'colors': [{'at': 0.6, 'hex': '#FF4D9A'}, {'at': 1.6, 'hex': '#00DCFF'}, {'at': 2.6, 'hex': '#9B5CFF'},
                {'at': 3.6, 'hex': '#3CE07A'}, {'at': 4.6, 'hex': '#FF9A3C'}, {'at': 5.6, 'hex': '#FF4D9A'}],
     'l1': L('Any color —', 'Любой цвет —'), 'l2': L('from your phone', 'с телефона'), 'hi2': True},
    {'type': 'title', 'd': 4, 'talk': 1, 'screen': 'rgb',
     'l1': L("The party's", 'Вечеринка'), 'l2': L('ready', 'готова'), 'hi2': True},
])
E['m3-friend'] = ep('m3-friend', [
    {'type': 'title', 'd': 6, 'talk': 1, 'bubble': 'comment', 'movie': True, 'screen': 'home',
     'l1': L('How do you turn it off', 'Как ты выключаешь ПК'), 'l2': L('from the couch?', 'с дивана?')},
    {'type': 'power', 'd': 6, 'talk': 1, 'movie': 'cont', 'tapAt': 1.2, 'cardAt': 0.2, 'tag': L('SHUT DOWN', 'ВЫКЛЮЧЕНИЕ'),
     'l1': L('From my phone.', 'С телефона.'), 'l2': L('One tap.', 'Одно касание.'), 'hi2': True},
    {'type': 'title', 'd': 4, 'talk': 1, 'screen': 'home', 'tag': L('FREE', 'БЕСПЛАТНО'),
     'l1': L("And it's", 'И это'), 'l2': L('free', 'бесплатно'), 'hi2': True},
])
E['s6-which'] = ep('s6-which', [
    {'type': 'title', 'd': 4, 'talk': 1, 'screen': 'home',
     'l1': L('Sleep', 'Сон'), 'l2': L('or shut down?', 'или выключение?')},
    {'type': 'sleep', 'd': 6, 'talk': 1, 'tapAt': 1.2, 'cardAt': 0.2, 'tag': L('SLEEP', 'СОН'),
     'l1': L('Sleep —', 'Сон —'), 'l2': L('a short break', 'на перерыв'), 'hi2': True},
    {'type': 'power', 'd': 9, 'talk': 1, 'mood': 'night', 'tapAt': 1.2, 'cardAt': 0.2, 'tag': L('SHUT DOWN', 'ВЫКЛЮЧЕНИЕ'),
     'l1': L('Shut down —', 'Выключение —'), 'l2': L('for the night', 'на ночь'), 'hi2': True},
])
for k, v in E.items():
    with open(os.path.join(D, f'{k}.json'), 'w') as f: json.dump(v, f, ensure_ascii=False, indent=1)
print(len(E), 'episodes')
