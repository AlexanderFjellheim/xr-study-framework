#!/usr/bin/env python3
"""Delete selected recordings locally and, when requested, on their source Quest."""
import argparse
import json
from pathlib import Path
import re
import shutil
import subprocess
from sync_quest import recording_source

FILES = ('metadata.json', 'samples.bin', 'events.jsonl', 'summary.json')
ROOTS = ('study_data', 'arcade_data', 'study_inspection_import')
PACKAGE = 'com.example.xr_study_framework'


def deletion_plan(userdata, selected):
    roots = [(userdata / name).resolve() for name in ROOTS]
    keys = set()
    for value in selected:
        path = Path(value).resolve()
        if not any(root in path.parents for root in roots) or not (path / 'metadata.json').is_file():
            raise ValueError(f'Not a recording in this review library: {path}')
        keys.add(recording_source(path))
    copies, remote = [], {}
    for root in roots:
        for meta in root.rglob('metadata.json') if root.exists() else []:
            path = meta.parent
            if path.is_symlink() or root not in path.resolve().parents:
                continue
            key = recording_source(path)
            if key not in keys:
                continue
            copies.append(path)
            serial, relative = key
            if serial:
                if not re.fullmatch(r'[\w.:-]+', serial) or not re.fullmatch(r'(study_data|arcade_data)/[\w.-]+', relative):
                    raise ValueError('Unsafe Quest recording path: ' + str(path))
                remote[key] = path
    return copies, remote


def delete(userdata, selected, quest=False, adb='adb'):
    copies, remote = deletion_plan(userdata, selected)
    if quest:
        # Validate every original before deleting anything. Size and metadata
        # checks detect an updated attempt; they are not byte-for-byte checks.
        for (serial, relative), path in remote.items():
            command = [adb, '-s', serial, 'shell', 'run-as', PACKAGE]
            exists = subprocess.run(command + ['test', '-d', 'files/' + relative], capture_output=True)
            if exists.returncode:
                subprocess.run(command + ['test', '-d', 'files'], check=True, capture_output=True)
                continue
            result = subprocess.run(command + ['cat', 'files/' + relative + '/metadata.json'], check=True, capture_output=True, text=True)
            if json.loads(result.stdout) != json.loads((path / 'metadata.json').read_text()):
                raise ValueError('Quest attempt changed; sync and inspect it first: ' + relative)
            for name in FILES:
                local = path / name
                result = subprocess.run(command + ['stat', '-c', '%s', 'files/' + relative + '/' + name], capture_output=True, text=True)
                if result.returncode:
                    # Distinguish absent files from a disconnected device.
                    subprocess.run(command + ['test', '!', '-e', 'files/' + relative + '/' + name], check=True, capture_output=True)
                actual = int(result.stdout.strip()) if result.returncode == 0 else None
                if actual != (local.stat().st_size if local.exists() else None):
                    raise ValueError('Quest attempt changed; sync and inspect it first: ' + relative)
        for serial, relative in remote:
            subprocess.run([adb, '-s', serial, 'shell', 'run-as', PACKAGE, 'rm', '-rf', 'files/' + relative], check=True, capture_output=True)
    for path in copies:
        shutil.rmtree(path)
    return len(copies), len(remote) if quest else 0


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--userdata', type=Path, required=True)
    parser.add_argument('--quest', action='store_true')
    parser.add_argument('--adb', default=shutil.which('adb') or str(Path.home() / 'Android/Sdk/platform-tools/adb'))
    parser.add_argument('paths', nargs='+')
    args = parser.parse_args()
    try:
        local, remote = delete(args.userdata, args.paths, args.quest, args.adb)
        print(f'Deleted {local} desktop copies; {remote} Quest originals removed or already absent.')
    except (OSError, ValueError, subprocess.SubprocessError) as error:
        raise SystemExit(str(error))
