"""Runs checks on the Mac, several at once, each with a MagicPad of its own in the simulation. check.py sends this there and starts it."""
import concurrent.futures
import glob
import json
import os
import struct
import subprocess
import sys
import threading
import time
import zlib

HERE = os.path.dirname(os.path.abspath(__file__))
PROGRAM = os.path.join(HERE, '..', 'MagicPadSim')
STANDARD = {'volume': [0, 1, .8, 1], 'songs': [0, 1, .5, .75]}


def near(a, b, by=.02):
    return len(a or []) == len(b) and all(abs(p - q) <= by for p, q in zip(a, b))


def same(a, b):
    return a is not None and a.keys() == b.keys() and all(near(a[kind], b[kind]) for kind in b)


def tidy(controls):
    """Whether all controls are on the trackpad, and none is over another."""
    areas = list(controls.values())
    return all(0 <= a[0] < a[1] <= 1 and 0 <= a[2] < a[3] <= 1 for a in areas) and not any(
        a[0] < b[1] - 1e-6 and a[1] > b[0] + 1e-6 and a[2] < b[3] - 1e-6 and a[3] > b[2] + 1e-6
        for i, a in enumerate(areas) for b in areas[:i])


class App:
    """MagicPad, and a person who uses it. Its time only passes in `wait`, and goes by as fast as the Mac can calculate.
    Places on the trackpad are 0 to 1 from the bottom left, those on the screen are points from the top left."""

    def __init__(self, group, folder, window=True, **saved):
        self.group, self.failed, self.count, self.folder = group, [], 0, folder
        self.process = None
        self.start(window, **{'controls': STANDARD, **saved})

    # Running

    def start(self, window=True, **saved):
        """Quits and opens it again, with only these settings."""
        self.quit()
        self.lines, self.x, self.y = [], 1700, 1000
        self.process = subprocess.Popen(
            [PROGRAM, '/tmp/none.mp4', '-', '--debug'] + (['--window'] if window else []), stdin=subprocess.PIPE, stdout=subprocess.PIPE,
            stderr=subprocess.PIPE, env={**os.environ, 'CHECK': '1', 'LLVM_PROFILE_FILE': f'{self.folder}/{self.group}-%p.profraw'})
        # Nothing may run forever.
        self.alarm = threading.Timer(25, self.process.kill)
        self.alarm.start()
        self.tell(json.dumps(saved))
        # The popups are drawn once while it starts.
        self.wait(.6)

    def quit(self):
        if self.process:
            self.process.communicate()
            self.alarm.cancel()
            self.process = None

    def tell(self, line):
        self.process.stdin.write(line.encode() + b'\n')

    def read(self, count=None):
        try:
            self.process.stdin.flush()
            data = self.process.stdout.read(count) if count else self.process.stdout.readline()
        except OSError:
            data = b''
        if not data:
            raise RuntimeError('MagicPad ended: ' + self.process.stderr.read().decode(errors='replace')[-600:])
        return data

    def wait(self, seconds):
        self.tell(f'sleep {seconds}')

    def until(self, is_done, limit=1.5):
        """Waits for it, and says whether it came."""
        for _ in range(int(limit / .05)):
            if is_done():
                return True
            self.wait(.05)
        return bool(is_done())

    def check(self, name, is_right, *seen):
        self.count += 1
        if not is_right:
            if not self.failed:
                self.save(f'{self.folder}/{self.group}.png')
            self.failed.append(f'{name}: ' + ' '.join(map(str, seen)))

    # What can be seen from outside

    def state(self):
        self.tell('state')
        state = json.loads(self.read())
        self.lines += state['said']
        return state

    volume = property(lambda self: self.state()['volume'])
    music = property(lambda self: self.state()['music'])
    scene = property(lambda self: self.state()['scene'], doc='What is open, in the words of the performance recorder.')
    def shows(self, name):
        return name in self.scene.split(' + ')

    saved = property(lambda self: self.state()['saved'])
    controls = property(lambda self: self.saved.get('controls'))

    def closes(self):
        """Waits until no popup is there any more."""
        return self.until(lambda: not self.scene, 3)

    def said(self, start):
        """What it printed since it was opened, without this start."""
        self.state()
        return [line[len(start):].strip() for line in self.lines if line.startswith(start)]

    def has(self, kind, *area, by=.02):
        """Waits until this control is there."""
        return self.until(lambda: near((self.controls or {}).get(kind), area, by))

    # Fingers, and the keys to hold

    def hold(self, key='rightOption'):
        self.tell(f'key {key} down')
        self.wait(.05)

    def release(self, key='rightOption'):
        self.tell(f'key {key} up')
        self.wait(.1)

    def fingers(self, *places):
        """Each is `seconds finger x y`, or `seconds finger up`."""
        self.tell('fingers ' + ','.join(places))
        self.wait(max(float(place.split()[0]) for place in places) + .07)

    def slide(self, start, *to, rest=.05):
        places, time = [f'0 1 {start[0]} {start[1]}', f'.05 1 {start[0]} {start[1]}'], .05
        for x, y in to:
            places += [f'{time + .2:.2f} 1 {x} {y}', f'{time + .2 + rest:.2f} 1 {x} {y}']
            time += .2 + rest
        self.fingers(*places, f'{time + .01:.2f} 1 up')

    def touch(self, x, y, time=.1):
        self.fingers(f'0 1 {x} {y}', f'{time} 1 {x} {y}', f'{time + .01} 1 up')

    # The pointer

    def point(self, x, y, button=0, steps=1):
        left, top = self.x, self.y
        for step in range(1, steps + 1):
            self.x, self.y = left + (x - left) * step / steps, top + (y - top) * step / steps
            self.tell(f'pointer {self.x} {self.y} {button}')
            if steps > 1:
                self.wait(.03)

    def click(self, at, wait=.1):
        self.point(*at)
        self.wait(.03)
        self.point(*at, button=1)
        self.wait(.06)
        self.point(*at)
        self.wait(wait)

    def drag(self, start, to, wait=.1, drop=True):
        self.point(*start)
        self.wait(.03)
        self.point(*start, button=1)
        self.point(*to, button=1, steps=4)
        if drop:
            self.point(*to)
            self.wait(wait)

    # Where things are

    def place(self, name):
        return list(map(float, self.said(name + ' ')[-1].split()))

    def tile(self, kind):
        return self.place(f'tile {kind}')[:2]

    def pad(self, x, y):
        left, top, width, height = self.place('pad')
        return left + width * x, top + height * (1 - y)

    def off(self):
        """Clearly beside the trackpad, still in the window."""
        return self.pad(.5, -.2)

    def window(self, x, y):
        left, top = self.place('window')
        return left + x, top + y

    def button(self, name):
        x, y = self.place('buttons')
        # Reset Controls is only there if something has changed, and both are centered together.
        return x + (0 if same(self.controls or STANDARD, STANDARD) else -63 if name == 'try' else 29), y

    # Pictures

    def picture(self, left=0, top=0, width=1920, height=1080):
        left, top, width, height = map(int, (left, top, width, height))
        self.tell(f'picture {left} {top} {width} {height}')
        return self.read(width * height * 4)

    def color(self, x, y):
        return tuple(self.picture(x, y, 1, 1)[:3])

    def save(self, path):
        data, row = self.picture(), 1920 * 4
        rows = bytearray()
        for y in range(1080):
            line, colors = data[y * row:(y + 1) * row], bytearray(1920 * 3)
            colors[0::3], colors[1::3], colors[2::3] = line[2::4], line[1::4], line[0::4]
            rows += b'\0' + colors

        def part(kind, data):
            return struct.pack('>I', len(data)) + kind + data + struct.pack('>I', zlib.crc32(kind + data))
        with open(path, 'wb') as file:
            file.write(b'\x89PNG\r\n\x1a\n' + part(b'IHDR', struct.pack('>IIBBBBB', 1920, 1080, 8, 2, 0, 0, 0))
                       + part(b'IDAT', zlib.compress(bytes(rows), 1)) + part(b'IEND', b''))


def differs(a, b):
    """The share of the pixels that clearly changed. Looks at every seventh one."""
    pairs = list(zip(a[1::28], b[1::28]))
    return sum(abs(p - q) > 24 for p, q in pairs) / len(pairs)


def run(group, folder):
    """Returns how many checks there were, and what went wrong."""
    import checks
    start, app = time.time(), None
    try:
        app = App(group, folder, **checks.SETTINGS.get(group, {}))
        getattr(checks, group)(app)
        app.quit()
    except Exception as error:                                                                  # noqa: BLE001
        failed = (app.failed if app else []) + [f'stopped: {type(error).__name__} {error}']
        if app and app.process:
            app.process.kill()
            app.alarm.cancel()
        return group, app.count if app else 0, failed, time.time() - start
    return group, app.count, app.failed, time.time() - start


def reach(group, folder):
    """Which lines of which files this group has used, and which there are."""
    data = f'{folder}/{group}.profdata'
    subprocess.run(['xcrun', 'llvm-profdata', 'merge', '-sparse', '-o', data, *glob.glob(f'{folder}/{group}-*.profraw')], check=True)
    said = subprocess.run(
        ['xcrun', 'llvm-cov', 'export', '-format=lcov', '-instr-profile', data, PROGRAM], check=True, stdout=subprocess.PIPE).stdout.decode()
    files, code, lines, all_lines = {}, {}, [], []
    for line in said.splitlines():
        if line.startswith('SF:'):
            lines, all_lines = files.setdefault(os.path.basename(line[3:]), []), code.setdefault(os.path.basename(line[3:]), [])
        elif line.startswith('DA:'):
            number, count = line[3:].split(',')[:2]
            all_lines.append(int(number))
            if int(count):
                lines.append(int(number))
    return group, {file: lines for file, lines in files.items() if lines}, code


def main(folder, wants_reach, groups):
    sys.path.insert(0, HERE)
    os.makedirs(folder, exist_ok=True)
    with concurrent.futures.ThreadPoolExecutor(6) as pool:
        for result in concurrent.futures.as_completed([pool.submit(run, group, folder) for group in groups]):
            print(json.dumps(result.result()), flush=True)
        if wants_reach == 'reach':
            found = list(pool.map(lambda group: reach(group, folder), groups))
            print(json.dumps({'reach': {group: files for group, files, _ in found}, 'code': found[0][2]}), flush=True)


if __name__ == '__main__':
    main(sys.argv[1], sys.argv[2], sys.argv[3:])
