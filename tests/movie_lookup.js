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
