// Writes Marquee/Collections.json from the lists at the top of the website's collections.js, so both show the same ones.
// Run from the repo root after changing them: node ios/collections.mjs
import {readFileSync, writeFileSync} from 'node:fs';
const src = readFileSync('collections.js', 'utf8'), start = src.indexOf('const COL_FILMS='), end = src.indexOf('`;', src.indexOf('const COL_MORE=')) + 2;
const [films, sets, more] = new Function(src.slice(start, end) + ';return [COL_FILMS, COL_SETS, COL_MORE]')();
const lines = s => s.trim().split('\n').map(l => l.split('|'));
writeFileSync('ios/Marquee/Collections.json', JSON.stringify({
  films: lines(films).map(([name, year, imdb]) => ({name, year: +year, imdb})),
  sets: sets.map(s => ({id: s.id, name: s.name, also: s.also, orders: s.orders.map(([name, list]) => ({name, films: list.split('|')}))})),
  more: lines(more).map(([name, ids]) => ({name, films: ids.split(' ')})),
}, null, 0) + '\n');
