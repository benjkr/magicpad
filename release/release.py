"""Builds, signs and publishes a release of MagicPad. Runs on the Windows PC with the virtual Mac, see AGENTS.md.

    python release/release.py publish X.Y.Z notes.md   # everything: build, sign, check, publish, check what is on GitHub
    python release/release.py try X.Y.Z                # the same without publishing. The app and the release card land in build/release
    python release/release.py key                      # once: makes the key and the certificate
    python release/release.py lock                     # once, for a key from before it had a password
    python release/release.py backup <file>            # the key in a file, with the same password, for a new PC
    python release/release.py restore <file>           # on a new PC

macOS gives what a user has allowed MagicPad to every app with the certificate of these releases. So whoever has its key can be MagicPad on
every Mac that has it. The key is in ~/.magicpad on this PC, encrypted for this Windows user, and nowhere else: never in the project, on
GitHub, or in a file on the Mac, which only gets it in memory. Without the key, no installed MagicPad accepts an update any more.

Any program that runs as this Windows user could decrypt that. So the key also has a password that only the user knows. A window asks for it,
for every release. --password <file> takes it from a file instead, which the one who starts this has to make sure nobody else sees.
"""
import argparse
import ctypes
import ctypes.wintypes
import hashlib
import io
import json
import os
import re
import shutil
import subprocess
import sys
import tarfile
import tempfile

HERE = os.path.dirname(os.path.abspath(__file__))
PROJECT = os.path.dirname(HERE)
OUT = os.path.join(PROJECT, 'build', 'release')
KEYS = os.path.join(os.path.expanduser('~'), '.magicpad')
REPOSITORY = 'benjkr/magicpad'
# The Mac gets the key, so it always has to be the same one: while it is off, any program could answer in its place.
SSH = [
    r'C:\Windows\System32\OpenSSH\ssh.exe', '-i', r'F:\WSM\runtime\config\guest\id_ed25519', '-p', '2222', '-o', 'IdentitiesOnly=yes',
    '-o', 'BatchMode=yes', '-o', 'StrictHostKeyChecking=accept-new', '-o', f'UserKnownHostsFile={os.path.join(KEYS, "known_hosts")}',
    '-o', 'LogLevel=ERROR', '-o', 'ConnectTimeout=15', 'wsm@127.0.0.1']


def run(command, input=None, env=None):
    done = subprocess.run(command, input=input, capture_output=True, cwd=PROJECT, env=env)
    if done.returncode:
        sys.exit(f'{command[0]} failed:\n{(done.stdout[-3000:] + done.stderr[-3000:]).decode(errors="replace")}')
    return done.stdout


def mac(script, input=None):
    """Runs a script on the Mac."""
    return run(SSH + ['bash -c ' + "'" + ('set -euo pipefail; ' + script).replace("'", "'\\''") + "'"], input)


def git(*words):
    return run(['git', *words]).decode().strip()


# The key

def protect(data, is_back=False):
    """Encrypts for this Windows user, or decrypts."""
    class Blob(ctypes.Structure):
        _fields_ = [('size', ctypes.wintypes.DWORD), ('data', ctypes.POINTER(ctypes.c_char))]
    given, result = Blob(len(data), ctypes.cast(ctypes.create_string_buffer(data, len(data)), ctypes.POINTER(ctypes.c_char))), Blob()
    call = ctypes.windll.crypt32.CryptUnprotectData if is_back else ctypes.windll.crypt32.CryptProtectData
    if not call(ctypes.byref(given), None, None, None, None, 1, ctypes.byref(result)):
        sys.exit('Windows refused: the key belongs to another user or PC. Use restore with your backup.')
    try:
        return ctypes.string_at(result.data, result.size)
    finally:
        ctypes.windll.kernel32.LocalFree(ctypes.cast(result.data, ctypes.c_void_p))


def openssl(*words, input=None, password=None):
    tool = shutil.which('openssl') or r'C:\Program Files\Git\usr\bin\openssl.exe'
    return run([tool, *words], input, {**os.environ, 'KEY_PASSWORD': password or ''})


def ask(why, is_new=False):
    """The password. A window asks for it, so that it is never in a command or in what an agent sees."""
    if ask.files:
        given = []
        for name in ask.files:
            with open(name, encoding='utf8') as file:
                given.append(file.read().rstrip('\r\n'))
    else:
        import tkinter
        from tkinter import simpledialog
        root = tkinter.Tk()
        root.withdraw()
        root.attributes('-topmost', True)
        given = [simpledialog.askstring('MagicPad', text, show='*', parent=root) for text in ([why, 'Once more:'] if is_new else [why])]
        root.destroy()
    if not all(given) or len(set(given)) != 1:
        sys.exit('No password, or not the same one both times.')
    if is_new and len(given[0]) < 12:
        sys.exit('It needs at least 12 characters.')
    return given[0]


ask.files = []


def is_locked(key):
    return b'ENCRYPTED PRIVATE KEY' in key


def lock(key, password):
    locked = openssl('pkcs8', '-topk8', '-v2', 'aes-256-cbc', '-iter', '1000000', '-passout', 'env:KEY_PASSWORD', input=key, password=password)
    # Nothing is replaced before it is sure that it can be opened again.
    if not is_locked(locked) or public(unlock(locked, password)) != public(key):
        sys.exit('The locked key is not the same. Nothing was changed.')
    return locked


def unlock(locked, password):
    return openssl('pkey', '-passin', 'env:KEY_PASSWORD', input=locked, password=password)


def public(key):
    return openssl('pkey', '-pubout', input=key).replace(b'\r', b'')


def lock_folder(folder, password):
    """Puts a password on the key that is there."""
    key, certificate = read_identity(folder)
    if is_locked(key):
        sys.exit('The key has a password already.')
    if openssl('x509', '-pubkey', '-noout', input=certificate).replace(b'\r', b'') != public(key):
        sys.exit('The key and the certificate do not belong together. Nothing was changed.')
    place = os.path.join(folder, 'key')
    with open(place + '.new', 'wb') as file:
        file.write(protect(lock(key, password)))
    with open(place + '.new', 'rb') as file:
        if public(unlock(protect(file.read(), is_back=True), password)) != public(key):
            sys.exit('The locked key could not be read again. The old one is still in place.')
    os.replace(place + '.new', place)


def new_identity(folder, name='MagicPad'):
    """A key and a certificate for it, in a folder that doesn't have them yet."""
    os.makedirs(folder, exist_ok=True)
    if os.path.exists(os.path.join(folder, 'key')):
        sys.exit('There is a key already. With another one, every installed MagicPad would refuse updates.')
    # The configuration has nothing secret in it. The key only comes through the output.
    with tempfile.TemporaryDirectory() as temporary:
        settings = os.path.join(temporary, 'settings')
        with open(settings, 'w') as file:
            file.write(f'''[req]
distinguished_name = who
x509_extensions = uses
prompt = no
[who]
CN = {name}
[uses]
basicConstraints = critical, CA:false
keyUsage = critical, digitalSignature
extendedKeyUsage = critical, codeSigning
''')
        both = openssl(
            'req', '-x509', '-newkey', 'ec', '-pkeyopt', 'ec_paramgen_curve:P-256', '-noenc', '-sha256', '-days', '9000', '-config', settings,
            '-keyout', '-', '-out', '-')
    key, end, certificate = both.partition(b'-----END PRIVATE KEY-----')
    key, certificate = key + end + b'\n', certificate.lstrip()
    save_identity(folder, key, certificate)


def save_identity(folder, key, certificate):
    os.makedirs(folder, exist_ok=True)
    with open(os.path.join(folder, 'key'), 'wb') as file:
        file.write(protect(key))
    with open(os.path.join(folder, 'certificate.pem'), 'wb') as file:
        file.write(certificate)


def read_identity(folder):
    try:
        with open(os.path.join(folder, 'key'), 'rb') as key, open(os.path.join(folder, 'certificate.pem'), 'rb') as certificate:
            return protect(key.read(), is_back=True), certificate.read()
    except FileNotFoundError:
        sys.exit(f'There is no key in {folder}. Use restore with your backup, or key if there has never been one.')


def identity(folder, why='The password of the key:'):
    """The key and the certificate, ready to use. Only the keys of tests have no password."""
    key, certificate = read_identity(folder)
    if is_locked(key):
        key = unlock(key, ask(why))
    elif os.path.abspath(folder) == KEYS:
        sys.exit('The key has no password yet, so any program on this PC could use it. Run: python release/release.py lock')
    return key, certificate


def fingerprints(certificate):
    """The short one is what macOS goes by, the long one is for people."""
    der = openssl('x509', '-outform', 'DER', input=certificate)
    return hashlib.sha1(der).hexdigest(), hashlib.sha256(der).hexdigest()


# Building

def setting(plist, name):
    return re.search(rf'<key>{name}</key>\s*<string>([^<]*)</string>', plist).group(1)


def build(source, folder, target):
    """Builds and signs what is in `source`, a tar file, with the key in `folder`. Saves a zip in `target` and returns its hash."""
    with tarfile.open(fileobj=io.BytesIO(source)) as files:
        plist = files.extractfile('Info.plist').read().decode()
    key, certificate = identity(folder, f'The password of the key, to sign MagicPad {setting(plist, "CFBundleShortVersionString")}:')
    short, _ = fingerprints(certificate)
    if setting(plist, 'ReleaseCertificate') != short:
        sys.exit(f'Info.plist names another certificate than the one in {folder}, which is {short}.')
    name, version = setting(plist, 'CFBundleIdentifier'), setting(plist, 'CFBundleShortVersionString')
    place = f'release-{os.getpid()}'
    if numbers(version) < numbers(setting(plist, 'PermissionsSince')):
        sys.exit('PermissionsSince in Info.plist is a newer version than this one.')
    print(f'Building {version} for all Macs, about a minute')
    mac(f'rm -rf ~/{place}; mkdir ~/{place}; cd ~/{place}; tar -xf -', source)
    try:
        print(mac(f'cd ~/{place}; ARCHS="arm64 x86_64" bash build.sh; swiftc -o sign release/sign.swift').decode().splitlines()[-1])
        print(mac(f'cd ~/{place}; ./sign build/MagicPad.app', key + certificate).decode().strip())
        # Packed and unpacked again, like on the Mac of a user, and then checked in the same way.
        rule = f'identifier "{name}" and certificate leaf = H"{short}"'
        said = mac(f'''cd ~/{place}; ditto -c -k --keepParent build/MagicPad.app MagicPad.zip; mkdir check; ditto -x -k MagicPad.zip check
            codesign --verify --strict --all-architectures '-R={rule}' check/MagicPad.app
            lipo -archs check/MagicPad.app/Contents/MacOS/MagicPad; check/MagicPad.app/Contents/MacOS/MagicPad --version''').decode().split()
        if sorted(said[:2]) != ['arm64', 'x86_64'] or said[2] != version:
            sys.exit(f'The app is not as it should be: {said}')
        # Tries to get what the user has allowed MagicPad. The old versions that have the same certificate must not get it either.
        kind = 'release' if os.path.abspath(folder) == KEYS else ''
        print(mac(f'cd ~/{place}; bash release/attacks/attacks.sh check/MagicPad.app {kind} 2>&1').decode().splitlines()[-1])
        data = mac(f'cat ~/{place}/MagicPad.zip')
        found = hashlib.sha256(data).hexdigest()
        if mac(f'shasum -a 256 ~/{place}/MagicPad.zip').decode().split()[0] != found:
            sys.exit('The app was damaged on its way from the Mac.')
    finally:
        mac(f'rm -rf ~/{place}')
    os.makedirs(os.path.dirname(target), exist_ok=True)
    with open(target, 'wb') as file:
        file.write(data)
    print(f'Signed, checked, {len(data) / 1e6:.1f} MB, SHA-256 {found}')
    return found


def card(notes, found, certificate, commit):
    """The text of the release. The updater looks for the hash in it."""
    return f'''{notes.strip()}

### Check the download

| | |
|---|---|
| SHA-256 of `MagicPad.zip` | `{found}` |
| Signed with certificate (SHA-256) | `{fingerprints(certificate)[1]}` |
| Built from | {commit} |

MagicPad checks both before it installs an update. To do it yourself, run `shasum -a 256 MagicPad.zip`. The certificate is the same in every release.
'''


# Commands

def newest():
    return json.loads(run(['gh', 'release', 'view', '-R', REPOSITORY, '--json', 'tagName']))['tagName'].lstrip('v')


def numbers(version):
    return [int(part) for part in version.split('.')]


def make(version, notes, is_real):
    plist = git('show', 'HEAD:Info.plist') if is_real else open(os.path.join(PROJECT, 'Info.plist'), encoding='utf8').read()
    if setting(plist, 'CFBundleShortVersionString') != version:
        sys.exit(f'Info.plist says {setting(plist, "CFBundleShortVersionString")}, not {version}.')
    if is_real:
        git('fetch', '-q', '--tags')
        if git('status', '--porcelain'):
            sys.exit('Commit everything first: a release is built from the commit.')
        if git('rev-parse', 'HEAD') != git('rev-parse', 'origin/master'):
            sys.exit('This is not the newest master on GitHub. Merge and push first.')
        if git('tag', '-l', f'v{version}') or numbers(version) <= numbers(newest()):
            sys.exit(f'{version} is not newer than what is on GitHub.')
        # Without this, Git on Windows changes the ends of lines, and the release isn't exactly the commit.
        source = run(['git', '-c', 'core.autocrlf=false', 'archive', 'HEAD', *PARTS])
    else:
        source = working_copy()
    commit = git('rev-parse', 'HEAD') if is_real else 'files that are not committed'
    target = os.path.join(OUT, 'MagicPad.zip')
    found = build(source, KEYS, target)
    text = card(notes, found, read_identity(KEYS)[1], commit)
    with open(os.path.join(OUT, 'card.md'), 'w', encoding='utf8', newline='\n') as file:
        file.write(text)
    return target, found, commit


PARTS = ['Sources', 'assets', 'release', 'Info.plist', 'build.sh']


def working_copy(change=lambda name, data: data):
    """The files as they are now. `change` lets tests replace something."""
    out = io.BytesIO()
    with tarfile.open(fileobj=out, mode='w') as files:
        for name in git('ls-files', '-co', '--exclude-standard', *PARTS).splitlines():
            if not os.path.exists(os.path.join(PROJECT, name)):
                continue
            with open(os.path.join(PROJECT, name), 'rb') as file:
                data = file.read()
            if name.endswith(('.swift', '.sh', '.plist', '.py')):
                data = data.replace(b'\r\n', b'\n')
            data = change(name, data)
            entry = tarfile.TarInfo(name)
            entry.size, entry.mode = len(data), 0o644
            files.addfile(entry, io.BytesIO(data))
    return out.getvalue()


def publish(version, notes):
    target, found, commit = make(version, notes, is_real=True)
    # A draft first, so that nobody is offered a release without its app.
    run(['gh', 'release', 'create', f'v{version}', target, '-R', REPOSITORY, '--target', commit, '--draft', '--title', f'MagicPad {version}',
         '--notes-file', os.path.join(OUT, 'card.md')])
    run(['gh', 'release', 'edit', f'v{version}', '-R', REPOSITORY, '--draft=false', '--latest'])
    with tempfile.TemporaryDirectory() as folder:
        run(['gh', 'release', 'download', f'v{version}', '-R', REPOSITORY, '-p', 'MagicPad.zip', '-D', folder])
        with open(os.path.join(folder, 'MagicPad.zip'), 'rb') as file:
            there = hashlib.sha256(file.read()).hexdigest()
    body = json.loads(run(['gh', 'release', 'view', f'v{version}', '-R', REPOSITORY, '--json', 'body']))['body']
    if there != found or found not in body:
        sys.exit('What is on GitHub is not what was built. Delete the release.')
    print(f'Published: https://github.com/{REPOSITORY}/releases/tag/v{version}')


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    commands = parser.add_subparsers(dest='command', required=True)
    for name, words in {'publish': ['version', 'notes'], 'try': ['version'], 'key': [], 'lock': [], 'backup': ['file'], 'restore': ['file']}.items():
        command = commands.add_parser(name)
        command.add_argument('--password', nargs='+', default=[], metavar='FILE', help='instead of a window. For a new one also twice')
        for word in words:
            command.add_argument(word)
    given = parser.parse_args()
    ask.files = given.password
    if given.command == 'publish':
        with open(given.notes, encoding='utf8') as file:
            publish(given.version, file.read())
    elif given.command == 'try':
        make(given.version, 'What is new goes here.', is_real=False)
    elif given.command == 'key':
        password = ask('A new password for the key:', is_new=True)
        new_identity(KEYS)
        lock_folder(KEYS, password)
        print(f'ReleaseCertificate in Info.plist: {fingerprints(read_identity(KEYS)[1])[0]}')
    elif given.command == 'lock':
        lock_folder(KEYS, ask('A new password for the key of MagicPad. Every release will ask for it:', is_new=True))
        print('The key has a password now.')
    elif given.command == 'backup':
        identity(KEYS)
        key, certificate = read_identity(KEYS)
        with open(given.file, 'xb') as file:
            file.write(key + certificate)
        print(f'Saved in {given.file}, with the same password. Keep it somewhere else than on this PC.')
    elif given.command == 'restore':
        if os.path.exists(os.path.join(KEYS, 'key')):
            sys.exit('There is a key already.')
        with open(given.file, 'rb') as file:
            locked, certificate = file.read().split(b'-----BEGIN CERTIFICATE-----')
        unlock(locked, ask('The password of the backup:'))
        save_identity(KEYS, locked, b'-----BEGIN CERTIFICATE-----' + certificate)
        print('Restored. It has the password of the backup.')


if __name__ == '__main__':
    main()
