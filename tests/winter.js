// The Christmas look: node tests/winter.js (needs Playwright). SHOTS=<folder> saves pictures.
const assert=require('node:assert');
(async()=>{
 const {open,done}=await require('./player_page')();
 const p=await open({viewport:{width:390,height:844},hasTouch:true,isMobile:true});
 const on=()=>p.evaluate(()=>document.documentElement.dataset.winter==='true'&&getComputedStyle(document.querySelector('#snow')).display==='block');
 const set=v=>p.evaluate(v=>{S.set('winter',v);setLook(look)},v);
 assert.deepEqual(await p.evaluate(()=>['2026-11-30','2026-12-01','2026-12-27','2027-01-06','2027-01-07','2027-06-01'].map(d=>christmas(new Date(d+'T12:00')))),[false,true,true,true,false,false],'automatic dates');
 await set('off');assert.equal(await on(),false);
 for(const theme of['','kuromi','baby']){
  await set('off');await p.evaluate(t=>setLook({theme:t}),theme);const bar=await p.evaluate(()=>document.querySelector('meta[name=theme-color]').content);
  await set('on');assert.equal(await on(),true,theme+' on');await p.shot('winter-'+(theme||'plain'));
  assert.equal(await p.evaluate(()=>Object.keys(winterArt(WINTER[look.theme])).every(k=>/^url\(/.test(document.documentElement.style.getPropertyValue('--w-'+k)))),true,'every picture is drawn');
  await set('off');assert.equal(await p.evaluate(()=>document.querySelector('meta[name=theme-color]').content),bar,'off puts everything back');
 }
 await set('on');assert.equal(await p.locator('#snow').count(),1);
 // snow never takes a tap, and stays off the full player
 assert.equal(await p.evaluate(()=>!document.elementsFromPoint(195,400).some(e=>e.closest('#snow'))),true);
 await p.evaluate(()=>openNP());assert.equal(await on(),false,'hidden behind Now Playing');
 const q=await open({viewport:{width:1280,height:800},reducedMotion:'reduce'});
 await q.evaluate(()=>{S.set('winter','on');setLook(look)});assert.equal(await q.evaluate(()=>document.getAnimations().length),0,'nothing moves with reduced motion');
 await done();
})().catch(e=>{console.error(e);process.exit(1)});
