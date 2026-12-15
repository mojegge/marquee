// Run with node tests/movie_connection.js from the project root.
const assert = require('node:assert/strict');
const fs = require('node:fs');
const test = require('node:test');
const vm = require('node:vm');

const html = fs.readFileSync('index.html', 'utf8');
const storageCode = html.slice(html.indexOf('const S={'), html.indexOf('let devId='));
const addonCode = html.slice(html.indexOf('function directURL('), html.indexOf('function moviePreference('));
const rawToken = 'fixture-token-for-testing-only';
const manifest = 'https://torrentio.strem.fun/realdebrid=' + rawToken + '/manifest.json';

function storage() {
 const entries = new Map();
 return {
  getItem: key => entries.get(key) ?? null,
  setItem: (key, value) => entries.set(key, String(value)),
  removeItem: key => entries.delete(key)
 };
}

function openTab(localStorage, userId = 'alice', server = 'home') {
 const tab = {URL, localStorage, sessionStorage: storage(), auth: {userId, servers: [server]}, U: () => userId};
 vm.runInNewContext(storageCode + addonCode, tab);
 return tab;
}

test('a new tab restores the entry and resolves the same playback URL', () => {
 const device = storage();
 openTab(device).saveMovieAddon(rawToken);
 const next = openTab(device);
 assert.equal(next.savedMovieAddon(), rawToken);
 assert.equal(next.movieAddonURL().href, manifest);
 const custom = 'stremio://addon.example/quality=high/manifest.json';
 next.saveMovieAddon(custom);
 assert.equal(openTab(device).savedMovieAddon(), custom);
 assert.equal(openTab(device).movieAddonURL().href, custom.replace('stremio:', 'https:'));
});

test('a legacy tab migrates once and cannot restore a cleared credential', () => {
 const device = storage(), first = openTab(device), older = openTab(device);
 for (const tab of [first, older]) tab.sessionStorage.setItem('movieAddon:alice', manifest);
 assert.equal(first.savedMovieAddon(), manifest);
 assert.equal(first.sessionStorage.getItem('movieAddon:alice'), null);
 assert.equal(openTab(device).savedMovieAddon(), manifest);
 first.saveMovieAddon('');
 assert.equal(older.savedMovieAddon(), '');
 assert.equal(older.sessionStorage.getItem('movieAddon:alice'), null);
 assert.equal(openTab(device).movieAddonURL(), undefined);
});

test('saving and forgetting are scoped to the account and server', () => {
 const device = storage(), a = openTab(device), b = openTab(device, 'bob');
 a.saveMovieAddon(rawToken);
 assert.equal(b.savedMovieAddon(), '');
 assert.equal(openTab(device, 'alice', 'other-server').savedMovieAddon(), '');
 b.saveMovieAddon(manifest);
 a.saveMovieAddon('');
 assert.equal(b.savedMovieAddon(), manifest);
});
