// Lyrics or the queue next to the cover on wide screens: node tests/side_lyrics.js (needs Playwright). SHOTS=<folder> saves pictures.
const assert=require('node:assert');
(async()=>{
 const t=await require('./player_page.js')();
 const setup=p=>p.evaluate(()=>{resolveLyrics=async()=>({Lyrics:Array.from({length:60},(_,i)=>({Text:'This is line number '+i+(i%4?'':' and it is a longer one that wraps'),Start:(i+1)*1e8}))});audio.at=300;Object.defineProperty(audio,'currentTime',{get:()=>audio.at,set:v=>audio.at=v,configurable:true})});
 const box=(p,q)=>p.evaluate(q=>{const r=document.querySelector(q)?.getBoundingClientRect();return r&&{l:r.left,r:r.right,t:r.top,b:r.bottom,w:r.width}},q);
 const wide=async(name,width,height)=>{
  const p=await t.open({viewport:{width,height}});await setup(p);await p.evaluate(()=>{audioPaused=()=>false;openNP()});await p.waitForTimeout(900);await p.shot('side-'+name);
  const apart=async q=>{const c=await box(p,'#np .big'),v=await box(p,q),bar=await box(p,'#np .npBar');assert(c&&v,name+' shows both');const full=c.w/(await p.evaluate(()=>document.querySelector('#np').classList.contains('paused'))?.9:1);assert(full>=Math.min(height-295,width*.45,750),name+' cover is big, got '+full);assert(c.t>=0&&c.b<bar.t,name+' cover is whole');assert(v.l>=c.r&&v.r<=width,name+' side by side');assert(v.t>=0&&v.b<=height&&bar.b<=height,name+' fits');assert(v.b-v.t>height*.7,name+' uses the height')};
  await apart('#verses');
  // the line being sung is in the middle, also straight after a redraw
  const mid=await p.evaluate(()=>{renderNP();return new Promise(ok=>setTimeout(()=>{const l=document.querySelector('.verse[aria-current]').getBoundingClientRect();ok((l.top+l.bottom)/2/innerHeight)},60))});
  assert(mid>.4&&mid<.6,'current line in the middle, got '+mid);
  await p.click('#np-q');await p.waitForTimeout(900);await apart('.queuePanel');await p.shot('side-'+name+'-queue');
  // switched off stays off
  await p.click('#np-lyrics');await p.click('#np-lyrics');await p.waitForTimeout(500);assert.equal(await box(p,'#verses'),undefined);
  const c=await box(p,'#np .big');assert(Math.abs((c.l+c.r)/2-width/2)<2,'cover alone is centred');assert(c.t>=0,'and whole');await p.shot('side-'+name+'-alone');
  await p.evaluate(()=>history.back());await p.waitForTimeout(700);await p.evaluate(()=>openNP());await p.waitForTimeout(100);assert.equal(await p.evaluate(()=>npLyrics),false);
  // a narrow window takes turns
  await p.click('#np-lyrics');await p.setViewportSize({width:600,height});await p.waitForTimeout(200);assert.equal(await box(p,'#np .big'),undefined);assert(await box(p,'#verses'));
 };
 const phone=async()=>{const p=await t.open({viewport:{width:390,height:844},hasTouch:true,isMobile:true});await setup(p);await p.evaluate(()=>openNP());await p.waitForTimeout(900);assert(await box(p,'#np .big'));assert.equal(await box(p,'#verses'),undefined,'phones open on the cover')};
 await Promise.all([wide('desk',1440,900),wide('small',1024,640),wide('laptop',1440,760),wide('big',2560,1300),phone()]);
 await t.done();
})().catch(e=>{console.error(e);process.exit(1)});
