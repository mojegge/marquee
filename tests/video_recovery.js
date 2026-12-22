const test=require('node:test'),assert=require('node:assert/strict');
const vm=require('node:vm'),html=require('node:fs').readFileSync('index.html','utf8');
function setup(playVideo){
 const V={id:'movie',opts:{burn:true},curAudio:2,curSub:4,startSec:14};
 const vid={currentTime:55,isConnected:true};
 const context={V,vid,playVideo,vTime:v=>v.currentTime,AbortController,setTimeout,clearTimeout,retries:0};
 vm.runInNewContext(html.slice(html.indexOf('function jellyfinRecovery'),html.indexOf('async function playVideo('))+
 'this.auto=jellyfinRecovery(V,vid,()=>retries++)',context);
 return context;
}
test('limited retries keep time, audio and subtitles',async()=>{
 const calls=[];
 const c=setup(async(id,t,o)=>{calls.push([id,t,o.audio,o.sub,o.burn,o.maxRetryRate]);throw Error()});
 await c.auto.restart();
 assert.deepEqual(calls,[4000000,2000000].map(rate=>['movie',550000000,2,4,true,rate]));
 assert.equal(c.retries,1);
});
test('resuming cancels outstanding recovery and ignores duplicate errors',async()=>{
 let signal,count=0;
 const c=setup((id,t,o)=>new Promise(resolve=>{
  count++;signal=o.retrySignal;signal.addEventListener('abort',resolve);
 }));
 const pending=c.auto.restart();
 await c.auto.restart();
 c.auto.playing();
 await pending;
 assert.equal(count,1);assert(signal.aborted);assert.equal(c.retries,0);
});
test('startup uses requested time, stops when session changes',async()=>{
 let pos;
 const c=setup(async(id,t)=>{pos=t;c.V=null});
 c.vid.currentTime=0;
 await c.auto.restart();
 assert.equal(pos,140000000);assert.equal(c.retries,0);
});
test('silent freezes trigger recovery, pauses do not, offline resumes once',()=>{
 let now=0,tick,count=0;
 const vid={currentTime:20,isConnected:true,paused:true,restartStream(){count++}};
 const window=new EventTarget(),V={},navigator={onLine:true};
 const context={V,vid,window,navigator,Date:{now:()=>now},setInterval(fn){tick=fn},clearInterval(){}};
 vm.runInNewContext(html.slice(html.indexOf('function guardJellyfinStream'),html.indexOf('function jellyfinRecovery'))+
 'this.guard=guardJellyfinStream(V,vid,{cancel(){}},()=>true)',context);
 now=16000;tick();assert.equal(count,0);
 vid.paused=false;now+=12000;tick();assert.equal(count,1);
 navigator.onLine=false;assert(context.guard.defer());now+=18000;tick();assert.equal(count,1);
 navigator.onLine=true;window.dispatchEvent(new Event('online'));tick();assert.equal(count,2);
 context.guard.dispose();
});
