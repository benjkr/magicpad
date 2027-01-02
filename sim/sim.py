"""Makes videos of MagicPad's interface without playing it on a screen. Everything is calculated as fast as possible, also several at once.
Nothing appears on the test Mac's screen, so this doesn't disturb anyone. It needs WSM, see AGENTS.md, and ffmpeg for `sheet`.

    python sim.py build <name> [scene.swift ...]                    # this project, in 5 to 25 seconds
    python sim.py run <name> <script or scene> ... [settings]       # all at the same time
    python sim.py sheet <video> <from> <to> [columns] [w:h:x:y]     # every frame between two times in one picture
    python sim.py help                                              # the steps of a script

The name is up to you. Sessions with different names don't get in each other's way.
Settings: --height 480 (of the video, 720 normally), --fps 30 (60 normally; for a quick look), --slow 8,
--look light, --out <folder>, --times (where the time goes, and how many passes and pixels Core Animation draws for each frame; with
SIM_ENV=PASSES=1 in front, also how large they are).
A script is a file in scenes/, like `volume` for scenes/volume.txt. A path works too. Videos and stills go to
build/sim/<name>-<script>.mp4 in the project, which git ignores.

A scene in Swift shows any view, also ones of the project. Its file has:
    let scenes: [String: @MainActor (Sim) -> Void] = ["drop": { sim in
        sim.region = CGRect(x: 480, y: 0, width: 960, height: 540)   // what is in the video, in points from the top left
        sim.scale = 2                                                // Retina
        sim.length = 12
        sim.show(MyView(), in: CGRect(x: 500, y: 20, width: 300, height: 80))    // SwiftUI or NSView; returns the window
        sim.at(0.5) { model.isOpen = true }                          // seconds
        sim.eachFrame { time in }                                    // before every frame
        sim.at(2) { sim.still("open") }                              // a picture in full size
    }]
scenes/example.swift is one to copy, with merging glass, springs that add up, a CATransition and a blurred backdrop in a moving mask:
    python sim.py build example scenes/example.swift, then python sim.py run example example
Also sim.slow, sim.showsPointer, sim.pointer, sim.press(), sim.release(), sim.wallpaper, sim.setLook(isDark:), and sim.stage, a layer
for anything else.

Views need nothing special: the time (CACurrentMediaTime, Date), Timer, asyncAfter, display links, Core Animation, SwiftUI's animations,
the pointer, clicks and keys all follow the simulated clock. For a display link, take the one of a view, window or screen, not
CVDisplayLink.

Good to know:
- What talks to the Mac (volume, apps, trackpad...) is replaced by the files in fake/. A file there with the same name as one of the
  project takes its place, and Hardware.swift stands for those in HARDWARE below. So a new file that talks to the Mac needs a fake one.
- Between two runs, an animation can start one frame earlier or later, because work in the background takes real time.
  compare.py compares two videos frame by frame.
- Shadows of windows are missing, and so is the icon in the menu bar with its update bubble. Shadows of layers are there.
- It shows what an animation looks like, not whether a real Mac keeps up with it. Measure that with the real app.
- What is behind the windows is drawn by desktop.py. SIM_ENV=DESKTOP=none in front of the command makes it black. SIM_ENV=FULL=1 draws
  every frame completely, and not only what has changed.
"""
import concurrent.futures
import io
import os
import subprocess
import sys
import tarfile
import time

HERE = os.path.dirname(os.path.abspath(__file__))
PROJECT = os.path.dirname(HERE)
SSH = [
    r'C:\Windows\System32\OpenSSH\ssh.exe', '-i', r'F:\WSM\runtime\config\guest\id_ed25519', '-p', '2222', '-o', 'IdentitiesOnly=yes',
    '-o', 'BatchMode=yes', '-o', 'StrictHostKeyChecking=no', '-o', 'UserKnownHostsFile=NUL', '-o', 'LogLevel=ERROR',
    '-o', 'ConnectTimeout=15', 'wsm@127.0.0.1']
# Hardware.swift has these.
HARDWARE = '''Trackpads HeldKeys PointerLock OwnSpace SystemVolume AudioDevice DisplayBrightness KeyboardLight Microphone NightShift
    PlaybackState MediaControl SoundOutput SystemActions main'''.split()

STEPS = """Settings, before the first step:
  look dark|light                region <x> <y> <width> <height>   the part of the screen in the video, from the top left
  retina                         two pixels for each point
  control <kind> <left> <right> <bottom> <top>    what is on the trackpad, 0 to 1; without any, songs and volume
  empty                          nothing on the trackpad
  level <kind> <0-1>             paused                            nothing is playing
  keys <name> ...                what the user holds, both Option keys without this
  notch <width> <height>         a screen with a notch, like 190 32
  nospotify                      no songs in the queue
  apps <name> ...                for Switch Apps, with _ for a space
  undecided                      nobody has asked about windows in Switch Apps yet, and macOS allows nothing
Steps, one after another:
  wait <seconds>                 open                              the Settings window
  option down|up [left]          the right Option key, or the left one
  key down|up <name>             any other, like rightCommand, control or function
  touch <x> <y>                  slide <x> <y> [seconds]           lift            the finger, 0 to 1 from the bottom left
  pointer on|off                 whether it can be seen
  move <place> [seconds]         press    release    click         the pointer; places: 100,200  pad:.5,.9  tile:darkMode  try  reset  window:540,27  guide:340,130  bubble:250,110
  esc                            look dark|light
  trackpad on|off [size]         a small picture of the trackpad with the finger and the key, in the corner; size 1 without a number
  slow <times>                   from here on; slow 1 is normal again
  still <name>                   a picture in full size
  allow accessibility|screenRecording [restart]    in macOS, or only once MagicPad restarts
# starts a comment."""

# Only copies files that are different, so that the compiler skips the others.
BUILD = r'''
set -e
export LC_ALL=C
# What another worktree has built is nearly the same.
if [ ! -d ~/t/sim-NAME ] && [ -n "TESTS" ]; then
    last=$(ls -dt ~/t/sim-chk-*/units 2>/dev/null | head -1)
    [ -z "$last" ] || cp -Rcp $(dirname $last) ~/t/sim-NAME
fi
mkdir -p ~/t/sim-NAME/src ~/t/sim-NAME/obj ~/t/sim-NAME/tests
cd ~/t/sim-NAME
rm -rf in
mkdir in
tar -xzf - -C in
mv in/*.png .
if [ -n "TESTS" ]; then
    rm -rf in-tests
    mkdir in-tests
    mv in/unit_* in-tests/
    for f in in-tests/*; do cmp -s $f tests/${f#in-tests/unit_} || cp $f tests/${f#in-tests/unit_}; done
    for f in tests/*; do [ -f in-tests/unit_${f#tests/} ] || rm $f; done
fi
for f in in/*; do cmp -s $f src/${f#in/} || cp $f src/; done
for f in src/*; do [ -f in/${f#src/} ] || rm $f; done
if [ ! -f libclock.dylib ] || [ src/clock.c -nt libclock.dylib ]; then
    clang -dynamiclib -O2 -framework CoreFoundation -install_name @executable_path/libclock.dylib -o libclock.dylib src/clock.c
fi
if [ ! -f obj/core.o ] || [ -n "$(find src -name 'core_*' -newer obj/core.o)" ]; then
    swiftc -O -swift-version 5 -target x86_64-apple-macosx13.0 -wmo -parse-as-library TESTS -enable-testing -module-name MagicPadCore \
        -emit-module -emit-module-path obj/MagicPadCore.swiftmodule -c src/core_*.swift -o obj/core.o
fi
units=
if [ -n "TESTS" ] && { [ ! -f units ] || [ obj/core.o -nt units ] || [ -n "$(find tests -newer units -name '*.swift')" ]; }; then
    swiftc -Onone TESTS -swift-version 5 -target x86_64-apple-macosx26.0 -module-name Units -wmo -I obj tests/*.swift obj/core.o -o units > obj/log-units 2>&1 &
    units=$!
fi
python3 - <<'END'
import glob, json, os
files = sorted(f for f in glob.glob('src/*.swift') if not os.path.basename(f).startswith('core_'))
outputs = {'': {'swift-dependencies': 'obj/all.swiftdeps'}}
for file in files:
    name = 'obj/' + os.path.basename(file)[:-6]
    outputs[file] = {'object': name + '.o', 'swift-dependencies': name + '.swiftdeps'}
json.dump(outputs, open('obj/outputs.json', 'w'))
open('obj/files', 'w').write('\n'.join(files))
END
rm -f obj/failed
swiftc -Onone TESTS -DDEV_BUILD -swift-version 5 -target x86_64-apple-macosx26.0 -module-name MagicPad -incremental -enable-batch-mode -j 6 \
    -output-file-map obj/outputs.json -I obj $(cat obj/files) obj/core.o -L. -lclock -o MagicPadSim > obj/log 2>&1 || touch obj/failed
[ -z "$units" ] || wait $units || { rm -f units; touch obj/failed; grep -A4 -E 'swift.*error:' obj/log-units || true; }
grep -A4 -E 'error:' obj/log || true
[ ! -f obj/failed ] && echo built || { rm -f MagicPadSim; echo failed; exit 1; }
'''


def on_mac(command, data=b'', limit=100):
    """Runs a command there. Returns its exit code and what it printed."""
    # Windows' ssh sometimes never returns, even from an ls that is long done on the Mac. So it tries again.
    for _ in range(2):
        try:
            done = subprocess.run(SSH + [command], input=data, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, timeout=limit)
            return done.returncode, done.stdout
        except subprocess.TimeoutExpired:
            pass
    return 1, b''


def read(*path):
    with open(os.path.join(*path), 'rb') as file:
        return file.read()


def swift_files(folder):
    return {name: read(folder, name).replace(b'\r\n', b'\n') for name in os.listdir(folder) if name.endswith('.swift')}


def pack(files):
    packed = io.BytesIO()
    with tarfile.open(fileobj=packed, mode='w:gz', compresslevel=1) as archive:
        for name, data in files.items():
            info = tarfile.TarInfo(name)
            info.size, info.mtime = len(data), int(time.time())
            archive.addfile(info, io.BytesIO(data))
    return packed.getvalue()


def build(name, *scenes, tests=None):
    start = time.time()
    fakes = swift_files(os.path.join(HERE, 'fake'))
    files = {'core_' + f: data for f, data in swift_files(os.path.join(PROJECT, 'Sources', 'MagicPadCore')).items()}
    for file, data in swift_files(os.path.join(PROJECT, 'Sources', 'MagicPad')).items():
        if file not in fakes and file[:-6] not in HARDWARE:
            files[file] = data
    # The icon in the menu bar would be on the real screen.
    files['AppDelegate.swift'] = files['AppDelegate.swift'].replace(b'        buildMenu()\n', b'\n')
    files.update({'Fake' + file: data for file, data in fakes.items()})
    for file, data in swift_files(os.path.join(HERE, 'kit')).items():
        files[file if file == 'main.swift' else 'Kit' + file] = data
    files['clock.c'] = read(HERE, 'kit', 'clock.c').replace(b'\r\n', b'\n')
    for scene in scenes or [os.path.join(HERE, 'scenes.swift')]:
        files['Scene_' + os.path.basename(scene)] = read(scene).replace(b'\r\n', b'\n')
    for look in 'dark', 'light':
        files[f'desktop-{look}.png'] = read(HERE, f'desktop-{look}.png')
    files.update(tests or {})
    # With tests, the program also writes down which lines of code it uses.
    command = BUILD.replace('NAME', name).replace('TESTS', '-profile-generate -profile-coverage-mapping' if tests else '')
    code, output = on_mac(command, pack(files))
    if not output:
        print('The Mac did not answer. Is it on?')
    print(output.decode(errors='replace').strip()[-4000:], f'in {time.time() - start:.1f} s')
    return code


def run_one(name, scene, settings, encoders, out):
    """Returns whether it worked, what it said, and the files."""
    label = f'{name}-{os.path.splitext(os.path.basename(scene))[0]}'
    path = scene if os.path.isfile(scene) else os.path.join(HERE, 'scenes', scene + '.txt')
    script = read(path) if os.path.isfile(path) else b''
    folder, limit = f'/tmp/sim-{os.getpid()}-{label}', int(os.environ.get('LIMIT', 40))
    # In the end it sends the pictures and the video, and leaves nothing behind. It may not run forever.
    code, data = on_mac(f'''
        mkdir -p {folder}; cd {folder}; cat > script; scene=script; [ -s script ] || scene={os.path.basename(scene)}
        ENCODERS={encoders} {settings} perl -e "alarm {limit}; exec @ARGV or die qq(It has not been built yet.\\n)" ~/t/sim-{name}/MagicPadSim {folder}/{label}.mp4 $scene > log 2>&1
        echo "exit $?" >> log; rm -f script; tar -cf - . 2>/dev/null; rm -rf {folder}''', script, limit + 5)
    if len(data) < 512:
        return False, f'{label} FAILED: the Mac did not answer. Is it on?', []
    with tarfile.open(fileobj=io.BytesIO(data)) as archive:
        found = {os.path.basename(m.name): archive.extractfile(m).read() for m in archive if m.isfile() and '.sb-' not in m.name}
    log = found.pop('log').decode(errors='replace').strip().splitlines()
    worked = log[-1] == 'exit 0'
    if not worked and encoders > 1 and any('-12769' in line for line in log):
        return run_one(name, scene, settings, 1, out)
    files = []
    for file, data in found.items():
        if worked or not file.endswith('.mp4'):
            files.append(os.path.join(out, file))
            with open(files[-1], 'wb') as target:
                target.write(data)
    return worked, '\n'.join(log[:-1] if worked else [f'{label} FAILED'] + log), files


def run(name, scenes, out=None, **settings):
    start = time.time()
    out = os.path.abspath(out or os.path.join(PROJECT, 'build', 'sim'))
    os.makedirs(out, exist_ok=True)
    settings = ' '.join([f'{key.upper()}={value}' for key, value in settings.items()] + [os.environ.get('SIM_ENV', '')])
    # The Mac has room for about 12 encoders at a time, for everyone. With too many, a video fails with -12769.
    encoders = max(1, min(3, 10 // len(scenes)))
    all_worked = True
    with concurrent.futures.ThreadPoolExecutor(len(scenes)) as pool:
        for worked, log, files in pool.map(lambda scene: run_one(name, scene, settings, encoders, out), scenes):
            all_worked &= worked
            print(log, *['  ' + file for file in files], sep='\n')
    print(f'all in {time.time() - start:.1f} s')
    return 0 if all_worked else 1


def sheet(video, start, end, columns=6, crop=None):
    frames = round((float(end) - float(start)) * 60) + 1
    rows = -(-frames // int(columns))
    picture = f'{os.path.splitext(video)[0]}-{start}-{end}.png'
    steps = ['fps=60', f'trim=start={start}:end={float(end) + 0.009}'] + ([f'crop={crop}'] if crop else [])
    steps += ['scale=480:-2:flags=area', f'tile={columns}x{rows}:padding=4']
    subprocess.run(['ffmpeg', '-v', 'error', '-y', '-i', video, '-vf', ','.join(steps), '-frames:v', '1', picture], check=True)
    print(picture)


def main(words):
    settings = {}
    for setting in 'height', 'slow', 'look', 'fps', 'out':
        if '--' + setting in words:
            place = words.index('--' + setting)
            settings[setting] = words[place + 1]
            del words[place:place + 2]
    if '--times' in words:
        words.remove('--times')
        settings['times'] = 1
    if len(words) > 1 and words[0] == 'build':
        return build(*words[1:])
    if len(words) > 2 and words[0] == 'run':
        return run(words[1], words[2:], **settings)
    if len(words) > 3 and words[0] == 'sheet':
        return sheet(*words[1:])
    print(STEPS if words == ['help'] else __doc__)


if __name__ == '__main__':
    sys.exit(main(sys.argv[1:]))
