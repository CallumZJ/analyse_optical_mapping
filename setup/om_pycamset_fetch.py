#!/usr/bin/env python3
'''
Fetch a pyCamSet source tree for the setup scripts
Collin Snitchler
27.11.2026

Run by setup_python.ps1 and setup_python.sh with the new environment's Python
(standard library only):

    python -I om_pycamset_fetch.py --dest <folder> --repo <GitHub URL> --ref <commit or branch>

A git clone when git is on the PATH, else the GitHub archive of that ref.
A folder this script did not make is never changed. The last line printed
is "OM_PYCAMSET_FETCH {json}"; the exit code is 0 on success, 1 otherwise.
'''
from __future__ import annotations

import argparse
import json
import shutil
import subprocess
import sys
import tarfile
import tempfile
import urllib.request
from pathlib import Path

MARKER = 'PYCAMSET_COMMIT.txt'


def say(text: str) -> None:
    print(text, flush=True)


def git(*args: str, cwd: Path | None = None) -> str:
    # check=True: a failed git command stops the fetch with its own message
    out = subprocess.run(['git', *args], cwd=cwd, check=True, capture_output=True, text=True,
                         encoding='utf-8', errors='replace')
    return out.stdout.strip()


def have_git() -> bool:
    return shutil.which('git') is not None


def fetch_with_git(dest: Path, repo: str, ref: str) -> str:
    if not (dest / '.git').exists():
        say(f'Cloning {repo} into {dest}')
        git('clone', '--quiet', '--filter=blob:none', '--no-checkout', repo, str(dest))
    elif git('status', '--porcelain', cwd=dest):
        raise RuntimeError(f'{dest} has local changes; commit or remove them, or set OM_PYCAMSET_SOURCE to use it as it is.')
    say(f'Checking out {ref}')
    # fetching the ref by URL works for a commit and for a branch, whatever the clone's own remote is
    git('fetch', '--quiet', repo, ref, cwd=dest)
    git('checkout', '--quiet', '--detach', 'FETCH_HEAD', cwd=dest)
    return git('rev-parse', 'HEAD', cwd=dest)


def archive_url(repo: str, ref: str) -> str:
    base = repo.rstrip('/')
    if base.endswith('.git'):
        base = base[:-4]
    if not base.startswith('https://github.com/'):
        raise RuntimeError(f'Without git only a GitHub repository can be fetched (not {repo}); install git and run again.')
    return f'{base}/archive/{ref}.tar.gz'


def long_path(p: Path) -> Path:
    # Windows: the extended-length form, as an archive's paths can pass the 260-character limit
    prefix = '\\\\?\\'
    if sys.platform == 'win32' and not str(p).startswith(prefix):
        return Path(prefix + str(p.resolve()))
    return p


def fetch_archive(dest: Path, repo: str, ref: str) -> str:
    if dest.exists():
        if not (dest / MARKER).is_file():
            raise RuntimeError(f'{dest} exists and was not made by this setup; remove it, or set OM_PYCAMSET_SOURCE to use it.')
        old = (dest / MARKER).read_text(encoding='utf-8').split()
        if old and old[0] == ref:
            say(f'{dest} is already at {ref}')
            return ref
    url = archive_url(repo, ref)
    say(f'Downloading {url} (git was not found)')
    dest.parent.mkdir(parents=True, exist_ok=True)
    tmp = long_path(Path(tempfile.mkdtemp(prefix='t', dir=dest.parent)))
    try:
        tar_path = tmp / 'pycamset.tar.gz'
        with urllib.request.urlopen(url, timeout=120) as resp, open(tar_path, 'wb') as fh:
            shutil.copyfileobj(resp, fh)
        out = tmp / 'x'
        with tarfile.open(tar_path, 'r:gz') as tf:
            # GitHub's archives carry the commit in the pax header comment
            commit = (tf.pax_headers or {}).get('comment', '').strip()
            # files and folders only, each kept inside out (no absolute paths, no "..");
            # written one by one, so that the extended-length form holds on Windows
            for m in tf.getmembers():
                parts = [p for p in m.name.replace('\\', '/').split('/') if p not in ('', '.')]
                if m.name.startswith('/') or '..' in parts or (parts and ':' in parts[0]):
                    raise RuntimeError(f'Unsafe path in the archive: {m.name}')
                if not parts:
                    continue
                target = out.joinpath(*parts)
                if m.isdir():
                    target.mkdir(parents=True, exist_ok=True)
                elif m.isfile():
                    target.parent.mkdir(parents=True, exist_ok=True)
                    with tf.extractfile(m) as src, open(target, 'wb') as dst:
                        shutil.copyfileobj(src, dst)
        tops = [p for p in out.iterdir() if p.is_dir()]
        if len(tops) != 1 or not (tops[0] / 'pyCamSet').is_dir():
            raise RuntimeError(f'The archive from {url} does not hold one pyCamSet tree.')
        if dest.exists():
            shutil.rmtree(long_path(dest))
        tops[0].rename(long_path(dest))
    finally:
        shutil.rmtree(tmp, ignore_errors=True)
    commit = commit or ref
    (dest / MARKER).write_text(f'{commit}\nref {ref}\nrepository {repo}\n', encoding='utf-8')
    return commit


def main(argv=None) -> int:
    ap = argparse.ArgumentParser(description='Fetch a pyCamSet source tree.')
    ap.add_argument('--dest', required=True)
    ap.add_argument('--repo', required=True)
    ap.add_argument('--ref', required=True)
    a = ap.parse_args(argv)
    dest = Path(a.dest).resolve()
    result = {'path': str(dest), 'commit': '', 'how': ''}
    try:
        if have_git():
            if dest.exists() and not (dest / '.git').exists() and not (dest / MARKER).is_file():
                raise RuntimeError(f'{dest} exists and was not made by this setup; remove it, or set OM_PYCAMSET_SOURCE to use it.')
            if (dest / MARKER).is_file():
                # an archive tree from an earlier run without git: replaced by a clone
                shutil.rmtree(long_path(dest))
            result['commit'] = fetch_with_git(dest, a.repo, a.ref)
            result['how'] = 'git'
        else:
            result['commit'] = fetch_archive(dest, a.repo, a.ref)
            result['how'] = 'archive'
        if not (dest / 'pyCamSet').is_dir():
            raise RuntimeError(f'{dest} has no pyCamSet package folder.')
    except (RuntimeError, OSError, subprocess.CalledProcessError) as exc:
        detail = exc.stderr.strip() if isinstance(exc, subprocess.CalledProcessError) and exc.stderr else str(exc)
        say(f'pyCamSet could not be fetched: {detail}')
        result['error'] = detail
        say('OM_PYCAMSET_FETCH ' + json.dumps(result))
        return 1
    say(f'pyCamSet {result["commit"]} is in {dest}')
    say('OM_PYCAMSET_FETCH ' + json.dumps(result))
    return 0


if __name__ == '__main__':
    sys.exit(main())
