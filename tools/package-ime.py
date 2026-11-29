#!/usr/bin/env python3
"""Package the Chinese Pinyin dictionary and language model for LibIME.

Download and extract the data into an app-private directory.
"""
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile

ROOT = Path(__file__).resolve().parents[1]
DEST = Path(sys.argv[1] if len(sys.argv) > 1 else ROOT / 'build/ime-runtime').resolve()
PACKAGES = ['libime-data', 'libime-data-language-model']


def download_packages(directory):
    # Desktop CI refreshes indexes with temporary sources. The runner's default
    # sources may name different mirrors, and its installed versions may no
    # longer exist there. Resolve and download against the same private indexes.
    with tempfile.TemporaryDirectory(prefix='rhun-ime-apt-', dir=directory.parent) as tmp:
        work = Path(tmp)
        (work / 'empty').mkdir()
        (work / 'lists/partial').mkdir(parents=True)
        (work / 'archives/partial').mkdir(parents=True)
        sources = work / 'ubuntu.list'
        sources.write_text(
            'deb [signed-by=/usr/share/keyrings/ubuntu-archive-keyring.gpg] '
            'https://archive.ubuntu.com/ubuntu noble main restricted universe multiverse\n'
            'deb [signed-by=/usr/share/keyrings/ubuntu-archive-keyring.gpg] '
            'https://archive.ubuntu.com/ubuntu noble-updates main restricted universe multiverse\n'
            'deb [signed-by=/usr/share/keyrings/ubuntu-archive-keyring.gpg] '
            'https://security.ubuntu.com/ubuntu noble-security main restricted universe multiverse\n')
        config = work / 'apt.conf'
        config.write_text(
            '#clear APT::Update::Pre-Invoke;\n'
            '#clear APT::Update::Post-Invoke;\n'
            '#clear APT::Update::Post-Invoke-Success;\n')
        apt = ['apt-get', '-c', str(config),
               '-o', 'Dir::Etc::SourceList=' + str(sources),
               '-o', 'Dir::Etc::SourceParts=' + str(work / 'empty'),
               '-o', 'Dir::State::lists=' + str(work / 'lists'),
               '-o', 'Dir::State::status=/dev/null',
               '-o', 'Dir::Cache::archives=' + str(work / 'archives'),
               '-o', 'Dir::Cache::pkgcache=', '-o', 'Dir::Cache::srcpkgcache=',
               '-o', 'Acquire::Retries=2', '-o', 'Acquire::http::Timeout=20',
               '-o', 'Acquire::https::Timeout=20']
        subprocess.run([*apt, '--error-on=any', 'update'], check=True)
        subprocess.run([*apt, 'download', *PACKAGES], cwd=directory, check=True)


def main():
    if subprocess.check_output(['dpkg', '--print-architecture'], text=True).strip() != 'amd64':
        raise SystemExit('Chinese Pinyin packaging requires Ubuntu 24.04 amd64.')
    release = Path('/etc/os-release').read_text()
    if 'ID=ubuntu\n' not in release or 'VERSION_ID="24.04"' not in release:
        raise SystemExit('Chinese Pinyin packaging requires Ubuntu 24.04 amd64.')
    DEST.parent.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(prefix='rhun-ime-package-', dir=DEST.parent) as tmp:
        work = Path(tmp)
        debs = work / 'debs'
        debs.mkdir()
        download_packages(debs)
        extracted = work / 'extracted'
        extracted.mkdir()
        for deb in sorted(debs.glob('*.deb')):
            subprocess.run(['dpkg-deb', '-x', str(deb), str(extracted)], check=True)

        runtime = work / 'runtime'
        runtime.mkdir()
        (extracted / 'usr/share/libime/sc.dict').rename(runtime / 'sc.dict')
        (extracted / 'usr/lib/x86_64-linux-gnu/libime/zh_CN.lm').rename(runtime / 'zh_CN.lm')
        shutil.copytree(extracted / 'usr/share/doc', runtime / 'licenses',
                        ignore=shutil.ignore_patterns('changelog*'))
        shutil.copyfile('/usr/share/common-licenses/LGPL-2.1',
                        runtime / 'licenses/LGPL-2.1')
        (runtime / 'README').write_text('Dictionary and language model for rhun’s LibIME Pinyin.\n'
            'Built from Ubuntu 24.04 data packages. See licenses/ for notices.\n')

        old_runtime = work / 'old'
        if DEST.exists():
            DEST.rename(old_runtime)
        try:
            runtime.rename(DEST)
        except OSError:
            if old_runtime.exists():
                old_runtime.rename(DEST)
            raise
    print('Chinese Pinyin data ready at ' + str(DEST))


if __name__ == '__main__':
    main()
