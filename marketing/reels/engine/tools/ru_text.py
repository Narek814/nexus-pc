# Russian screens: repaint the English labels of the recording with the app's own Russian strings
# (ios/NexusPC/Siri/Localizable.xcstrings). Used by prep_stills.py: russian(name, image) -> image.
# Boxes are in 592x1280 still pixels (ScreenRecording_12-17-2026, found with OCR, checked by eye).
# A label is erased by filling each column between the pixels just above and below it (keeps flat
# backgrounds and horizontal gradients), then redrawn in Inter at the size measured from the English ink.
from PIL import Image, ImageDraw, ImageFont
import numpy as np
import os

FONTS = os.path.join(os.path.dirname(__file__), '..', 'fonts')
def F(w, s):
    p = f'{FONTS}/ui-{w}.ttf'
    return ImageFont.truetype(p if os.path.exists(p) else f'{FONTS}/ui-{w}.otf', max(6, round(s)))

def _arr(im): return np.asarray(im.convert('RGB')).astype(int)

def erase(im, box, pad=3):
    """Fill box column by column between the rows just outside it."""
    x0, y0, x1, y1 = box
    a = _arr(im)
    ya, yb = max(0, y0 - pad - 1), min(im.height - 1, y1 + pad + 1)
    top, bot = a[ya, x0 - 1:x1 + 2], a[yb, x0 - 1:x1 + 2]
    h = yb - ya
    t = (np.arange(h + 1) / max(1, h))[:, None, None]
    fill = (top[None] * (1 - t) + bot[None] * t).astype(np.uint8)
    im.paste(Image.fromarray(fill), (x0 - 1, ya))

def ink(im, box, thr=70):
    """Ink bbox and colour of the text inside box (background = mean of its top and bottom rows)."""
    x0, y0, x1, y1 = box
    a = _arr(im)[y0:y1 + 1, x0:x1 + 1]
    bg = (a[0] + a[-1]) / 2
    d = np.abs(a - bg[None]).sum(2)
    m = d > thr
    ys, xs = np.where(m)
    if not len(ys): return None
    sel = d >= np.percentile(d[m], 80)
    col = tuple(int(v) for v in a[sel].mean(0))
    return (x0 + xs.min(), y0 + ys.min(), x0 + xs.max(), y0 + ys.max()), col

def fit(en, h, w):
    """Font size at which the English string's ink is h pixels tall."""
    s0 = 40.0
    l, t, r, b = F(w, s0).getbbox(en, anchor='ls')
    return s0 * h / max(1, (b - t)), b

def _icon(im, rng, y0, y1, thr=40):
    """An icon cut out with a soft mask (ink against the column background), to move along a gradient."""
    crop = im.crop((rng[0], y0, rng[1] + 1, y1 + 1))
    a = _arr(crop)
    bg = (a[0][None] + a[-1][None]) / 2
    m = np.clip((np.abs(a - bg).sum(2) - thr) / 120, 0, 1)
    return crop, Image.fromarray((m * 255).astype(np.uint8))

def label(im, box, en, ru, w=600, align='l', maxw=None, color=None, size=None, cx=None, head=None, tail=None):
    """Replace one line. head/tail: (x0, x1) of an icon/chevron inside box, carried before/after the new text."""
    found = ink(im, box)
    if found is None: raise ValueError(f'no ink for {en!r} in {box}')
    (ix0, iy0, ix1, iy1), _ = found
    lo = head[1] + 1 if head else box[0]
    hi = tail[0] - 1 if tail else box[2]
    (tx0, ty0, tx1, ty1), tcol = ink(im, (lo, box[1], hi, box[3]))
    s = size or fit(en, ty1 - ty0 + 1, w)[0]
    f = F(w, s)
    base = ty1 - f.getbbox(en, anchor='ls')[3]
    hgap = tx0 - head[1] - 1 if head else 0
    tgap = tail[0] - tx1 - 1 if tail else 0
    hi_icon = _icon(im, head, box[1], box[3]) if head else None
    ta_icon = _icon(im, tail, box[1], box[3]) if tail else None
    if maxw:
        while f.getlength(ru) > maxw and s > 6: s *= 0.97; f = F(w, s)
    tw = f.getlength(ru)
    hw = (head[1] - head[0] + 1 + hgap) if head else 0
    group = tw + hw + ((tail[1] - tail[0] + 1 + tgap) if tail else 0)
    erase(im, (ix0, iy0, ix1, iy1))
    if align == 'l': x = ix0
    elif align == 'r': x = ix1 + 1 - group
    else: x = (cx if cx is not None else (ix0 + ix1) / 2) - group / 2
    if head: im.paste(hi_icon[0], (round(x), box[1]), hi_icon[1])
    ImageDraw.Draw(im).text((x + hw, base), ru, font=f, fill=color or tcol, anchor='ls')
    if tail: im.paste(ta_icon[0], (round(x + hw + tw + tgap), box[1]), ta_icon[1])
    return s

def wrap(text, f, maxw):
    lines = []
    for para in text.split('\n'):
        cur = ''
        for word in para.split(' '):
            t = (cur + ' ' + word).strip()
            if f.getlength(t) <= maxw or not cur: cur = t
            else: lines.append(cur); cur = word
        lines.append(cur)
    return lines

def block(im, box, first, en_first, ru, w=400, maxw=None, room=None, align='l', pitch=None, color=None, pgap=None):
    """Replace a paragraph (or several, split by \n\n) that fills box; first = box of its first English line.
    room: lowest y the new text may reach."""
    x0, y0, x1, y1 = box
    found = ink(im, first)
    (ix0, iy0, ix1, iy1), col = found
    s, _ = fit(en_first, iy1 - iy0 + 1, w)
    erase(im, box)
    maxw = maxw or (x1 - x0)
    room = room or y1
    p = pitch or s * 1.32
    paras = ru.split('\n\n')
    while True:
        f = F(w, s)
        lines = [wrap(t, f, maxw) for t in paras]
        asc = -f.getbbox('Ag', anchor='ls')[1]
        total = asc + (sum(len(L) for L in lines) - 1) * p + (len(paras) - 1) * (pgap or p * 0.6) + f.getbbox('g', anchor='ls')[3]
        if y0 + total <= room or s < 8: break
        s *= 0.96; p *= 0.96
    d = ImageDraw.Draw(im)
    y = iy0 + asc
    for L in lines:
        for line in L:
            xx = x0 if align == 'l' else (x0 + x1) / 2
            d.text((xx, y), line, font=f, fill=color or col, anchor='ls' if align == 'l' else 'ms')
            y += p
        y += (pgap or p * 0.6) - 0
    return s

def pill(im, box, text, w=600, size=23, color=(255, 255, 255), fill=None, right=None, padx=22):
    """Redraw a glass pill button around new text (grows to the left when right is given)."""
    x0, y0, x1, y1 = box
    a = _arr(im)
    f = F(w, size)
    bw = max(x1 - x0, f.getlength(text) + 2 * padx)
    nx1 = right if right is not None else x1
    nx0 = nx1 - bw if right is not None else x0
    fill = fill or tuple(int(v) for v in a[(y0 + y1) // 2, x1 - 10])
    outside = tuple(int(v) for v in a[(y0 + y1) // 2, int(min(x0, nx0)) - 8])
    d = ImageDraw.Draw(im)
    d.rectangle((min(x0, nx0) - 3, y0 - 2, max(x1, nx1) + 2, y1 + 2), fill=outside)
    d.rounded_rectangle((nx0, y0, nx1, y1), (y1 - y0) // 2, fill=fill)
    d.text(((nx0 + nx1) / 2, (y0 + y1) / 2 + 1), text, font=f, fill=color, anchor='mm')

TABS = [((72, 1210, 124, 1237), 'Home', 'Главная'), ((158, 1212, 220, 1236), 'Control', 'Управление'),
        ((265, 1212, 293, 1235), 'PC', 'ПК'), ((337, 1212, 438, 1236), 'Automations', 'Автоматизации'),
        ((471, 1210, 517, 1237), 'More', 'Ещё')]
TABW = [96, 92, 80, 100, 80]

def tabbar(im):
    for (box, en, ru), mw in zip(TABS, TABW):
        label(im, box, en, ru, w=600, align='c', maxw=mw)

def keyboard_ru(im):
    """The iOS keyboard with the Russian layout: three letter rows redrawn, other keys kept."""
    a = _arr(im)
    key = tuple(int(v) for v in a[896, 625 - 592 + 8]) if False else tuple(int(v) for v in a[870, 40])
    bgc = tuple(int(v) for v in a[935, 296])
    shift = im.crop((14, 1022, 76, 1092)); back = im.crop((516, 1022, 578, 1092))
    d = ImageDraw.Draw(im)
    d.rectangle((6, 852, 586, 1094), fill=bgc)
    rows = ['йцукенгшщзх', 'фывапролджэ', 'ячсмитьбю']
    pitch = 580 / 11
    f = F(400, 33)
    for r, (letters, yc) in enumerate(zip(rows, (896, 978, 1058))):
        n = len(letters)
        if r < 2: xs = [6 + pitch * i for i in range(n)]
        else: xs = [80 + 48.4 * i for i in range(n)]
        kw = pitch if r < 2 else 48.4
        for x, ch in zip(xs, letters):
            d.rounded_rectangle((x + 3, yc - 36, x + kw - 3, yc + 36), 12, fill=key)
            d.text((x + kw / 2, yc + 1), ch, font=f, fill=(255, 255, 255), anchor='mm')
    im.paste(shift, (14, 1022)); im.paste(back, (516, 1022))

def russian(name, im):
    L = lambda *a, **k: label(im, *a, **k)
    B = lambda *a, **k: block(im, *a, **k)
    if name == 'home':
        L((445, 309, 524, 334), 'PC Ready', 'ПК готов')
        L((56, 356, 480, 381), 'Up 4 hrs, 25 min · Microsoft Windows 10.0.26300', 'Работает 4 ч 25 мин · Microsoft Windows 10.0.26300', w=500, maxw=490)
        L((100, 507, 222, 533), 'Shut Down', 'Выключить', align='c', cx=160, maxw=230)
        L((390, 508, 476, 533), 'Restart', 'Перезагрузить', align='c', cx=432, maxw=230)
        L((125, 642, 195, 672), 'Sleep', 'Сон', align='c', cx=160)
        L((402, 644, 465, 670), 'Lock', 'Заблокировать', align='c', cx=432, maxw=230)
        L((28, 751, 126, 774), 'PROFILES', 'ПРОФИЛИ')
        L((498, 749, 567, 776), 'See All', 'Все', align='r')
        L((47, 872, 134, 907), 'Gaming', 'Игры', w=700)
        L((304, 875, 416, 905), 'Developer', 'Разработка', w=700, maxw=200)
        L((45, 910, 112, 939), '0 apps', '0 прил.', w=500)
        L((301, 910, 368, 939), '0 apps', '0 прил.', w=500)
        tabbar(im)
    elif name == 'control':
        L((22, 186, 192, 234), 'Control', 'Управление', w=700)
        L((106, 323, 186, 352), 'Screen', 'Экран', w=500)
        L((107, 460, 213, 488), 'Touchpad', 'Тачпад', w=500)
        L((107, 596, 209, 625), 'Keyboard', 'Клавиатура', w=500)
        tabbar(im)
    elif name == 'pc':
        L((17, 181, 95, 234), 'PC', 'ПК', w=700)
        L((107, 324, 226, 352), 'PC Monitor', 'Мониторинг', w=500)
        L((106, 457, 245, 491), 'RGB Lighting', 'Подсветка', w=500)
        L((106, 595, 163, 625), 'Files', 'Файлы', w=500)
        tabbar(im)
    elif name == 'touchpad':
        L((233, 105, 361, 141), 'Touchpad', 'Тачпад', align='c', cx=296)
        for box, en, ru in [((100, 499, 492, 524), 'One finger moves the cursor, tap to click', 'Один палец — курсор, касание — клик'),
                            ((100, 521, 492, 547), 'Two fingers scroll, two-finger tap to right-click', 'Два пальца — прокрутка, касание двумя — правый клик'),
                            ((100, 544, 492, 568), 'Hold and move to drag', 'Удержать и вести — перетаскивание')]:
            L(box, en, ru, w=400, align='c', cx=296, maxw=500, color=(110, 110, 122))
        L((120, 870, 195, 898), 'Left', 'Левая', align='c', cx=157)
        L((395, 871, 478, 898), 'Right', 'Правая', align='c', cx=437)
        L((490, 1095, 553, 1120), 'Natural', 'Естеств.', align='c', cx=521, maxw=70)
        tabbar(im)
    elif name == 'keyboard':
        L((234, 105, 360, 141), 'Keyboard', 'Клавиатура', align='c', cx=296)
        L((28, 200, 560, 226), 'Everything you type is sent to the PC right away.', 'Всё, что вы печатаете, сразу отправляется на ПК.', w=400, maxw=530)
        L((200, 278, 394, 308), 'Hide Keyboard', 'Скрыть клавиатуру', align='c', cx=296, head=(202, 229), maxw=320)
        keyboard_ru(im)
    elif name == 'monitor':
        L((225, 104, 368, 139), 'PC Monitor', 'Мониторинг', align='c', cx=296)
        L((28, 414, 119, 437), 'HISTORY', 'ИСТОРИЯ')
        L((100, 502, 174, 528), '10 min', '10 мин', align='c', cx=137)
        L((280, 504, 314, 527), '1 h', '1 ч', align='c', cx=297)
        L((430, 501, 486, 529), '24 h', '24 ч', align='c', cx=458)
        L((28, 885, 153, 908), 'PROCESSOR', 'ПРОЦЕССОР')
        L((53, 963, 166, 990), 'Processor', 'Процессор', w=700)
        L((51, 997, 118, 1027), 'Usage', 'Загрузка', w=400)
        L((53, 1032, 170, 1057), 'Temperature', 'Температура', w=400)
        L((53, 1064, 169, 1090), 'Clock Speed', 'Частота', w=400)
        L((436, 1064, 541, 1090), '3.671 MHz', '3 671 МГц', w=400, align='r')
        L((53, 1097, 133, 1123), 'Threads', 'Потоки', w=400)
        tabbar(im)
    elif name == 'rgb':
        L((212, 103, 380, 142), 'RGB Lighting', 'Подсветка', align='c', cx=296)
        L((29, 206, 226, 228), 'COLOR AND EFFECT', 'ЦВЕТ И ЭФФЕКТ')
        L((73, 292, 200, 322), 'All devices', 'Все устройства', w=500, tail=(187, 198))
        L((51, 360, 109, 389), 'Color', 'Цвет', w=400)
        L((54, 416, 211, 441), 'Brightness: 100%', 'Яркость: 100%', w=400)
        L((73, 524, 201, 552), 'Solid Color', 'Ровный цвет', w=500, tail=(189, 199))
        B((56, 584, 534, 629), (55, 584, 465, 606), 'Brightness applies to the solid color. Device effects',
          'Яркость применяется к ровному цвету. Эффекты устройств (Breathing, Rainbow…) работают только на тех устройствах, где они есть.', w=400, maxw=476, pitch=20.5, room=645)
        L((246, 679, 348, 713), 'Apply', 'Применить', align='c', cx=296, head=(250, 270), maxw=300)
        L((54, 773, 186, 797), 'Save as Profile', 'Сохранить как профиль', w=500)
        L((28, 876, 228, 901), 'LIGHTING PROFILES', 'ПРОФИЛИ ПОДСВЕТКИ')
        B((55, 953, 500, 1040), (55, 953, 482, 976), 'No profiles yet. Set up a color and tap Save as Profile.',
          'Профилей пока нет. Настройте цвет и нажмите «Сохранить как профиль».\n\nУдерживайте профиль, чтобы изменить или удалить. Профиль, связанный с профилем программ, включается вместе с ним.',
          w=400, maxw=480, pitch=20, pgap=14, room=1050)
        tabbar(im)
    elif name == 'files':
        L((263, 102, 332, 141), 'Files', 'Файлы', align='c', cx=296)
        L((29, 206, 152, 229), 'SEND TO PC', 'ОТПРАВИТЬ НА ПК')
        L((60, 300, 288, 329), 'Photos and Videos', 'Фото и видео', w=500, align='c', cx=173, head=(62, 89))
        L((379, 300, 466, 329), 'Files', 'Файлы', w=500, align='c', cx=422, head=(381, 404))
        B((55, 366, 530, 476), (55, 366, 522, 388), 'Files go to Downloads\\Nexus PC on the PC. iPhone photos',
          'Файлы попадут в «Загрузки\\Nexus PC» на ПК. Фото и видео iPhone преобразуются в форматы, которые открываются в Windows. Если связь оборвётся, повторная отправка того же файла продолжится с места обрыва. Держите приложение открытым до конца передачи.',
          w=400, maxw=476, pitch=21.8, room=480)
        L((29, 534, 146, 557), 'CLIPBOARD', 'БУФЕР ОБМЕНА')
        L((102, 619, 158, 650), 'Paste', 'Вставить', w=500, color=(108, 104, 126))
        B((55, 678, 531, 723), (55, 678, 531, 700), 'Pastes text from the iPhone clipboard into the PC clipboard;',
          'Вставляет текст из буфера iPhone в буфер ПК — дальше Ctrl+V на ПК.', w=400, maxw=476, pitch=21.5)
        L((190, 769, 405, 800), 'Get PC Clipboard', 'Взять из буфера ПК', w=600, align='c', cx=297, head=(192, 215), maxw=420)
        B((55, 846, 514, 915), (55, 846, 492, 871), 'Only when you tap: there is no automatic sync. The PC',
          'Только по нажатию: автоматической синхронизации нет. ПК показывает уведомление, когда телефон читает или меняет его буфер.',
          w=400, maxw=476, pitch=22.5, room=918)
        tabbar(im)
    elif name in ('autos', 'autos_menu'):
        if name == 'autos':
            L((216, 105, 378, 139), 'Automations', 'Автоматизации', align='c', cx=296)
        L((105, 226, 188, 258), 'History', 'История', w=500)
        if name == 'autos':
            B((55, 382, 514, 431), (55, 382, 514, 404), 'No automations yet. Tap + for ready-made templates:',
              'Автоматизаций пока нет. Нажмите «+» — там есть готовые шаблоны: «Ночь», «Перегрев видеокарты», «При входе в Windows».',
              w=400, maxw=470, pitch=21, room=450)
            B((27, 479, 560, 548), (27, 479, 511, 503), 'The PC runs automations itself, even when your phone is off.',
              'Автоматизации выполняет сам ПК, даже когда телефон выключен. Расписание — по времени ПК; если ПК в это время спит или выключен, правило пропускается.',
              w=400, maxw=530, pitch=22.5, room=575)
        else:
            for box, en, ru in [((232, 115, 297, 147), 'Blank', 'Пустая'),
                                ((233, 203, 390, 233), 'Night Template', 'Шаблон «Ночь»'),
                                ((233, 255, 504, 287), 'GPU Overheating Template', 'Шаблон «Перегрев видеокарты»'),
                                ((233, 308, 505, 341), 'CPU Overheating Template', 'Шаблон «Перегрев процессора»'),
                                ((233, 363, 526, 392), 'At Windows Sign-In Template', 'Шаблон «При входе в Windows»')]:
                L(box, en, ru, w=400, maxw=318)
        tabbar(im)
    elif name == 'auto':
        pill(im, (25, 113, 153, 178), 'Отмена', color=(0, 220, 255), w=600, size=23)
        L((192, 129, 400, 163), 'New Automation', 'Новая автоматизация', align='c', cx=290, maxw=236)
        pill(im, (462, 113, 566, 178), 'Сохранить', color=(118, 117, 122), w=600, size=21, right=566)
        L((49, 223, 119, 255), 'Name', 'Название', w=400)
        L((50, 302, 89, 332), 'On', 'Включена', w=400)
        L((49, 393, 122, 427), 'When', 'Когда', w=600)
        L((48, 462, 117, 494), 'Event', 'Событие', w=400)
        L((388, 462, 540, 493), 'On Schedule', 'По расписанию', w=400, align='r', tail=(525, 535))
        L((49, 549, 110, 582), 'Time', 'Время', w=400)
        for (x0, x1), ru, en in zip([(67, 104), (140, 172), (209, 245), (281, 312), (354, 381), (423, 453), (491, 524)],
                                    ['Пн', 'Вт', 'Ср', 'Чт', 'Пт', 'Сб', 'Вс'], ['Mo', 'Tu', 'We', 'Th', 'Fr', 'Sa', 'Su']):
            L((x0, 648, x1, 672), en, ru, align='c', cx=(x0 + x1) / 2)
        L((51, 783, 270, 813), 'Only at Certain Times', 'Только в определённое время', w=400, maxw=370)
        L((51, 847, 530, 875), 'For example, overheating at night: from 22:00 to 07:00.', 'Например, перегрев ночью: с 22:00 до 07:00.', w=400)
        L((51, 896, 275, 926), 'What to Do (in Order)', 'Что сделать (по порядку)', w=600)
        L((49, 964, 133, 991), 'Lock PC', 'Заблокировать ПК', w=600)
        L((50, 1040, 167, 1069), 'Add Action', 'Добавить действие', w=400)
        B((51, 1104, 538, 1152), (52, 1104, 537, 1127), 'Swipe left to delete a step. Apps and profiles come from',
          'Смахните влево, чтобы удалить шаг. Программы и профили — из списка ПК; для них нужен вход в Windows.',
          w=400, maxw=486, pitch=22.5, room=1180)
    return im
