#!/usr/bin/env python3
"""Copy Quest recordings into a desktop library, one folder per device."""
import argparse
import json
import os
from pathlib import Path, PurePosixPath
import re
import shutil
import subprocess
import tarfile
import tempfile
import time


def default_library():
    return Path(os.environ.get('XDG_DATA_HOME', Path.home() / '.local/share')) / 'godot/app_userdata/xr study framework/study_inspection_import'


def recording_source(path):
    """Return the device and original relative path, or the local absolute path."""
    path = Path(path).resolve()
    for parent in path.parents:
        manifest = parent / 'import_manifest.json'
        if manifest.is_file():
            info = json.loads(manifest.read_text())
            if info.get('source') == 'quest':
                return info['device_serial'], path.relative_to(parent).as_posix()
    return '', str(path)


def import_archive(archive, library, serial):
    if not re.fullmatch(r'[\w.:-]+', serial):
        raise ValueError('Invalid device serial')
    destination = Path(library) / 'quest' / serial.replace(':', '_')
    destination.parent.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(prefix='.incoming-', dir=destination.parent) as temporary:
        staging = Path(temporary)
        files = set()
        with (tarfile.open(fileobj=archive) if hasattr(archive, 'read') else tarfile.open(archive)) as bundle:
            for member in bundle:
                name = PurePosixPath(member.name)
                if name.is_absolute() or '..' in name.parts or not name.parts or name.parts[0] not in {'study_data', 'arcade_data'}:
                    raise ValueError(f'Unsafe archive member: {member.name}')
                if member.isdir():
                    continue
                if not member.isfile():
                    raise ValueError(f'Unsupported archive member: {member.name}')
                relative = str(name)
                if relative in files:
                    raise ValueError(f'Duplicate archive member: {member.name}')
                target = staging / relative
                target.parent.mkdir(parents=True, exist_ok=True)
                with bundle.extractfile(member) as source, target.open('wb') as output:
                    shutil.copyfileobj(source, output)
                files.add(relative)
        if not files:
            raise ValueError('Quest archive has no study files')
        manifest = destination / 'import_manifest.json'
        for relative in files:
            target = destination / relative
            if not destination.resolve() in target.resolve().parents:
                raise ValueError(f'Import path leaves the library: {relative}')
        for relative in files:
            target = destination / relative
            target.parent.mkdir(parents=True, exist_ok=True)
            os.replace(staging / relative, target)
        destination.mkdir(parents=True, exist_ok=True)
        info = dict(source='quest', device_serial=serial, imported_unix_time=time.time())
        pending = staging / 'manifest.json'
        pending.write_text(json.dumps(info, indent=2) + '\n')
        os.replace(pending, manifest)
    return destination


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--library', type=Path, default=default_library())
    parser.add_argument('--serial')
    parser.add_argument('--archive', type=Path, help='Import an existing tar instead of using ADB')
    parser.add_argument('--adb', default=shutil.which('adb') or str(Path.home() / 'Android/Sdk/platform-tools/adb'))
    args = parser.parse_args()
    serial = args.serial
    if args.archive:
        destination = import_archive(args.archive, args.library, serial or 'archive')
    else:
        devices = subprocess.run([args.adb, 'devices'], check=True, capture_output=True, text=True, timeout=20)
        connected = [line.split()[0] for line in devices.stdout.splitlines()[1:] if len(line.split()) >= 2 and line.split()[1] == 'device']
        if serial is None:
            if len(connected) != 1:
                raise ValueError('Connect and authorize one Quest, or specify --serial. Available devices: ' + ', '.join(connected))
            serial = connected[0]
        listing = subprocess.run([args.adb, '-s', serial, 'exec-out', 'run-as',
                                  'com.example.xr_study_framework', 'ls', '-1', 'files'],
                                 check=True, capture_output=True, text=True, timeout=20)
        roots = [name for name in ('study_data', 'arcade_data') if name in listing.stdout.splitlines()]
        if not roots:
            raise ValueError('Quest has no study or arcade recordings yet')
        with tempfile.TemporaryFile() as archive:
            subprocess.run([args.adb, '-s', serial, 'exec-out', 'run-as', 'com.example.xr_study_framework',
                            'tar', '-cf', '-', '-C', 'files', *roots], stdout=archive, check=True, timeout=180)
            archive.seek(0)
            destination = import_archive(archive, args.library, serial)
    print('Imported: ' + str(destination))
    print('Stop recording before syncing. Quest originals are unchanged.')


if __name__ == '__main__':
    try:
        main()
    except (OSError, ValueError, subprocess.SubprocessError, tarfile.TarError) as error:
        raise SystemExit(str(error))
