// Swipes on the player, by touch and trackpad, in a real browser: node tests/swipe.js (needs Playwright). SHOTS=<folder> saves pictures.
const assert=require('node:assert');
(async()=>{
 const {open,done}=await require('./player_page')();
 // ---- touch ----
 const p=await open({viewport:{width:390,height:844},hasTouch:true,isMobile:true}),cdp=await p.context().newCDPSession(p);
 const touch=(type,x,y)=>cdp.send('Input.dispatchTouchEvent',{type,touchPoints:type==='touchEnd'?[]:[{x,y}]});
 async function swipe([x,y],dx,dy,{steps=8,wait=16,hold=0,half}={}){
  await touch('touchStart',x,y);
  for(let k=1;k<=steps;k++){await touch('touchMove',x+dx*k/steps,y+dy*k/steps);await p.waitForTimeout(wait);if(half&&k===steps)await half()}
  await p.waitForTimeout(hold);await touch('touchEnd');
 }
 const rest=()=>p.waitForTimeout(1200);
 await swipe(await p.mid('#mini .info'),-120,4);assert.equal(await p.i(),2,'mini left is next');await rest();
 await swipe(await p.mid('#mini .info'),120,4);assert.equal(await p.i(),1,'mini right is previous');await rest();
 await swipe(await p.mid('#mini .info'),-25,0,{hold:200});assert.equal(await p.i(),1,'a nudge does nothing');assert.equal(await p.y(),null);
 // up: follows the finger, falls back if let go early, opens if pulled far
 const Y=await p.evaluate(()=>document.querySelector('#mini').getBoundingClientRect().top);
 await swipe(await p.mid('#mini .info'),0,-90,{hold:200,half:async()=>{const y=await p.y();assert(Math.abs(y-Y+90)<6,'follows the finger, got '+y)}});
 await rest();assert.equal(await p.y(),null,'let go early: stays closed');assert.equal(await p.evaluate(()=>npOpen),false);
 await swipe(await p.mid('#mini .info'),0,-420,{hold:200,half:()=>p.shot('1-pull-up')});await rest();assert.equal(await p.y(),0,'opens');await p.shot('2-open');
 await swipe(await p.mid('#np .big'),-60,3,{steps:4,wait:10});assert.equal(await p.i(),2,'flick on the cover');await p.waitForTimeout(60);await p.shot('4-skip');await rest();
 assert.equal(await p.locator('.coverOut').count(),0);assert.equal(await p.locator('#np .blur').count(),1);
 await swipe(await p.mid('#np .big'),150,0,{half:()=>p.shot('3-side')});assert.equal(await p.i(),1);await rest();
 // the progress slider is not a swipe
 await swipe(await p.mid('#np-seek'),-120,0);assert.equal(await p.i(),1,'slider');
 // both ends of the queue
 await p.evaluate(()=>{Q.i=3;renderNP()});await swipe(await p.mid('#np .big'),-150,0);assert.equal(await p.i(),3,'last song');await rest();
 await p.evaluate(()=>{Q.i=0;renderNP()});await swipe(await p.mid('#np .big'),150,0);assert.equal(await p.i(),0,'first song');await rest();
 assert.equal(await p.evaluate(()=>document.querySelector('#np .big').style.translate),'','cover is back in the middle');
 // lyrics scroll up and down, and only close the player from the top
 await p.evaluate(()=>{resolveLyrics=async()=>({Lyrics:Array.from({length:60},(_,i)=>({Text:'Line '+i,Start:(i+1)*1e8}))});npLyrics=true;lyricTrack=null;renderNP()});await p.waitForTimeout(200);
 await swipe(await p.mid('#verses'),0,-200);await rest();const sc=await p.evaluate(()=>document.querySelector('#verses').scrollTop);assert(sc>100,'lyrics scroll, got '+sc);
 await swipe(await p.mid('#verses'),0,60,{hold:200});await rest();assert.equal(await p.y(),0,'scrolling lyrics back keeps the player');
 await swipe(await p.mid('#verses'),-150,0);assert.equal(await p.i(),1,'sideways on lyrics');await rest();
 await p.evaluate(()=>{npLyrics=false;renderNP()});
 // down
 await swipe(await p.mid('#np .big'),0,80,{hold:200,half:async()=>{const y=await p.y();assert(y>70&&y<90,'got '+y)}});await rest();assert.equal(await p.y(),0,'a small pull springs back');
 await swipe(await p.mid('#np .big'),0,300,{hold:200,half:()=>p.shot('5-pull-down')});await rest();assert.equal(await p.y(),null,'closes');
 assert.equal(await p.evaluate(()=>npOpen),false);
 // taps still work, and reopening while it leaves brings it back
 await p.locator('#mini .info').tap();await rest();assert.equal(await p.y(),0,'tap opens');
 await p.locator('#np-x').tap();await p.waitForTimeout(80);await p.evaluate(()=>openNP());await rest();assert.equal(await p.y(),0,'reopened');assert.equal(await p.locator('#np').count(),1);
 await p.evaluate(()=>history.back());await rest();
 await swipe([200,500],0,-300);await rest();assert(await p.evaluate(()=>scrollY)>100,'the page still scrolls');assert.equal(await p.y(),null);
 // the screen for a song playing on another device
 await p.evaluate(()=>{const q=Q.list;Q.list=[];Q.i=-1;window.sent=[];rcSend=(d,c)=>sent.push(c);RC.devs=[{id:'other',name:'PC',at:Date.now()/1000,state:{kind:'music',title:'Song',sub:'',paused:false,pos:9,dur:99,q,lo:5,qi:1}}];renderMini()});
 await swipe(await p.mid('#mini .info'),-120,0);await rest();
 await swipe(await p.mid('#mini .info'),0,-420);await rest();assert.equal(await p.y(),0,'remote opens');
 await swipe(await p.mid('#np .big'),150,0);await rest();
 assert.deepEqual(await p.evaluate(()=>sent),[{do:'jump',i:7,id:'t2'},{do:'jump',i:5,id:'t0'}]);
 await swipe(await p.mid('#np .big'),0,400);await rest();assert.equal(await p.y(),null,'remote closes');
 // ---- trackpad ----
 const c=await open({viewport:{width:1280,height:800}});
 const glide=async(dx,dy)=>{for(const f of[.1,.4,1,1,.9,.8,.7,.6,.5,.4,.3,.25,.2,.15,.1,.08,.05,.03]){await c.mouse.wheel(dx*f,dy*f);await c.waitForTimeout(16)}};
 const quiet=()=>c.waitForTimeout(600);
 await c.mouse.move(...await c.mid('#mini .info'));
 await glide(50,0);assert.equal(await c.i(),2,'one trackpad swipe is one song');await quiet();
 await glide(-50,0);assert.equal(await c.i(),1);await quiet();
 await glide(0,50);await quiet();assert.equal(await c.y(),0,'trackpad opens');await c.shot('6-computer');
 await glide(0,-50);await quiet();assert.equal(await c.y(),null,'trackpad closes');
 for(let k=0;k<4;k++)await c.mouse.wheel(0,120);await quiet();assert.equal(await c.y(),null,'a mouse wheel does not open it');
 // ---- less motion ----
 const m=await open({viewport:{width:1280,height:800},reducedMotion:'reduce'});
 await m.locator('#mini .info').click();assert.equal(await m.y(),0);await m.locator('#np-x').click();await m.waitForTimeout(60);assert.equal(await m.y(),null);
 await done();
})().catch(e=>{console.error(e);process.exit(1)});
