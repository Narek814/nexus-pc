# Build privacy-safe screen stills (592x1280) from the owner's screen recording.
#   1. put the recording at assets/rec/screen.mp4 (git-ignored: it shows the real PC name, apps, files)
#   2. python3 tools/prep_stills.py  -> assets/stills/ (raw frames, git-ignored) + assets/screens/ (masked, committed)
# Masks: PC name -> GAMING-PC, apps list removed, device/file/GPU lists removed, tab bars rebuilt from clean
# frames, the red recording dot in the Dynamic Island painted out. Check docs/ref/screens_check.png by eye.
# Timestamps below are for ScreenRecording_12-17-2026 (EN UI); a new recording needs new times and boxes.
from PIL import Image, ImageDraw, ImageFont
import os, shutil, subprocess
D = os.path.join(os.path.dirname(__file__), '..', 'assets')
TIMES = ['0.0', '7.0', '8.0', '10.2', '12.8', '14.3', '22.3', '29.3', '39.6', '42.2']
os.makedirs(f'{D}/stills', exist_ok=True)
for t in TIMES:
    if not os.path.exists(f'{D}/stills/s_{t}.png'):
        subprocess.run(['ffmpeg', '-v', 'error', '-y', '-ss', t, '-i', f'{D}/rec/screen.mp4', '-frames:v', '1', f'{D}/stills/s_{t}.png'], check=True)
ICON = os.path.join(os.path.dirname(__file__), '..', '..', '..', '..', 'ios', 'NexusPC', 'Assets.xcassets', 'AppIcon.appiconset', 'AppIcon.png')
shutil.copyfile(ICON, f'{D}/icon.png')
S = lambda t: Image.open(f'{D}/stills/s_{t}.png').convert('RGB')
BG = (9, 8, 12)
BAR = (0, 1150, 592, 1256)  # bar strip (full width) incl. margins
F = lambda w, s: ImageFont.truetype(f'{D}/../fonts/ui-{w}.ttf', s)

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

out = {}
# home: rename PC, drop apps list
im = S('0.0'); d = ImageDraw.Draw(im)
d.rectangle((20, 178, 300, 240), fill=BG); d.text((24, 230), 'GAMING-PC', font=F(700, 50), fill=(255, 255, 255), anchor='ls')
cb = im.getpixel((300, 322)); d.rectangle((104, 302, 300, 342), fill=cb)
d.text((109, 330), 'GAMING-PC', font=F(600, 27), fill=(255, 255, 255), anchor='ls')
clean_below(im, 990, HOMEBAR()); out['home'] = im
im = S('7.0'); out['touchpad'] = im
im = S('10.2'); out['keyboard'] = im
im = S('22.3'); clean_below(im, 1150, PCBAR()); out['monitor'] = im
im = S('12.8'); clean_below(im, 1080, PCBAR()); out['rgb'] = im
im = S('29.3'); clean_below(im, 955, PCBAR()); out['files'] = im
im = S('39.6'); out['auto'] = im
os.makedirs(f'{D}/screens', exist_ok=True)
for k, im in out.items():
    island(im); im.save(f'{D}/screens/{k}.png')
row = Image.new('RGB', (592 * len(out), 1280))
for i, im in enumerate(out.values()): row.paste(im, (592 * i, 0))
os.makedirs(f'{D}/../docs/ref', exist_ok=True)
row.resize((296 * len(out), 640)).save(f'{D}/../docs/ref/screens_check.png')
print('ok', list(out))
