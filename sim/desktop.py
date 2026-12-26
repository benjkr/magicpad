"""Draws desktop-dark.png and desktop-light.png, what is behind the windows in simulations: something with sharp edges, text and
colors, because glass and blur can only be seen in front of that. Only needed again to change them. Needs Pillow, and the fonts of Windows."""
import os
from PIL import Image, ImageDraw, ImageFilter, ImageFont

HERE = os.path.dirname(os.path.abspath(__file__))
WIDTH, HEIGHT = 1920, 1080
CODE = os.path.join(HERE, '..', 'Sources', 'MagicPadCore', 'SlideGesture.swift')

LOOKS = {
    'dark': dict(
        sky=[['#0b1d4a', '#123a7a', '#1d6fa5', '#2a8fb0'], ['#2b1a5e', '#5a2a86', '#a63d82', '#d9665f'],
             ['#160f35', '#3a1b56', '#7a2b55', '#c2563f']],
        window='#1d2025', side='#14161a', bar='#2a2e35', ink='#e6e8ec', soft='#8b919c', edge='#4a4f58',
        lines=['#e6e8ec', '#ff7ab2', '#6bdfff', '#a5e075']),
    'light': dict(
        sky=[['#8fd3f4', '#a6dcef', '#c3e8f0', '#e3f1e4'], ['#f7c9a9', '#f9b7a0', '#f59db0', '#c9a3e0'],
             ['#f6e0b5', '#f4c6a0', '#e7a5b5', '#a99be0']],
        window='#ffffff', side='#eef0f4', bar='#e4e7ec', ink='#22262d', soft='#7b828e', edge='#c2c7d0',
        lines=['#22262d', '#ad3da4', '#0f68a0', '#3f7d1f']),
}
APPS = ['#2f8cff', '#34c759', '#ff9f0a', '#ff375f', '#bf5af2', '#64d2ff', '#ffd60a', '#ff6482', '#30b0c7', '#a2845e', '#5e5ce6', '#8e8e93']


def font(size, name='segoeui.ttf'):
    return ImageFont.truetype(name, size)


def window(desktop, look, box, title):
    """An empty window with its shadow. Returns what draws into it."""
    shadow = Image.new('RGBA', desktop.size)
    ImageDraw.Draw(shadow).rounded_rectangle([box[0], box[1] + 14, box[2], box[3] + 14], 16, fill=(0, 0, 0, 130))
    desktop.alpha_composite(shadow.filter(ImageFilter.GaussianBlur(22)))
    draw = ImageDraw.Draw(desktop)
    draw.rounded_rectangle(box, 14, fill=look['window'], outline=look['edge'])
    draw.rounded_rectangle([box[0] + 1, box[1] + 1, box[2] - 1, box[1] + 44], 13, fill=look['bar'])
    draw.rectangle([box[0] + 1, box[1] + 31, box[2] - 1, box[1] + 44], fill=look['window'])
    draw.rectangle([box[0] + 1, box[1] + 20, box[2] - 1, box[1] + 31], fill=look['bar'])
    for index, color in enumerate(['#ff5f57', '#febc2e', '#28c840']):
        x = box[0] + 12 + index * 22
        draw.ellipse([x, box[1] + 9, x + 13, box[1] + 22], fill=color)
    draw.text((box[0] + 86, box[1] + 5), title, look['ink'], font(15, 'seguisb.ttf'))
    return draw


def draw_desktop(look):
    sky = Image.new('RGB', (len(look['sky'][0]), len(look['sky'])))
    for y, row in enumerate(look['sky']):
        for x, color in enumerate(row):
            ImageDraw.Draw(sky).point((x, y), color)
    desktop = sky.resize((WIDTH, HEIGHT), Image.BICUBIC).filter(ImageFilter.GaussianBlur(60)).convert('RGBA')

    draw = window(desktop, look, [90, 430, 980, 960], 'Letters')
    for index, text in enumerate(['Dear Ada,', '', 'the garden is full of tomatoes.', 'Come by on Sunday!', '', 'Until then', 'Max']):
        draw.text((130, 500 + index * 34), text, look['ink'], font(20))

    box = [357, 126, 1567, 826]
    draw = window(desktop, look, box, 'SlideGesture.swift')
    draw.rectangle([box[0] + 1, box[1] + 32, box[0] + 260, box[3] - 14], fill=look['side'])
    files = ['Sources', 'MagicPad', 'MagicPadCore', 'Area.swift', 'Control.swift', 'SlideGesture.swift', 'SwipeGesture.swift', 'Tests',
             'assets', 'build.sh', 'Info.plist', 'Package.swift', 'README.md']
    for index, name in enumerate(files):
        draw.text((box[0] + 34, box[1] + 60 + index * 34), name, look['ink' if index == 5 else 'soft'], font(17))
    code = [line.rstrip()[:88] for line in open(CODE, encoding='utf8') if line.strip()]
    for index, line in enumerate(code[:26]):
        y = box[1] + 48 + index * 24.6
        draw.text((box[0] + 278, y), f'{index + 1:3}', look['soft'], font(17, 'consola.ttf'))
        draw.text((box[0] + 330, y), line, look['lines'][index % len(look['lines'])], font(17, 'consola.ttf'))

    glass = Image.new('RGBA', desktop.size)
    draw = ImageDraw.Draw(glass)
    draw.rectangle([0, 0, WIDTH, 30], fill=(0, 0, 0, 40))
    dock = [WIDTH / 2 - len(APPS) * 34 - 10, 992, WIDTH / 2 + len(APPS) * 34 + 10, 1072]
    draw.rounded_rectangle(dock, 24, fill=(255, 255, 255, 60), outline=(255, 255, 255, 90))
    desktop.alpha_composite(glass)
    draw = ImageDraw.Draw(desktop)
    for index, color in enumerate(APPS):
        x = dock[0] + 16 + index * 68
        draw.rounded_rectangle([x, 1006, x + 52, 1058], 13, fill=color)
        draw.ellipse([x + 15, 1021, x + 37, 1043], fill='white')
    for index, text in enumerate(['Letters', 'File', 'Edit', 'View']):
        draw.text((24 + index * 70, 4), text, 'white', font(15, 'seguisb.ttf' if index == 0 else 'segoeui.ttf'))
    draw.text((WIDTH - 130, 4), 'Mon 9:41 AM', 'white', font(15))
    return desktop.convert('RGB')


for name, look in LOOKS.items():
    draw_desktop(look).save(os.path.join(HERE, f'desktop-{name}.png'), optimize=True)
