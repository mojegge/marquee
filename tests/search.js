// Run with node --test tests/search.js from the project root.
const assert = require('node:assert/strict');
const fs = require('node:fs');
const test = require('node:test');
const vm = require('node:vm');

const html = fs.readFileSync('index.html', 'utf8');
const code = html.slice(html.indexOf('const fold='), html.indexOf('let songIndex=null'));
const box = {};
vm.runInNewContext(code + ';this.searchIndex=searchIndex;this.indexEntry=indexEntry', box);

const song = (Name, artist, Album = '', extra = {}) => ({Type: 'Audio', Name, Artists: artist.split(', '), Album, ...extra});
const index = [
 song('Lucid Dreams', 'Juice WRLD', 'Goodbye & Good Riddance'),
 song('All Girls Are the Same', 'Juice WRLD', 'Goodbye & Good Riddance'),
 song("Who Said Goons Don't Cry?", 'Nino Uptown', 'Antisocial'),
 song('Dreams', 'Someone Else', 'Other'),
 song('A$AP Forever', 'A$AP Rocky', 'Testing'),
 song('Agora Hills', 'Doja Cat', 'Scarlet'),
 song('EARFQUAKE', 'Tyler, The Creator', 'IGOR'),
 song('Déjà Vu', 'Beyoncé', "B'Day"),
 {Type: 'MusicArtist', Name: 'Juice WRLD'},
 {Type: 'MusicAlbum', Name: 'Goodbye & Good Riddance', AlbumArtist: 'Juice WRLD'},
 {Type: 'Movie', Name: 'Dream Scenario'}
].map(box.indexEntry);
const first = q => box.searchIndex(index, q)[0]?.it.Name;

for (const [q, want] of [
 ['lucid dreams', 'Lucid Dreams'], ['juice wrld lucid dreams', 'Lucid Dreams'], ['lucid dreams by juice wrld', 'Lucid Dreams'],
 ['lucid juice', 'Lucid Dreams'], ['luciddreams', 'Lucid Dreams'], ['lucd dreams', 'Lucid Dreams'], ['lucid draems', 'Lucid Dreams'],
 ['goons dont cry', "Who Said Goons Don't Cry?"], ['asap forever', 'A$AP Forever'], ['earthquake tyler', 'EARFQUAKE'],
 ['deja vu', 'Déjà Vu'], ['juice wrld', 'Juice WRLD'], ['juice world', 'Juice WRLD'], ['goodbye and good riddance', 'Goodbye & Good Riddance'],
 ['dreams', 'Dreams'], ['all girls', 'All Girls Are the Same'], ['the', 'All Girls Are the Same']
]) test(q, () => assert.equal(first(q), want));

test('nonsense finds nothing', () => assert.equal(box.searchIndex(index, 'zzqqxx').length, 0));
test('an unrelated word does not drag in everything', () => assert.equal(box.searchIndex(index, 'lucid banana').length, 0));
