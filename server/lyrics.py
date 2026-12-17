"""Plain lyrics fallback for exact artist and title matches."""
import json
import re
import urllib.parse
import urllib.request
from html.parser import HTMLParser


class Verses(HTMLParser):
    def __init__(self):
        super().__init__()
        self.depth = 0
        self.parts = []

    def handle_starttag(self, tag, attrs):
        if tag == 'div':
            if self.depth or dict(attrs).get('data-lyrics-container') == 'true':
                self.depth += 1
        if self.depth and tag == 'br':
            self.parts.append('\n')

    def handle_endtag(self, tag):
        if tag == 'div' and self.depth:
            self.depth -= 1
            if not self.depth:
                self.parts.append('\n')

    def handle_data(self, data):
        if self.depth:
            self.parts.append(data)


def key(value):
    return ''.join(x for x in value.casefold() if x.isalnum())


class NoRedirect(urllib.request.HTTPRedirectHandler):
    def redirect_request(self, *args):
        return None


def read(url):
    req = urllib.request.Request(url, headers={'User-Agent': 'Marquee/1.0'})
    with urllib.request.build_opener(NoRedirect()).open(req, timeout=3) as response:
        return response.read(3000000).decode('utf8', 'replace')


def credits(name):
    return {key(part) for part in re.split(r'\s*(?:&|,|\bfeat\.?\s|\bft\.?\s)\s*|\s+(?:x|and)\s+', name, flags=re.I) if key(part)}


def genius(title, artist, featured=''):
    if not key(title) or not key(artist):
        return {}
    expected = credits(artist) | credits(featured)
    query = urllib.parse.urlencode({'q': ' '.join(filter(None, [artist, featured, title]))})
    data = json.loads(read('https://genius.com/api/search/multi?' + query))
    candidates = {}
    for section in data['response']['sections']:
        for hit in section.get('hits', []):
            if hit.get('type') != 'song':
                continue
            song = hit['result']
            primary = song['primary_artist']['name']
            actual = credits(primary) | credits(song.get('artist_names') or '')
            for guest in (song.get('primary_artists') or []) + (song.get('featured_artists') or []):
                actual.update(credits(guest['name']))
            if not (expected and expected <= actual) and not (not featured and key(primary) == key(artist)):
                continue
            name = song['title']
            # Accept a parenthetical alternate title, never a version change.
            alias = re.fullmatch(r'(.+?)\s*\(([^()]+)\)', name)
            names = {key(name)}
            if alias and not re.search(r'remix|version|live|demo|sped|slowed|acoustic|edit|mix|freestyle', alias[2], re.I):
                names.add(key(alias[2]))
                names.add(key(alias[1]))
            url = song.get('url', '')
            # Some libraries identify a remix solely by its guest credits.
            remix = (bool(credits(featured) - credits(artist)) and actual == expected
                     and key(name) == key(title) + 'remix')
            if key(title) not in names and not remix:
                continue
            if re.fullmatch(r'https://genius\.com/[\w%-]+-lyrics', url):
                candidates[url] = int(remix)
    for url in sorted(candidates, key=candidates.get)[:2]:
        parser = Verses()
        parser.feed(read(url))
        lines = [x.strip() for x in ''.join(parser.parts).splitlines() if x.strip()]
        if len(lines) >= 3:
            return {'lines': lines, 'url': url}
    return {}
