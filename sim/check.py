"""Checks MagicPad in seconds, without the screen of the test Mac. It needs WSM, see AGENTS.md.

    python check.py                 # what the changes since the last complete run affect, and the unit tests
    python check.py all             # everything
    python check.py volume stays    # these groups
    python check.py list            # which there are

The groups are in checks/checks.py. MagicPad runs in the simulation (see sim.py), where waiting takes no time and nothing is drawn unless a
check wants a picture. So this may run while others use the screen, and the result doesn't depend on how busy the Mac is.

A complete run remembers which lines of code each group uses. That is how this knows what a change affects. What nobody knows, like a new
file that is not used yet, affects nothing. If in doubt, like after changes to the simulation, everything runs.

If something fails, build/check has a picture of the screen at that moment. Code that talks to macOS is replaced in the simulation, and this
says which live test checks it."""
import difflib
import inspect
import json
import os
import re
import subprocess
import sys
import time
import zlib

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path[:0] = [HERE, os.path.join(HERE, 'checks')]
import checks                                                                                   # noqa: E402
import sim                                                                                      # noqa: E402

GROUPS = [name for name, one in vars(checks).items() if inspect.isfunction(one) and one.__module__ == 'checks']
# In build/livetest. What the simulation replaces, or leaves out, and which test checks the real one.
LIVE = {
    'switchtest.py, switchedge.py': 'AppSwitcher', 'windowtest.py': 'AppWindows WindowPictures', 'permtest.py': 'Permissions PermissionGuide',
    'triggertest.py': 'HeldKeys', 'fast2.py use': 'PointerLock SystemVolume AudioDevice PlaybackState MediaControl Trackpads Helper',
    'spaces.py, switchfull.py': 'OwnSpace', 'queuetest.py': 'SongQueue', 'covertest.py': 'SongCovers Pictures main',
    'rectest.py': 'PerformanceRecorder ResourceMeter LayerCensus', 'bubble.py, reltest.py': 'Updater UpdateBubble install.sh',
    'notif.py': 'UpdateNotification', 'by hand': 'SystemActions SoundOutput DisplayBrightness KeyboardLight NightShift Microphone',
    'release/attacks': 'Program Sealed Info.plist build.sh',
}


def git(*words):
    return subprocess.run(['git', *words], cwd=HERE, stdout=subprocess.PIPE, check=True).stdout.decode().strip()


def memory():
    """In the main folder of the project, so that all worktrees share it."""
    return os.path.join(os.path.dirname(os.path.abspath(os.path.join(HERE, git('rev-parse', '--git-common-dir')))), 'build', 'reach.json')


def sources():
    """Everything that a check can depend on, by its name in the simulation."""
    def read(*folder):
        return {name: data.decode() for name, data in sim.swift_files(os.path.join(sim.PROJECT, *folder)).items()}
    files = {'core_' + name: text for name, text in read('Sources', 'MagicPadCore').items()}
    files.update(read('Sources', 'MagicPad'))
    files.update({'fake/' + name: text for name, text in read('sim', 'fake').items()})
    files.update({'kit/' + name: text for name, text in read('sim', 'kit').items()})
    for name in 'kit/clock.c', 'sim.py', 'checks/app.py':
        files[name] = sim.read(HERE, *name.split('/')).replace(b'\r\n', b'\n').decode()
    files.update({'check ' + name: inspect.getsource(getattr(checks, name)) + repr(checks.SETTINGS.get(name)) for name in GROUPS})
    return files


def is_code(line):
    return bool(line.strip()) and not line.strip().startswith('//')


def changed_lines(old, new):
    """Of the old text, counted from 1. For something new, the lines around it."""
    old, new = old.split('\n'), new.split('\n')
    lines = set()
    for kind, a, b, c, d in difflib.SequenceMatcher(None, old, new, autojunk=False).get_opcodes():
        if kind != 'equal' and any(map(is_code, old[a:b] + new[c:d])):
            lines |= set(range(a + 1, b + 1)) or {a, a + 1}
    return lines


def affected(known, files):
    """The groups that a change can affect, and why."""
    if not known:
        return GROUPS, 'there was no complete run yet'
    found = {name for name in GROUPS if known['files'].get('check ' + name) != files['check ' + name]}
    reach = {group: {file: set(lines) for file, lines in of.items()} for group, of in known['reach'].items()}
    for name in known['files'].keys() | files.keys():
        old, new = known['files'].get(name), files.get(name)
        if old == new or name.startswith('check '):
            continue
        if name.startswith(('kit/', 'fake/')) or '.swift' not in name:
            return GROUPS, name + ' changed'
        if old is None or new is None:
            continue    # what uses it has changed too
        lines = changed_lines(old, new)
        # A line outside of all functions, like a constant, counts for everyone who uses the file.
        inside = set().union(*(set(of.get(name, ())) for of in reach.values()), known['code'].get(name, ()))
        for group in GROUPS:
            used = reach.get(group, {}).get(name, set())
            if used & lines or used and lines - inside:
                found.add(group)
    return [name for name in GROUPS if name in found], ''


def needs_live():
    """The live tests for changes to what the simulation replaces."""
    paths = [line.split()[-1] for line in git('status', '--porcelain', '-uall', ':/').splitlines()]
    paths += git('diff', '--name-only', 'origin/master...HEAD').splitlines()
    changed = {path.split('/')[-1] for path in paths if not path.startswith('sim/')}
    return [f'{test} ({", ".join(sorted(hit))})' for test, names in LIVE.items()
            if (hit := {name for name in names.split() if {name, name + '.swift'} & changed and name != 'main'})]


def unit_tests():
    """The tests of MagicPadCore, as one program."""
    files, calls = {'XCTest.swift': sim.read(HERE, 'checks', 'XCTest.swift')}, []
    for name, data in sim.swift_files(os.path.join(sim.PROJECT, 'Tests', 'MagicPadCoreTests')).items():
        text = data.decode()
        files[name] = text.replace('import XCTest', 'import Foundation').encode()
        case = re.search(r'class (\w+): XCTestCase', text)[1]
        calls += [f'run("{test}", {case}.{test}) {{ {case}() }}' for test in re.findall(r'func (test\w+)\(', text)]
    files['main.swift'] = '\n'.join(calls + [f'print("{len(calls)} unit tests, \\(failures) failures")']).encode()
    return {'unit_' + name: data for name, data in files.items()}


def main(words):
    start = time.time()
    if words == ['list']:
        return print('\n'.join(f'{name:10} {len(re.findall("app.check", inspect.getsource(getattr(checks, name))))} checks' for name in GROUPS))
    files = sources()
    known = json.loads(zlib.decompress(sim.read(memory()))) if os.path.exists(memory()) else None
    if wrong := set(words) - {'all', *GROUPS}:
        return print('There is no', *wrong, '- there are: all', *GROUPS) or 1
    groups, why = (GROUPS, '') if 'all' in words else (words, '') if words else affected(known, files)
    is_complete = len(groups) == len(GROUPS)
    print(f'{len(groups)} of {len(GROUPS)} groups' + (f', because {why}' if why else ': ' + ' '.join(groups) if not is_complete else ''), flush=True)
    name = 'chk-' + os.path.basename(sim.PROJECT)
    if sim.build(name, tests=unit_tests()):
        return 1
    folder = f'/tmp/check-{os.getpid()}'
    code, output = sim.on_mac(
        f'mkdir -p {folder} ~/t/sim-{name}/checks; cd ~/t/sim-{name}; tar -xzf - -C checks; LLVM_PROFILE_FILE={folder}/units-%p.profraw ./units; '
        f'nice -n 5 python3 checks/app.py {folder} {"reach" if is_complete else "-"} {" ".join(groups)}; rm -f {folder}/*.prof*; rmdir {folder} 2>/dev/null',
        sim.pack({file: sim.read(HERE, 'checks', file) for file in ('app.py', 'checks.py')}))
    count, failed, reach, units, times = 0, [], None, False, []
    for line in output.decode(errors='replace').splitlines():
        if line.startswith('{'):
            reach = json.loads(line)
        elif line.startswith('['):
            group, checked, wrong, seconds = json.loads(line)
            times.append(f'{group} {seconds:.1f}')
            count += checked
            failed += [f'FAIL {group}: {one}' for one in wrong]
        else:
            print(line)
            units |= line.endswith('unit tests, 0 failures')
    print(*failed, sep='\n', end='\n' if failed else '')
    if failed:
        out = os.path.join(sim.PROJECT, 'build', 'check')
        os.makedirs(out, exist_ok=True)
        for group in {line.split()[1][:-1] for line in failed}:
            _, picture = sim.on_mac(f'cat {folder}/{group}.png; rm {folder}/{group}.png')
            if picture.startswith(b'\x89PNG'):
                with open(os.path.join(out, group + '.png'), 'wb') as file:
                    file.write(picture)
                print('  ' + os.path.join(out, group + '.png'))
        sim.on_mac(f'rmdir {folder}')
    if 'TIMES' in os.environ:
        print(', '.join(times))
    print(f'{count} checks, {len(failed)} failed, {time.time() - start:.1f} s in all')
    for test in needs_live():
        print('Only live:', test)
    if reach and units and not failed:
        os.makedirs(os.path.dirname(memory()), exist_ok=True)
        with open(memory(), 'wb') as file:
            file.write(zlib.compress(json.dumps({'files': files, 'reach': reach['reach'], 'code': reach['code']}).encode()))
    return 0 if units and not failed and (count or not groups) else 1


if __name__ == '__main__':
    sys.exit(main(sys.argv[1:]))
