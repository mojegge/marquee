// Run with node tests/movie_buffer.js from the project root.
const assert = require('node:assert/strict');
const fs = require('node:fs');
const vm = require('node:vm');
const html = fs.readFileSync('index.html','utf8');
const source = html.slice(html.indexOf('function monitorMovieBuffer'),html.indexOf('function playDirect('));
function setup(){
 const vid = Object.assign(new EventTarget(), {currentTime: 17, readyState: 2});
 const session = {}, timers = new Map(), changes = [];
 let now = 100000;
 const sandbox = {
  V:session, Date:{now:()=>now},
  setTimeout(fn,ms){timers.set(fn,now+ms);return fn},
  clearTimeout(fn){timers.delete(fn)}
 };
 vm.runInNewContext(source,sandbox);
 sandbox.monitorMovieBuffer(vid,session,t=>changes.push(t));
 function tick(ms){
  const end=now+ms;
  for(const [fn,due] of timers)if(due<=end){now=due;timers.delete(fn);fn()}
  now=end;
 }
 return {send:name=>vid.dispatchEvent(new Event(name)),tick,changes,vid,sandbox};
}
{
 const {send,tick,changes}=setup();
 send('waiting');tick(10000);
 assert.deepEqual(changes,[]);
 send('playing');send('waiting');tick(5999);
 assert.deepEqual(changes,[]);
 tick(1);send('playing');send('waiting');tick(9000);
 assert.deepEqual(changes,[17]);
}
{
 const {send,tick,changes}=setup();
 send('playing');send('waiting');tick(2500);send('playing');tick(5000);
 send('waiting');tick(2000);
 assert.deepEqual(changes,[17]);
}
for(const event of ['pause','seeking','ended','error','emptied','playing']){
 const {send,tick,changes}=setup();
 send('playing');send('waiting');tick(500);send(event);tick(10000);
 assert.deepEqual(changes,[]);
}
{
 const {send,tick,changes,sandbox}=setup();
 send('playing');send('waiting');tick(2000);sandbox.V=null;tick(5000);
 assert.deepEqual(changes,[]);
}
console.log('Buffer timing and cancellation passed');

// Direct startup should allow extra decode time once metadata has arrived.
for(const hasData of [true,false]){
 const vid=Object.assign(new EventTarget(),{readyState:hasData?1:0,buffered:{length:0}});
 const failures=[],scheduled=[];
 const session={fail:reason=>failures.push(reason)};
 const context={V:session,document:{hidden:false},clearTimeout(){},
  setTimeout(fn,delay){scheduled.push({fn,delay})}};
 vm.runInNewContext(html.slice(html.indexOf('function watchDirectStartup'),html.indexOf('class PlaybackError')),context);
 context.watchDirectStartup(vid,session);
 assert.equal(scheduled[0].delay,7000);
 scheduled.shift().fn();
 assert.equal(failures.length,hasData?0:1);
 if(hasData){
  assert.equal(scheduled[0].delay,10000);
  vid.dispatchEvent(new Event('playing'));
  scheduled.shift().fn();
  assert.equal(failures.length,0);
 }
}
