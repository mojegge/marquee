"""In-memory, user-scoped catalogue imports. Keep tokens out of progress data."""
import re
import threading
import time

_batches = {}
_lock = threading.Lock()


def collect(kind, ident, catalog, state):
    data = catalog(kind, ident)
    state['partial'] = bool(data.get('partial'))
    tracks = {}
    releases = list(dict.fromkeys(r['id'] for r in data['albums'] + data['singles']))
    state['releases'] = len(releases)
    for release in releases:
        if state['cancel']:
            return []
        try:
            album = catalog('album', release)
            if not album['tracks'] or album.get('partial'):
                state['partial'] = True
            for t in album['tracks']:
                tracks.setdefault(t['videoId'], t)
        except Exception:
            state['partial'] = True
        state['checked'] += 1
    for t in data['tracks']:
        tracks.setdefault(t['videoId'], t)
    return [t for vid,t in tracks.items() if re.fullmatch(r'[\w-]{11}', vid)]


def run(state, kind, ident, catalog, add, refresh):
    try:
        tracks = collect(kind, ident, catalog, state)
        if state['cancel']:
            return
        if not tracks:
            state['phase'] = 'error'
            return
        state.update(phase='saving', total=len(tracks), saving=time.time())
        for track in tracks:
            if state['cancel']:
                break
            track = dict(track)
            state['track'] = track['title']
            try:
                outcome = add(track)
            except Exception:
                outcome = 'failed'
            if outcome == 'failed' and not state['cancel']:
                # A second attempt handles short upstream failures without
                # restarting an entire discography or looping indefinitely.
                track['retry'] = True
                time.sleep(2)
                if not state['cancel']:
                    try:
                        outcome = add(track)
                    except Exception:
                        outcome = 'failed'
            if outcome == 'failed':
                state.setdefault('failures', []).append(dict(title=track['title'], reason=reason(track.get('error',''))))
            state[outcome] += 1
            state['processed'] += 1
        state['phase'] = 'done'
    except Exception:
        state['phase'] = 'error'
    finally:
        if state['cancel']:
            state['phase'] = 'stopped'
        state.update(end=time.time(), track='')
        if state['saved']:
            refresh()


def request(key, action, catalog, add, refresh):
    with _lock:
        s = _batches.get(key)
        if action == 'start' and (not s or s.get('end')):
            if any(k[0] == key[0] and not b.get('end') for k,b in _batches.items()):
                return {'error':'Another NAS import is running. Finish or stop it first.'}, 409
            s = _batches[key] = dict(phase='checking', start=time.time(), checked=0,
                releases=0, total=0, processed=0, saved=0, skipped=0, failed=0, cancel=False)
            threading.Thread(target=run, args=(s,*key[1:],catalog,add,refresh), daemon=True).start()
        if not s:
            return {}, 200
        if action == 'stop' and not s.get('end'):
            s['cancel'] = True
        status = s.copy()
    now = status.get('end') or time.time()
    status['elapsed'] = int(now - status['start'])
    if status['phase'] == 'saving' and status['saved']:
        status['eta'] = round((now-status['saving']) * (status['total']-status['processed']) / max(1,status['processed']))
    return status, 200


def alternate(track, results):
    def key(text):
        return ''.join(c for c in (text or '').casefold() if c.isalnum())
    if not track.get('artists') or not track.get('duration'):
        return None
    for row in results:
        if (row.get('videoId') != track['videoId'] and re.fullmatch(r'[\w-]{11}', row.get('videoId') or '')
                and bool(row.get('explicit')) == bool(track.get('explicit'))
                and bool(row.get('clean')) == bool(track.get('clean'))
                and key(row.get('title')) == key(track['title'])
                and key(track['artists'][0]) in {key(a) for a in row.get('artists', [])}
                and abs((row.get('duration') or 0) - track['duration']) <= 4):
            return row['videoId']


def reason(message):
    text = message.lower()
    for term, label in [('permission denied', 'NAS write denied'), ('no space left', 'NAS full'),
                        ('storage unavailable', 'Music folder unavailable'), ('403', 'Source refused access'),
                        ('sign in', 'Source requires sign-in'), ('unavailable', 'Recording unavailable'),
                        ('timed out', 'Source timed out'), ('format', 'Audio format unavailable'),
                        ('missing audio', 'Audio file missing')]:
        if term in text:
            return label
    return 'Could not save audio'
