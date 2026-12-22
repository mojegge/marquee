"""Resolve NAS import destinations from the authenticated Jellyfin user."""
import json
import re
from pathlib import Path


def destination(root, uid, config='/app/data/private-music.json'):
    uid = uid.replace('-', '').lower()
    if not re.fullmatch('[0-9a-z_]{1,64}', uid):
        raise ValueError('Invalid account')
    parent = Path(root) / '.marquee-users'
    personal = parent / uid
    try:
        private = json.loads(Path(config).read_text())
    except FileNotFoundError:
        private = []
    if uid in private or personal.exists():
        if (parent.is_symlink() or personal.is_symlink() or not personal.is_dir()
                or not (parent / '.ignore').is_file()):
            raise RuntimeError('Personal music storage unavailable')
        return str(personal)
    return root


def recent(jobs, uid):
    mine = [j for (owner, _), j in jobs.items() if owner == uid]
    return sorted(mine, key=lambda j: -j['at'])[:50]
