"""broken.py <MagicPadPictures>: sends it a few hundred damaged pictures. Each has to be answered with a picture of the right size, with none, or by
ending. It may never hang."""
import os, random, select, struct, subprocess, sys, tempfile, time

random.seed(7)
folder = tempfile.mkdtemp()
icon = '/System/Library/CoreServices/CoreTypes.bundle/Contents/Resources/GenericApplicationIcon.icns'
good = []
for kind in 'jpeg', 'png', 'tiff', 'heic', 'gif':
    file = os.path.join(folder, 'a.' + kind)
    subprocess.run(['sips', '-Z', '128', '-s', 'format', kind, icon, '--out', file], capture_output=True)
    if os.path.exists(file):
        good.append(open(file, 'rb').read())
        os.remove(file)
os.rmdir(folder)
start = lambda: subprocess.Popen([sys.argv[1]], stdin=subprocess.PIPE, stdout=subprocess.PIPE, bufsize=0)
helper, ended, opened, asked = start(), 0, 0, 0


def exactly(count, end):
    data = b''
    while len(data) < count:
        if not select.select([helper.stdout], [], [], max(0, end - time.time()))[0]:
            sys.exit('It hangs')
        part = helper.stdout.read(count - len(data))
        if not part:
            return None
        data += part
    return data


def ask(data):
    end, line = time.time() + 5, b''
    try:
        helper.stdin.write(b'%d 160\n' % len(data) + data)
    except BrokenPipeError:
        return None
    while not line.endswith(b'\n'):
        letter = exactly(1, end)
        if letter is None:
            return None
        line += letter
    return exactly(int(line), end) if int(line) else b''


assert len(good) >= 3 and all(ask(data) for data in good), 'control: good pictures are opened'
until = time.time() + 12
while asked < 600 and time.time() < until:
    data = bytearray(random.choice(good))
    for _ in range(random.choice([1, 3, 20])):
        data[random.randrange(len(data) if random.random() < .5 else min(300, len(data)))] = random.randrange(256)
    if random.random() < .2:
        data = data[:random.randrange(1, len(data))]
    answer = ask(bytes(data))
    asked += 1
    if answer is None:
        ended += 1
        helper.kill()
        helper.wait()
        helper = start()
    elif answer:
        width, height = struct.unpack('<II', answer[:8])
        assert 0 < width <= 160 and 0 < height <= 160 and len(answer) == 8 + width * height * 4
        opened += 1
helper.kill()
assert asked >= 100, 'too slow to say anything'
print(asked, 'broken pictures,', opened, 'opened anyway,', ended, 'ended the program')
