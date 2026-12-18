# Build privacy-safe screen stills (592x1280) from the owner's screen recording, in English and Russian.
#   1. put the recording at assets/rec/screen.mp4 (git-ignored: it shows the real PC name, apps, files)
#   2. python3 tools/prep_stills.py  -> assets/stills/ (raw frames, git-ignored)
#                                       assets/screens/*.png (EN) and assets/screens/ru/*.png (RU), committed
# Masks: PC name -> GAMING-PC, apps list removed, device/file/GPU lists removed, tab bars rebuilt from clean
# frames, the red recording dot in the Dynamic Island painted out. Check docs/ref/screens_check*.png by eye.
# The recording has an English UI. Russian screens repaint every label with the app's own Russian strings
# (ios/NexusPC/Siri/Localizable.xcstrings), see ru_text.py. Three screens are not in the recording and are
# drawn from the app's code and strings: the Shut Down and Sleep confirmations (HomeView.powerChoices) and
# the editor opened by the Night template (AutomationDraft.night(): 23:30, lighting off, pause 30 min, sleep).
# Timestamps below are for ScreenRecording_12-17-2026 (EN UI); a new recording needs new times and boxes.
from PIL import Image, ImageDraw, ImageFont
import os, shutil, subprocess, sys
sys.path.insert(0, os.path.dirname(__file__))
from ru_text import russian, pill
D = os.path.join(os.path.dirname(__file__), '..', 'assets')
TIMES = ['0.0', '2.8', '7.0', '8.0', '10.2', '12.8', '14.3', '22.3', '29.3', '36.2', '37.8', '39.6', '42.2']
os.makedirs(f'{D}/stills', exist_ok=True)
for t in TIMES:
    if not os.path.exists(f'{D}/stills/s_{t}.png'):
        subprocess.run(['ffmpeg', '-v', 'error', '-y', '-ss', t, '-i', f'{D}/rec/screen.mp4', '-frames:v', '1', f'{D}/stills/s_{t}.png'], check=True)
ICON = os.path.join(os.path.dirname(__file__), '..', '..', '..', '..', 'ios', 'NexusPC', 'Assets.xcassets', 'AppIcon.appiconset', 'AppIcon.png')
shutil.copyfile(ICON, f'{D}/icon.png')
S = lambda t: Image.open(f'{D}/stills/s_{t}.png').convert('RGB')
BG = (9, 8, 12)
BAR = (0, 1150, 592, 1256)  # bar strip (full width) incl. margins
FONTS = os.path.join(os.path.dirname(__file__), '..', 'fonts')
def F(w, s):
    p = f'{FONTS}/ui-{w}.ttf'
    return ImageFont.truetype(p if os.path.exists(p) else f'{FONTS}/ui-{w}.otf', s)

def island(im):
    d = ImageDraw.Draw(im); d.ellipse((174, 28, 206, 60), fill=(0, 0, 0))

def bar_from(t, cells=()):
    b = S(t).crop(BAR)
    for (src, x0, x1) in cells:
        b.paste(S(src).crop((x0, BAR[1], x1, BAR[3])), (x0, 0))
    return b

def clean_below(im, y, bar):
    d = ImageDraw.Draw(im); d.rectangle((0, y, 592, 1280), fill=BG)
    if bar is not None:
        # paste only the rounded bar itself, background stays clean
        m = Image.new('L', bar.size, 0); ImageDraw.Draw(m).rounded_rectangle((32, 4, 560, 100), 50, fill=255)
        im.paste(bar, (0, BAR[1]), m)

PCBAR = lambda: bar_from('14.3')
CTLBAR = lambda: bar_from('8.0')
HOMEBAR = lambda: bar_from('42.2', [('0.0', 30, 152), ('14.3', 440, 562)])

# ---------------------------------------------------------------- English screens from the recording
base = {}
# home: rename PC, drop apps list
im = S('0.0'); d = ImageDraw.Draw(im)
d.rectangle((20, 178, 300, 240), fill=BG); d.text((24, 230), 'GAMING-PC', font=F(700, 50), fill=(255, 255, 255), anchor='ls')
cb = im.getpixel((300, 322)); d.rectangle((104, 302, 300, 342), fill=cb)
d.text((109, 330), 'GAMING-PC', font=F(600, 27), fill=(255, 255, 255), anchor='ls')
clean_below(im, 990, HOMEBAR()); base['home'] = im
base['control'] = S('2.8')
base['touchpad'] = S('7.0')
base['keyboard'] = S('10.2')
base['pc'] = S('14.3')
im = S('22.3'); clean_below(im, 1150, PCBAR()); base['monitor'] = im
im = S('12.8'); clean_below(im, 1080, PCBAR()); base['rgb'] = im
im = S('29.3'); clean_below(im, 955, PCBAR()); base['files'] = im
base['autos'] = S('36.2')
base['autos_menu'] = S('37.8')
base['auto'] = S('39.6')
for im in base.values(): island(im)

# ---------------------------------------------------------------- screens drawn from the app's code
SHEET = (44, 44, 47)          # action sheet panel (dark material)
TINT = (0, 220, 255)          # app tint (Cancel / Add Action / On Schedule)
RED = (255, 69, 58)

def sheet(home, title, rows):
    """iOS action sheet over the home screen: title, rows [(text, color)], then Cancel."""
    im = home.copy()
    dim = Image.new('RGB', im.size, (0, 0, 0)); im = Image.blend(im, dim, 0.45)
    d = ImageDraw.Draw(im)
    rh, th, gap, bottom = 86, 68, 12, 50
    cancel_top = 1280 - bottom - rh
    top = cancel_top - gap - th - rh * len(rows)
    d.rounded_rectangle((12, top, 580, cancel_top - gap), 22, fill=SHEET)
    d.text((296, top + th / 2 + 1), title, font=F(600, 20), fill=(152, 152, 160), anchor='mm')
    y = top + th
    for text, color in rows:
        d.line((12, y, 580, y), fill=(66, 66, 70), width=1)
        d.text((296, y + rh / 2 + 1), text, font=F(500, 30), fill=color, anchor='mm')
        y += rh
    d.rounded_rectangle((12, cancel_top, 580, cancel_top + rh), 22, fill=SHEET)
    d.text((296, cancel_top + rh / 2 + 1), CANCEL, font=F(600, 30), fill=TINT, anchor='mm')
    return im, top + th   # y of the first row

def night_editor(editor, T):
    """The New Automation sheet filled by the Night template: name, 23:30, lighting off, pause 30 min, sleep."""
    im = editor.copy(); d = ImageDraw.Draw(im)
    CARD, ROW_LINE, WHITE = (39, 38, 40), (53, 52, 54), (255, 255, 255)
    d.rectangle((54, 222, 400, 256), fill=CARD)                           # name placeholder -> name
    d.text((55, 248), T['name'], font=F(400, 21), fill=WHITE, anchor='ls')
    d.rounded_rectangle((444, 540, 537, 588), 24, fill=(58, 57, 60))       # time chip
    d.text((490, 565), '23:30', font=F(400, 21), fill=WHITE, anchor='mm')
    pill(im, (462, 113, 566, 178), T['save'], color=TINT, size=23 if T is T_EN else 21, fill=(58, 57, 60), right=566)  # Save turns on
    d = ImageDraw.Draw(im)
    # actions card: three steps and Add Action, the list runs on below the screen edge like a scrolled form
    d.rectangle((0, 930, 592, 1280), fill=(26, 25, 27))
    y0 = 940
    d.rounded_rectangle((24, y0, 568, 1310), 32, fill=CARD)
    rows = [(T['rgbOff'], None), (T['pause'], T['wait']), (T['sleep'], None)]
    y = y0
    for title, sub in rows:
        h = 116 if sub else 74
        d.text((55, y + 42), title, font=F(600, 19), fill=WHITE, anchor='ls')
        if sub:
            d.text((55, y + 92), sub, font=F(400, 21), fill=WHITE, anchor='ls')
            d.rounded_rectangle((398, y + 60, 538, y + 104), 22, fill=(58, 57, 60))
            d.line((468, y + 70, 468, y + 94), fill=(90, 89, 94), width=2)
            d.text((433, y + 82), '−', font=F(500, 30), fill=WHITE, anchor='mm')
            d.text((503, y + 82), '+', font=F(500, 30), fill=WHITE, anchor='mm')
        y += h
        d.line((55, y, 538, y), fill=ROW_LINE, width=1)
    d.text((55, y + 48), T['add'], font=F(400, 21), fill=TINT, anchor='ls')
    return im

T_EN = {'name': 'Night', 'save': 'Save', 'rgbOff': 'Turn Off Lighting', 'pause': 'Pause', 'wait': 'Wait 30 min',
        'sleep': 'Sleep', 'add': 'Add Action'}
T_RU = {'name': 'Ночь', 'save': 'Сохранить', 'rgbOff': 'Выключить подсветку', 'pause': 'Пауза', 'wait': 'Подождать 30 мин',
        'sleep': 'Сон', 'add': 'Добавить действие'}
POWER = {
    'en': dict(cancel='Cancel', shut=('Shut down GAMING-PC?', [('Shut Down Now', RED), ('In 10 Minutes', TINT), ('In 30 Minutes', TINT)]),
               sleep=('Put the PC to sleep?', [('Sleep', TINT)])),
    'ru': dict(cancel='Отмена', shut=('Выключить GAMING-PC?', [('Выключить сейчас', RED), ('Через 10 минут', TINT), ('Через 30 минут', TINT)]),
               sleep=('Перевести ПК в сон?', [('Сон', TINT)])),
}

def derived(scr, lang):
    global CANCEL
    P = POWER[lang]; CANCEL = P['cancel']
    scr['home_shut'], y = sheet(scr['home'], *P['shut'])
    scr['home_sleep'], y2 = sheet(scr['home'], *P['sleep'])
    scr['auto_night'] = night_editor(scr['auto'], T_EN if lang == 'en' else T_RU)
    return {'shut_rows': y, 'sleep_rows': y2}

if __name__ == '__main__':
    out = {'en': dict(base)}
    geo = derived(out['en'], 'en')
    if '--en-only' not in sys.argv:
        out['ru'] = {k: russian(k, im.copy()) for k, im in base.items()}
        # the + menu floats over the list: Russian list underneath, the menu panel on top
        m = Image.new('L', (592, 1280), 0); ImageDraw.Draw(m).rounded_rectangle((193, 88, 570, 414), 36, fill=255)
        bg = out['ru']['autos'].copy(); bg.paste(out['ru']['autos_menu'], (0, 0), m); out['ru']['autos_menu'] = bg
        derived(out['ru'], 'ru')
    for lang, scr in out.items():
        dst = f'{D}/screens' + ('' if lang == 'en' else f'/{lang}')
        os.makedirs(dst, exist_ok=True)
        for k, im in scr.items(): im.save(f'{dst}/{k}.png')
        keys = list(scr)
        row = Image.new('RGB', (296 * 7, 640 * ((len(keys) + 6) // 7)))
        for i, k in enumerate(keys): row.paste(scr[k].resize((296, 640)), (296 * (i % 7), 640 * (i // 7)))
        os.makedirs(f'{D}/../docs/ref', exist_ok=True)
        row.save(f'{D}/../docs/ref/screens_check_{lang}.png')
        print(lang, keys)
    print('sheet rows start at y', geo)
