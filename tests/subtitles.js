const test=require('node:test'),assert=require('node:assert/strict');
const vm=require('node:vm'),html=require('node:fs').readFileSync('index.html','utf8');
const src=html.slice(html.indexOf('const SUB_AHEAD='),html.indexOf('// Opening the CC menu starts'));
const tick=()=>new Promise(r=>setTimeout(r,5));
const text=(Index,o={})=>({Index,IsTextSubtitleStream:true,...o});
function player(o={}){
 const calls=[],toasts=[];let look;
 const vid={readyState:4,isConnected:true,currentTime:0,seeking:false,on:{},addEventListener(n,f){this.on[n]=f},removeEventListener(n){delete this.on[n]}};
 const cues=[],tr={parentNode:vid,track:{mode:'showing',addCue:c=>cues.push(c)}};
 const ctx=vm.createContext({V:{id:'film',ms:{Id:'file',RunTimeTicks:6000e7},method:'Transcode',hls:true,offset:0,startSec:0,subs:[],url:'',...o},
  vTime:v=>v.currentTime,qs:p=>new URLSearchParams(p).toString(),auth:{token:'t'},toast:t=>toasts.push(t),
  URL:{createObjectURL:()=>'blob:',revokeObjectURL(){}},Blob,TextDecoder,AbortController,Date,setTimeout:()=>0,clearTimeout(){},
  setInterval:f=>{look=f;return 1},clearInterval(){look=null},VTTCue:function(s,e,t){Object.assign(this,{s,e,t})},
  fetch:(url,{signal})=>{
   const call={from:+new URLSearchParams(url.split('?')[1]).get('from'),signal};calls.push(call);
   return new Promise((ok,no)=>{
    call.fail=()=>no(Error('gone'));signal.addEventListener('abort',()=>no(Error('aborted')));
    call.open=()=>{let ctl;const body=new ReadableStream({start(c){ctl=c}});
     signal.addEventListener('abort',()=>{try{ctl.error(Error('aborted'))}catch{}});
     call.send=s=>ctl.enqueue(new TextEncoder().encode(s));call.close=()=>ctl.close();
     ok({ok:true,headers:{get:()=>'text/event-stream'},body})};
   })}});
 vm.runInContext(src+';this.x={builtInSub,subNext,streamSubs,subInPicture}',ctx);
 return {ctx,vid,tr,cues,calls,toasts,look:()=>look?.(),running:()=>!!look,x:ctx.x};
}
test('tracks are counted inside the file, without separate or picture ones confusing it',()=>{
 const {x}=player(),subs=[text(4),{Index:3},text(5),text(6,{IsExternal:true})];
 assert.equal(x.builtInSub(subs[0],subs),1);
 assert.equal(x.builtInSub(subs[2],subs),2);
 assert.equal(x.builtInSub(subs[3],subs),-1);
 assert.equal(x.builtInSub(subs[1],subs),-1);
});
test('lines show as they arrive, also when split in the middle, and the next stretch follows on',async()=>{
 const p=player();p.vid.currentTime=100;
 p.x.streamSubs(p.vid,p.tr,0,()=>assert.fail());
 assert.equal(p.calls[0].from,99);
 p.calls[0].open();await tick();
 p.calls[0].send('event: ready\ndata: {}\n\ndata: {"s":101,"e":10');await tick();
 assert.equal(p.cues.length,0);
 p.calls[0].send('3,"t":"Hi"}\n\n: still reading\n\ndata: {"s":101,"e":103,"t":"Hi"}\n\n');await tick();
 assert.deepEqual(p.cues.map(c=>[c.s,c.e,c.t]),[[101,103,'Hi']]);
 p.calls[0].send('event: end\ndata: {"to":394}\n\n');p.calls[0].close();await tick();
 p.look();assert.equal(p.calls.length,1);
 p.vid.currentTime=310;p.look();
 assert.equal(p.calls[1].from,394);
});
test('a jump reads from the new place, jumping back to a read part reads nothing',async()=>{
 const p=player();p.x.streamSubs(p.vid,p.tr,0,()=>assert.fail());
 p.calls[0].open();await tick();
 p.calls[0].send('event: end\ndata: {"to":300}\n\n');p.calls[0].close();await tick();
 p.vid.currentTime=3000;p.vid.seeking=true;p.vid.on.seeking();
 assert.equal(p.calls[1].from,2999);
 p.vid.currentTime=1500;p.vid.on.seeking();
 assert(p.calls[1].signal.aborted);assert.equal(p.calls[2].from,1499);
 p.vid.currentTime=50;p.vid.on.seeking();
 assert(p.calls[2].signal.aborted);assert.equal(p.calls.length,3);
});
test('playing through a long silence does not start over',async()=>{
 const p=player();p.x.streamSubs(p.vid,p.tr,0,()=>assert.fail());
 p.vid.currentTime=200;p.look();
 assert.equal(p.calls.length,1);
});
test('falls back to the old way when it cannot be read, and stops when another track is chosen',async()=>{
 let gave=0;const p=player();p.x.streamSubs(p.vid,p.tr,0,()=>gave++);
 p.calls[0].fail();await tick();
 const now=Date.now;p.ctx.Date={now:()=>now()+60000};
 p.look();p.calls[1].fail();await tick();
 assert.equal(gave,1);assert(!p.running());
 const q=player();q.x.streamSubs(q.vid,q.tr,0,()=>assert.fail());
 q.tr.parentNode=null;q.look();
 assert(q.calls[0].signal.aborted);assert(!q.running());
});
test('a track that is only warming up reads one stretch until it is picked',async()=>{
 const p=player();p.tr.track.mode='hidden';p.x.streamSubs(p.vid,p.tr,0,()=>assert.fail());
 p.calls[0].open();await tick();
 p.calls[0].send('data: {"s":1,"e":2,"t":"Hi"}\n\nevent: end\ndata: {"to":300}\n\n');p.calls[0].close();await tick();
 p.vid.currentTime=280;p.look();assert.equal(p.calls.length,1);
 p.tr.track.mode='showing';p.look();assert.equal(p.calls[1].from,300);
});
test('only picture subtitles need a new stream',()=>{
 const on=(o,curSub,subs)=>player({curSub,subs,...o}).x.subInPicture();
 assert.equal(on({},3,[text(3)]),false);
 assert.equal(on({},-1,[text(3)]),false);
 assert.equal(on({},3,[{Index:3,DeliveryMethod:'Encode'}]),true);
 assert.equal(on({url:'/master.m3u8?SubtitleMethod=Encode&SubtitleStreamIndex=3'},-1,[]),true);
 assert.equal(on({method:'DirectPlay'},3,[{Index:3}]),false);
});
