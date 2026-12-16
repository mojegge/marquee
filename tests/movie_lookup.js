const assert = require('node:assert/strict');
const test = require('node:test');
const vm = require('node:vm');
const html = require('node:fs').readFileSync('index.html','utf8');
const section=(start,end)=>html.slice(html.indexOf(start),html.indexOf(end));
const code=section('function directURL','function movieAddonKey')+
 section('function englishStream','function movieConversionEnabled')+
 section('class PlaybackError','async function prepareMovie');
function lookup(enabled){
 const calls=[];
 const context={URL,AbortController,setTimeout,clearTimeout,navigator:{onLine:true,userAgent:'test'},
  location:{protocol:'https:'},auth:{token:'login'},moviePreference:(k,d)=>d,
  norm:v=>v||'',movieConversionEnabled:()=>enabled,
  movieFeed:async()=>{throw Error('Browser request failed')},
  fetch:async(url,opts)=>{
   calls.push(url);
   assert.equal(opts.headers['X-Emby-Token'],'login');
   assert.deepEqual(JSON.parse(opts.body),{film:'tt9362722',config:'realdebrid=fixture'});
   return {ok:true,json:async()=>({streams:[{name:'[RD+] English',url:'https://example.org/movie.mp4'}]})};
  }};
 vm.runInNewContext(code,context);
 const run=()=>context.addonStreams('https://torrentio.strem.fun/realdebrid=fixture/manifest.json',
   'tt9362722',new AbortController().signal,{torrentio:true});
 return {run,calls};
}
test('blocked browser request can recover through authenticated conversion',async()=>{
 const {run,calls}=lookup(true);
 assert.deepEqual(Array.from(await run()),['https://example.org/movie.mp4']);
 assert.deepEqual(calls,['/api/movie/options']);
});
test('disabled compatibility mode keeps private configuration on device',async()=>{
 const {run,calls}=lookup(false);
 await assert.rejects(run(),/compatibility mode/);
 assert.deepEqual(calls,[]);
});

test('exclude 3D releases before ranking, including encoded filenames and retries',async()=>{
 const entries=[
  {name:'[RD+] English 1080p 3D HSBS'},
  {title:'Example.1080p.HOU.English'},
  {description:'English Half Side-by-Side'},
  {behaviorHints:{filename:'Film_1080p_3D.mkv'}},
  {url:'https://example.org/Film%20SBS.mp4'},
  {url:'https://example.org/Film.1080p.mp4',title:'Stereo audio 2.0'}
 ].map((entry,i)=>({name:'[RD+] English',url:'https://example.org/'+i,...entry}));
 const context={URL,AbortController,setTimeout,clearTimeout,navigator:{userAgent:'iPhone'},
  location:{protocol:'https:'},moviePreference:(k,d)=>d,norm:v=>v||'',
  movieFeed:async()=>({streams:entries})};
 vm.runInNewContext(code,context);
 for(const enabled of [false,true]){
  context.movieConversionEnabled=()=>enabled;
  const urls=await context.addonStreams('https://torrentio.strem.fun/manifest.json',
   'tt4633694',new AbortController().signal,{torrentio:true});
  assert.deepEqual(Array.from(urls),['https://example.org/Film.1080p.mp4']);
 }
});

test('native and HLS audio avoid narration and commentary',()=>{
 const pick=vm.runInNewContext(section('function standardAudio','function englishStream')+'standardAudio');
 const main={language:'eng',kind:'main'};
 for(const alt of [{language:'en',kind:'main-desc'},{lang:'en',name:'English AD'},
  {lang:'en',characteristics:'public.accessibility.describes-video'},{label:'English commentary'}]){
  assert.equal(pick([alt,main]),main);
  assert.equal(pick([alt]),undefined);
 }
});

test('Infuse receives only a same-origin movie ticket and optional resume time',()=>{
 const link=vm.runInNewContext(section('function directURL','function movieAddonKey')+
  section('function infuseLink','function offerInfuse')+'infuseLink',{URL,location:{origin:'https://example.org'}});
 const playlist='https://example.org/api/movie/'+'a'.repeat(43)+'/index.m3u8';
 assert.equal(link(playlist+'?private=sensitive#fragment',42.8),
  'infuse://x-callback-url/play?url='+encodeURIComponent(playlist+'?start=42'));
 assert.equal(link(playlist,0),'infuse://x-callback-url/play?url='+encodeURIComponent(playlist));
 for(const url of [playlist.replace('example','other'),playlist.replace('https','http'),
  playlist.replace('example','user:password@example'),'https://example.org/resolve/private'])
  assert.equal(link(url),null);
});

test('blockbusters filter by genre and rolling release dates',()=>{
 const filter=vm.runInNewContext(section('function collectionMovies','function showCollection')+'collectionMovies');
 const rows=JSON.parse(section('function showCollection','function setupMovies').split('const rows=')[1].split('];')[0]+']');
 assert.equal(new Set(rows.map(r=>r[0])).size,rows.length);
 const films=filter(rows,'Action',new Date('2026-12-16'));
 assert.ok(films.some(f=>f.id==='tt4633694'&&f.collection));
 assert.ok(films.every(f=>rows.find(r=>r[0]===f.id)[3].includes('Action')));
 assert.equal(filter(rows,'',new Date('2043-01-01')).length,0);
 assert.equal(filter(rows,'',new Date('2010-01-01')).length,0);
});

test('convert timed English subtitles to browser cues',()=>{
 const convert=vm.runInNewContext(section('function englishVtt','async function collectionCaptions')+'englishVtt');
 assert.equal(convert('invalid'),'');
 assert.equal(convert('1\r\n00:00:01,200 --> 00:00:02,500\r\nHello'),'WEBVTT\n\n1\n00:00:01.200 --> 00:00:02.500\nHello');
});

test('live catalogue supports pagination, genre, year and precise IMDb searches',()=>{
 const {browseUrl,movieImdbId}=vm.runInNewContext(section('function movieImdbId','function browseMovies')+'({browseUrl,movieImdbId})');
 assert.equal(new URL(browseUrl('',0)).pathname,'/catalog/movie/top.json');
 assert.equal(new URL(browseUrl('Sci-Fi',50)).pathname,'/catalog/movie/top/genre=Sci-Fi&skip=50.json');
 assert.equal(new URL(browseUrl('1930',0)).pathname,'/catalog/movie/year/genre=1930.json');
 assert.equal(movieImdbId('https://www.imdb.com/title/tt4633694/?ref_=abc'),'tt4633694');
 assert.equal(movieImdbId('TT0000001'),'tt0000001');
 assert.equal(movieImdbId('https://example.org/title/tt4633694/'),undefined);
});

test('series browse and episode order keep specials separate',()=>{
 const url=vm.runInNewContext(section('function browseUrl','function browseMovies')+'browseUrl');
 assert.equal(new URL(url('Drama',50,'series')).pathname,'/catalog/series/top/genre=Drama&skip=50.json');
 const list=vm.runInNewContext(section('function episodeList','async function onlineSeries')+'episodeList');
 const eps=list([{season:0,episode:1},{season:1,episode:2},{season:1,episode:1},{season:2}]);
 assert.deepEqual(eps.map(x=>[x.season,x.episode]),[[1,1],[1,2],[0,1]]);
});
