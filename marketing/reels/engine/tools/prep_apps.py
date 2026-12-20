# The Apps screen (Home → Apps → See All), EN and RU, from the owner's screenshot of 2026-12-19.
#   1. put the screenshot at assets/stills/apps_raw.png (git-ignored: it lists real installed programs and brands)
#   2. python3 tools/prep_apps.py -> assets/screens/apps.png and assets/screens/ru/apps.png (committed)
# Every program name is replaced by a neutral one (no brands), the "Started: …" banner is removed (the reel
# draws it on the tap), the RU screen gets the Russian tab bar from ru/home.png. Rows: 70 px tall, 82.2 px apart.
from PIL import Image, ImageDraw, ImageFont
import os

D = os.path.join(os.path.dirname(__file__), '..', 'assets')
FONTS = os.path.join(os.path.dirname(__file__), '..', 'fonts')
NAMES = {
    'en': ['Browser', 'Music', 'Photo Editor', 'Video Editor', 'Notes', 'Mail', 'Calendar', 'Calculator', 'Maps', 'Camera', 'Files', 'Settings'],
    'ru': ['Браузер', 'Музыка', 'Фоторедактор', 'Видеоредактор', 'Заметки', 'Почта', 'Календарь', 'Калькулятор', 'Карты', 'Камера', 'Файлы', 'Настройки'],
}
ROW0, PITCH, RH = 200, 82.2, 70
ROW_BG, BG = (22, 22, 29), (7, 7, 11)

def make(lang):
    im = Image.open(f'{D}/stills/apps_raw.png').convert('RGB').resize((592, 1280), Image.LANCZOS)
    d = ImageDraw.Draw(im)
    d.rounded_rectangle((192, 96, 400, 158), 30, fill=BG)                 # "Started: explorer" banner
    f = ImageFont.truetype(f'{FONTS}/ui-400.otf', 21)
    for k, name in enumerate(NAMES[lang]):
        top = round(ROW0 + k * PITCH)
        if top > 1150: break
        d.rectangle((84, top + 14, 505, min(top + RH - 12, 1149)), fill=ROW_BG)
        if top + 41 < 1150: d.text((89, top + 41), name, font=f, fill=(232, 232, 238), anchor='ls')
    if lang == 'ru':                                                     # Russian tab bar (Home selected, as here)
        home = Image.open(f'{D}/screens/ru/home.png').convert('RGB')
        bar = home.crop((0, 1150, 592, 1256))
        m = Image.new('L', bar.size, 0); ImageDraw.Draw(m).rounded_rectangle((32, 4, 560, 100), 50, fill=255)
        im.paste(bar, (0, 1150), m)
    d = ImageDraw.Draw(im); d.ellipse((174, 28, 206, 60), fill=(0, 0, 0))  # island, as on the other screens
    out = f'{D}/screens' + ('' if lang == 'en' else '/ru')
    im.save(f'{out}/apps.png')
    return im

if __name__ == '__main__':
    a, b = make('en'), make('ru')
    sheet = Image.new('RGB', (592 * 2, 1280)); sheet.paste(a, (0, 0)); sheet.paste(b, (592, 0))
    os.makedirs(f'{D}/../docs/ref', exist_ok=True); sheet.save(f'{D}/../docs/ref/apps_check.png')
    print('apps.png EN/RU')
