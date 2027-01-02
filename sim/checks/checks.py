"""What MagicPad does, as a person would notice. Each function is a group, and has a MagicPad of its own. check.py runs those that a change
affects, so keep a group to one topic and under two seconds. Rules about areas and gestures belong in the unit tests, which take no time.

Names say what should be true. After the second argument of `check`, add what helps to understand why it isn't."""
from app import STANDARD, differs, near, same, tidy

WINDOWS = {'showsWindows': True, 'sawWindowsPanel': True}
# How MagicPad is opened for a group. Without `window=False`, with the Controls window, which takes longer.
SETTINGS = {
    'volume': {'window': False},
    'songs': {'window': False},
    'stays': {'window': False},
    'buttons': {'window': False, 'controls': {'keepAwake': [0, .4, .1, .5], 'soundOutput': [.5, 1, .1, .5]}},
    'apps': {'window': False, 'controls': {'apps': [.2, .8, .3, .6], 'volume': [0, 1, .8, 1]}, **WINDOWS},
    'windows': {'window': False, 'controls': {'apps': [.2, .8, .3, .6]}, **WINDOWS},
    'queue': {'window': False, 'controls': {'queue': [.3, .7, 0, .48], 'songs': [0, 1, .5, .75], 'volume': [0, 1, .8, 1]}},
    'restart': {'window': False, 'controls': {'volume': [.1, .7, .2, .4]}},
    'practice': {'controls': {'volume': [0, .6, .8, 1], 'keepAwake': [0, .2, .1, .4], 'mute': [.25, .45, .1, .4]}},
    'general': {'controls': {'volume': [0, 1, .8, 1], 'apps': [.1, .9, .1, .4]}},
    'crowded': {'controls': {'volume': [0, 1, 0, 1]}},
    'badge': {'controls': {'apps': [.25, .75, .15, .35]}, 'allowed': []},
}


def volume(app):
    app.slide((.3, .9), (.6, .9))
    app.check('a finger without the key changes nothing', app.volume == .5, app.volume)
    app.hold()
    app.slide((.3, .9), (.6, .9))
    louder = app.volume
    app.check('to the right is louder', near([louder], [.82], .03), louder)
    app.slide((.6, .9), (.2, .9))
    quieter = app.volume
    app.check('to the left is quieter', near([quieter], [.4], .05), quieter)
    app.touch(.5, .9)
    app.check('a tap pauses', app.music == ['PLAYING', 'PAUSED'] and app.volume == quieter, app.music)
    app.check('the popup says so', app.shows('Popup: play or pause'), app.scene)
    app.wait(.5)
    app.touch(.5, .9)
    app.click((app.x, app.y), wait=.3)
    app.check('a tap that is also a click counts once', app.music[2:] == ['PLAYING'], app.music)


def songs(app):
    app.hold()
    app.slide((.3, .62), (.7, .62))
    app.slide((.7, .62), (.3, .62))
    app.check('right is the next song, left the one before', app.music[1:] == ['NEXT', 'PREVIOUS'], app.music)
    app.slide((.3, .62), (.6, .9))
    app.check('a swipe that ends on the volume leaves it alone', app.music[3:] == ['NEXT'] and app.volume == .5, app.music, app.volume)
    app.fingers('0 1 .5 .62', '.1 2 .3 .9', '.2 2 .3 .9', '.4 2 .5 .9', '.5 2 .5 .9', '.51 2 up', '.6 1 .5 .62', '.61 1 up')
    app.check('a finger that rests on the songs does not block the volume', app.volume > .65 and len(app.music) == 4, app.volume, app.music)


def stays(app):
    app.hold()
    app.slide((.3, .9), (.4, .9))
    first, x = app.volume, app.x
    app.point(x - 100, app.y)
    app.check('the pointer is free again after the finger lifts', app.state()['pointer'][0] == x - 100)
    app.wait(2)
    app.check('the popup stays while the key is held', app.shows('Popup: Volume'), app.scene)
    app.slide((.3, .15), (.4, .15))
    app.check('the next finger goes on from there, also beside the control', near([app.volume - first], [first - .5], .01), first, app.volume)
    app.release()
    app.check('letting go of the key closes it', app.closes(), app.scene)
    app.hold()
    app.fingers('0 1 .4 .9', '.6 1 .4 .9')
    app.check('a touch shows it', app.shows('Popup: Volume'), app.scene)
    app.release()
    app.check('the key also closes it under a finger', app.closes(), app.scene)
    app.fingers('0 1 up')
    app.hold()
    app.touch(.4, .9, .6)
    app.check('only touched, it goes when the finger lifts', app.closes(), app.scene)
    app.release()
    app.hold()
    app.slide((.3, .62), (.6, .62), rest=0)
    app.release()
    app.check('a quick swipe can still be read', app.shows('Popup: next or previous song'), app.scene)


def buttons(app):
    app.hold()
    app.touch(.2, .3)
    app.check('a tap presses', app.until(lambda: app.said('press:') == ['keepAwake']), app.said('press:'))
    app.check('and says what it did', app.said('popup:') == ['Keep Awake On'] and app.shows('Popup: message'), app.said('popup:'), app.scene)
    app.release()
    app.hold()
    app.touch(.2, .3, .6)
    app.check('a long touch does not', len(app.said('press:')) == 1, app.said('press:'))
    app.click((app.x, app.y))
    app.check('but pressing down does', len(app.said('press:')) == 2, app.said('press:'))
    app.release()
    app.hold()
    app.slide((.6, .3), (.9, .3))
    app.check('a swipe changes the sound output', app.said('skip:') == ['soundOutput next'], app.said('skip:'))


def apps(app):
    app.hold()
    app.fingers('0 1 .4 .45', '.2 1 .4 .45')
    app.check('the row is there before the finger moves', app.shows('Switch Apps'), app.scene)
    app.check('but no window in the middle yet', not app.shows('Window preview'), app.scene)
    app.fingers('0 1 up')
    app.check('and goes if nothing was chosen', app.closes(), app.scene)
    app.slide((.3, .45), (.34, .45))
    app.check('a short way goes to the app before', app.said('choose:') == ['1 TextEdit'], app.said('choose:'))
    app.wait(1)
    app.check('the row stays while the key is held, and so does the window in the middle', app.shows('Switch Apps') and app.shows('Window preview'), app.scene)
    app.slide((.3, .1), (.34, .1))
    app.check('the next finger goes on', app.said('choose:')[1:] == ['2 Notes'], app.said('choose:'))
    app.slide((.3, .9), (.5, .9))
    app.check('the volume takes over', app.shows('Popup: Volume') and not app.shows('Switch Apps') and not app.shows('Window preview'), app.scene)
    app.release()
    app.check('the key closes everything', app.closes(), app.scene)
    app.hold()
    app.slide((.3, .45), (.34, .45))
    app.check('the same again goes back', app.said('choose:')[2:] == ['1 FaceTime'], app.said('choose:'))


def windows(app):
    app.hold()
    app.slide((.4, .5), (.445, .5), (.445, .42), (.52, .42))
    first = app.said('window:')
    app.check('down goes to the windows, and across to the next one', len(first) == 2 and first[0].startswith('0 '), app.said('choose:'), first)
    app.slide((.5, .42), (.5, .52))
    app.slide((.4, .5), (.445, .5))
    app.check('up again, the row goes on', app.said('choose:')[-1].startswith('2 ') and app.shows('Switch Apps'), app.said('choose:'), app.scene)


def queue(app):
    app.hold()
    app.slide((.5, .45), (.5, .3))
    app.check('the queue opens', app.shows('Queue'), app.scene)
    app.slide((.5, .9), (.5, .83))
    app.check('a finger on another control goes on with it', app.shows('Queue') and app.volume == .5, app.scene, app.volume)
    app.check('nothing plays before the key is let go', not app.said('queue:'), app.said('queue:'))
    app.release()
    chosen = app.said('queue:')
    app.check('then the chosen song plays', len(chosen) == 1 and chosen[0].startswith('choose('), chosen)
    app.check('and it closes', app.closes(), app.scene)


def restart(app):
    app.hold()
    app.slide((.2, .3), (.4, .3))
    app.check('controls are where they were saved', app.volume > .7, app.volume)
    # Without its own, the songs would be right below the volume.
    app.start(window=False, volumeArea=[.1, .7, .7, .9], songArea=[.2, 1, 0, .2])
    app.hold()
    app.slide((.2, .8), (.4, .8))
    app.release()
    app.hold()
    app.slide((.4, .1), (.8, .1))
    app.check('the areas of older versions too', app.volume > .7 and app.music[1:] == ['NEXT'], app.volume, app.music)


def keys(app):
    def works(key):
        app.tell('level volume .3')
        app.hold(key)
        app.slide((.2, .9), (.4, .9))
        app.release(key)
        return app.volume > .4

    def press(x):
        app.click(app.window(x, 190), wait=.3)
        return set(app.saved.get('triggerKeys', []))
    chosen = press(476)
    app.check('a click turns right Option off', chosen == {'leftOption'}, chosen)
    chosen = press(424)
    app.check('and right Command on', chosen == {'leftOption', 'rightCommand'}, chosen)
    app.check('only those that are on work', works('rightCommand') and works('leftOption') and not works('rightOption'))
    press(130)
    chosen = press(424)
    app.check('the last one stays on', chosen == {'rightCommand'}, chosen)


def moving(app):
    app.drag(app.pad(.5, .81), app.pad(.5, .6))
    app.check('an edge stops at another control', app.has('volume', 0, 1, .75, 1), app.controls)
    app.drag(app.pad(.5, .62), app.pad(.5, .1))
    app.check('a control moves', app.has('songs', 0, 1, 0, .25), app.controls)
    app.hold()
    app.slide((.3, .62), (.7, .62))
    nothing = app.music
    app.slide((.3, .12), (.7, .12))
    app.release()
    app.check('it only works where it is now', len(nothing) == 1 and app.music[1:] == ['NEXT'], app.music)
    app.drag(app.pad(1, .76), app.pad(.3, .35))
    app.check('a corner makes it tall', app.has('volume', 0, .3, .35, 1, by=.03), app.controls)
    app.hold()
    app.slide((.15, .5), (.15, .7))
    app.check('then up is louder', app.volume > .6, app.volume)


def adding(app):
    app.drag(app.tile('keepAwake'), app.pad(.2, .25))
    app.check('a control lands where it is dropped', app.has('keepAwake', .115, .285, .13, .37), app.controls)
    app.hold()
    app.touch(.2, .25)
    app.release()
    app.check('and works', app.said('press:') == ['keepAwake'], app.said('press:'))
    app.drag(app.tile('mute'), app.off())
    app.check('dropped beside the trackpad, nothing is added', len(app.controls) == 3, app.controls)
    app.drag(app.tile('soundOutput'), app.pad(.25, .25))
    app.click(app.tile('showDesktop'))
    app.check('on another control, and with a click, it goes where there is room', len(app.controls) == 5 and tidy(app.controls), app.controls)
    app.drag(app.pad(.5, .9), app.off())
    app.check('dragged off, it is gone', app.until(lambda: 'volume' not in app.controls), app.controls)
    app.hold()
    app.slide((.3, .9), (.6, .9))
    app.release()
    app.check('and does nothing any more', app.volume == .5, app.volume)
    app.click(app.button('reset'))
    app.check('Reset Controls brings the standard back', app.until(lambda: same(app.controls, STANDARD)), app.controls)


def crowded(app):
    app.click(app.tile('mute'))
    app.drag(app.tile('darkMode'), app.pad(.5, .5))
    app.check('without room, nothing is added', len(app.controls) == 1, app.controls)
    app.drag(app.pad(.5, 1), app.pad(.5, .7))
    for kind in 'brightness mute missionControl keepAwake lockScreen screenshot playPause'.split():
        app.click(app.tile(kind), wait=0)
    app.check('clicks fill what is free, and nothing overlaps', len(app.controls) >= 4 and tidy(app.controls), app.controls)


def hasty(app):
    for i in range(5):
        app.drag(app.pad(.15 + .07 * (i * 5 % 11), .1 + .08 * (i * 7 % 11)), app.pad(.9 - .07 * (i * 3 % 11), .95 - .08 * (i * 4 % 11)), wait=0)
    app.check('quick drags leave everything in order', tidy(app.controls) and len(app.controls) == 2, app.controls)
    app.click(app.button('reset'))
    # Only now: in the simulation, controls that have moved are a pixel lower than at the start.
    app.point(1700, 1000)
    app.wait(1.2)
    clean = app.picture(*app.window(20, 200), 560, 300)
    app.drag(app.tile('keepAwake'), app.pad(.5, .25))
    app.drag(app.pad(.5, .25), app.off(), wait=0)
    app.drag(app.tile('keepAwake'), app.pad(.5, .25))
    app.check('it can be picked up while it flies back', app.has('keepAwake', .415, .585, .13, .37), app.controls)
    # Until then, it flies in front of the button.
    app.drag(app.pad(.5, .25), app.off(), wait=.12)
    app.click(app.button('try'))
    app.check('Try works while one flies away', app.until(lambda: app.state()['isHidden']))
    app.tell('esc')
    app.check('and Esc ends it', app.until(lambda: not app.state()['isHidden']))
    app.point(1700, 1000)
    app.wait(1.2)
    off = differs(app.picture(*app.window(20, 200), 560, 300), clean)
    app.check('and nothing is left behind', off < .004 and same(app.controls, STANDARD), off, app.controls)


def calm(app):
    left, top = app.window(608, 16)
    app.drag(app.tile('nightShift'), app.pad(.32, .25), drop=False)
    app.wait(.4)
    before = app.picture(left, top, 328, 512)
    app.point(app.x, app.y)
    most = 0
    for time in .02, .05, .1, .3:
        app.wait(time)
        most = max(most, differs(app.picture(left, top, 328, 512), before))
    app.check('the arsenal stays still when a control is let go', most < .002, most)


def practice(app):
    x, y = 490 + 940 * .47, 132 + 669 * .7
    app.click(app.button('try'))
    app.check('Try hides the pointer', app.state()['isHidden'])
    app.wait(.9)
    clean = app.color(x, y)
    app.fingers('0 1 .47 .3', '.3 1 .47 .3')
    seen = app.color(x, y)
    app.check('it draws the finger', max(abs(a - b) for a, b in zip(clean, seen)) > 25, clean, seen)
    app.fingers('0 1 up')
    app.hold()
    app.touch(.1, .25)
    app.slide((.15, .9), (.3, .9))
    app.release()
    app.check('controls work', app.said('press:') == ['keepAwake'] and app.volume > .6, app.said('press:'), app.volume)
    app.tell('esc')
    app.check('Esc brings the pointer back', app.until(lambda: not app.state()['isHidden']))
    app.wait(.8)
    app.click(app.button('try'))
    app.tell('otherapp')
    app.check('so does another app', app.until(lambda: not app.state()['isHidden']))


def general(app):
    app.click(app.window(532, 26), wait=.3)
    app.check('General is a tab', app.scene.startswith('Settings: General'), app.scene)
    app.click(app.window(436, 451))
    app.check('Jump to Finger Position turns on', app.saved.get('jumpsToFinger'), app.saved)
    app.hold()
    app.slide((.1, .9), (.2, .9))
    app.release()
    app.check('and a slider jumps to the finger', near([app.volume], [.2], .05), app.volume)
    app.click(app.window(896, 451))
    app.check('Show Windows turns on', app.saved.get('showsWindows'), app.saved)
    app.click(app.window(420, 26), wait=.3)
    app.check('and back to Controls', app.scene.startswith('Settings: Controls'), app.scene)


def badge(app):
    at = app.pad(.25, .35)
    at = at[0] + 7, at[1] + 5
    app.wait(1.2)
    app.click(at, wait=.4)
    app.check('a click on the badge opens its bubble', len(app.said('bubble')) == 1, app.said('bubble'))
    left, top, width, height = app.place('bubble')
    app.click((left + width - 61, top + height - 30), wait=.6)
    app.check('its button opens the panel', app.shows('Panel for permissions'), app.scene)
