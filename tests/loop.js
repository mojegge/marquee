// The artist's animated cover in the player: node tests/loop.js (needs Playwright and ffmpeg). LOOP=<file.mp4> tries a real one, SHOTS=<folder> saves pictures.
const assert=require('node:assert'),fs=require('fs'),{execFileSync}=require('child_process');
(async()=>{
 const t=await require('./player_page.js')();
 // Playwright's Chromium may lack H.264, so the made-up loop is WebM
 const film=process.env.LOOP?fs.readFileSync(process.env.LOOP):execFileSync('ffmpeg',['-v','error','-f','lavfi','-i','testsrc=s=200x200:r=15:d=3','-c:v','libvpx','-f','webm','-']);
 const p=await t.open({viewport:{width:390,height:844}});
 await p.route('**/api/animated/**',r=>{
  const m=/bytes=(\d+)-(\d*)/.exec(r.request().headers().range||''),a=m?+m[1]:0,b=m&&m[2]?+m[2]:film.length-1;
  return r.fulfill({status:m?206:200,contentType:process.env.LOOP?'video/mp4':'video/webm',headers:{'Accept-Ranges':'bytes',...(m?{'Content-Range':`bytes ${a}-${b}/${film.length}`}:{})},body:film.subarray(a,b+1)});
 });
 await p.evaluate(()=>{window.asked=[];mapi=async u=>{asked.push(u);return{id:u.includes('Artist+2')||u.includes('Artist%202')?'a'.repeat(24):''}};openNP()});
 await p.waitForSelector('#np .loop.on',{state:'attached',timeout:8000});await p.waitForTimeout(700);
 const state=()=>p.evaluate(()=>{const v=document.querySelector('#np .loop');return v&&{t:v.currentTime,paused:v.paused,muted:v.muted}});
 const a=await state();assert(a.muted&&!a.paused);await p.shot('loop');
 // redrawing keeps the same video going
 const same=await p.evaluate(()=>{const v=document.querySelector('#np .loop');renderNP();return document.querySelector('#np .loop')===v&&v.classList.contains('on')});
 assert(same);await p.waitForTimeout(400);assert.equal((await state()).paused,false);
 // an album without one keeps the drifting cover, and nothing is asked twice
 await p.evaluate(()=>{Q.i=2;renderNP()});await p.waitForTimeout(300);assert.equal(await state(),null);assert.equal(await p.locator('#np .move').count(),1);
 await p.evaluate(()=>{Q.i=1;renderNP()});await p.waitForTimeout(500);assert.equal((await state()).paused,false);
 assert.equal(await p.evaluate(()=>asked.length),2);
 await p.evaluate(()=>{S.set('coverMotion',false);renderNP()});await p.waitForTimeout(200);assert.equal(await state(),null,'off in Settings');
 const q=await t.open({viewport:{width:390,height:844},reducedMotion:'reduce'});
 await q.evaluate(()=>{window.asked=0;mapi=async()=>{asked++;return{id:''}};openNP()});await q.waitForTimeout(300);assert.equal(await q.evaluate(()=>asked),0,'reduced motion');
 await t.done();
})().catch(e=>{console.error(e);process.exit(1)});
