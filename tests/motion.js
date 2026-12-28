// The player's and pages' animations, in a real browser: node tests/motion.js (needs Playwright). SHOTS=<folder> saves pictures.
const assert=require('node:assert');
(async()=>{
 const {open,done}=await require('./player_page')();
 const run=async(name,opts,ms)=>{
  const p=await open(opts),fx=()=>p.locator('.fx').count(),wait=n=>p.waitForTimeout(n);
  const tap=q=>p.evaluate(q=>document.querySelector(q).click(),q);
  // a page of albums and songs
  await p.evaluate(()=>{const l=Q.list;Q.list=[];Q.i=-1;shown=null;renderMini();window.songs=l;
   main().innerHTML='<div class="page"><h1>Music</h1><div class="row">'+l.concat(l,l).map(t=>`<div class="card sq"><div class="im" style="background-image:url('${img(t)}')"></div><div class="t">${t.Name}</div></div>`).join('')+'</div><div class="tracks withart" id="list">'+Array.from({length:40},(_,i)=>trackRow(l[i%4],i,true)).join('')+'</div></div>';
   bindTracks(document.querySelector('#list'),l)});
  await wait(ms*.12);await p.shot(name+'-1-page');
  // it starts with the next frame the browser draws, which a busy computer can take a while over
  const moving=()=>p.evaluate(()=>document.querySelector('#main').getAnimations({subtree:true}).length);let n=await moving();
  for(const end=Date.now()+900;n<=3&&Date.now()<end;n=await moving())await wait(10);
  assert(n>3,'the page moves in, got '+n);
  await wait(1300);
  // refreshing the same page is quiet
  await p.evaluate(()=>{const h=main().innerHTML;main().innerHTML=h;bindTracks(document.querySelector('#list'),songs)});await wait(60);
  assert.equal(await p.evaluate(()=>document.querySelector('#main').getAnimations({subtree:true}).filter(a=>!a.animationName).length),0,'a refresh does not replay it');
  // start a song: the cover flies to the small player
  await tap('#list .tr:nth-child(2) .tt');await wait(ms*.35);assert.equal(await fx(),1,'cover flies');await p.shot(name+'-2-start');
  await wait(ms*1.5);assert.equal(await fx(),0);assert.equal(await p.i(),1);await p.shot(name+'-3-started');
  // favourite in a list
  await tap('#list .tr:nth-child(1) [data-fav]');await wait(ms*.35);assert(await fx()>=10,'hearts');await p.shot(name+'-4-heart');await wait(ms*2);assert.equal(await fx(),0,'hearts are cleared');
  // Now Playing: buttons, favourite, skip, play and pause, panels
  await p.evaluate(()=>openNP());await wait(ms*1.6);
  await tap('#np-fav');await wait(ms*.35);await p.shot(name+'-5-np-heart');
  await tap('#np-next');assert.equal(await p.i(),2);await wait(ms*.12);assert.equal(await p.locator('.coverOut').count(),1,'the button slides covers too');await p.shot(name+'-6-skip');
  for(const b of['#np-sh','#np-sh','#np-rep','#np-rep','#np-rep','#np-prev','#np-lyrics','#np-q','#np-q'])await tap(b);
  await wait(ms*2);
  // play and pause keep redrawing the player: nothing may pile up
  await p.evaluate(()=>{let q=true;audioPaused=()=>q;window.flip=()=>{q=!q;renderMini();renderNP()}});
  for(let i=0;i<9;i++)await p.evaluate(()=>flip());
  await wait(ms*2);
  const left=await p.evaluate(()=>({n:document.querySelector('#np').getAnimations({subtree:true}).filter(a=>!a.animationName).length,big:getComputedStyle(document.querySelector('#np .big')).transform,blur:document.querySelectorAll('#np .blur').length,out:document.querySelectorAll('.coverOut,.fx,.gone').length}));
  assert.deepEqual(left,{n:1,big:'none',blur:1,out:0});
  // the cover grows out of the small player's, also when the player is redrawn on the way, and leaves nothing behind
  await p.evaluate(()=>history.back());await wait(ms*1.6);assert.equal(await p.locator('#np,#npDim').count(),0);
  const at=q=>p.evaluate(q=>{const r=document.querySelector(q).getBoundingClientRect();return[r.left,r.top,r.width].map(Math.round)},q),near=(a,b,why)=>assert(a.every((x,i)=>Math.abs(x-b[i])<4),why+': '+a+' / '+b);
  const small=await at('#mini .art');await p.evaluate(()=>{openNP();npHold(document.querySelector('#np'),0)});near(await at('#np .big'),small,'starts on the small cover');
  await p.evaluate(()=>npHold(document.querySelector('#np'),.5));const half=await at('#np .big');await p.shot(name+'-8-half');
  await p.evaluate(()=>renderNP());near(await at('#np .big'),half,'a redraw while held');
  await p.evaluate(()=>npGlide(document.querySelector('#np'),1));await wait(ms*.15);await p.evaluate(()=>renderNP());assert.equal(await p.evaluate(()=>document.querySelector('#np .big').getAnimations().length>0),true,'a redraw on the way carries on');
  await wait(ms*1.6);assert.equal(await p.evaluate(()=>[...document.querySelectorAll('#np,#np .in,#np .in>*')].every(x=>!x.style.translate&&!x.style.opacity&&getComputedStyle(x).opacity==='1')),true,'settles clean');await p.shot(name+'-9-open');
  // a menu opens, and its copy leaves
  await p.locator('#np-device').click();await wait(ms*.2);await p.shot(name+'-7-menu');await wait(ms);
  await p.locator('.queueMenu button[value=cancel]').click();await wait(30);assert.equal(await p.locator('dialog.queueMenu').count(),0);assert.equal(await p.locator('.queueMenu.gone').count(),1);
  await wait(400);assert.equal(await p.locator('.queueMenu').count(),0);
  await p.evaluate(()=>history.back());await wait(ms*1.6);assert.equal(await p.y(),null);
  // scrolled to the bottom, everything can be seen
  await p.evaluate(()=>scrollTo(0,99999));await wait(ms*2.4);
  assert(await p.evaluate(()=>[...document.querySelectorAll('#main .tr,#main .card')].every(x=>getComputedStyle(x).opacity==='1'&&getComputedStyle(x).translate.replace('0px','').trim()!=='26px')),'nothing stays hidden');
 };
 const still=async()=>{
  const p=await open({viewport:{width:1280,height:800},reducedMotion:'reduce'});
  await p.evaluate(()=>{main().innerHTML='<div class="page">'+trackRow(Q.list[2],0,true)+'</div>';heartBurst(document.querySelector('[data-fav]'),true);openNP();next()});await p.waitForTimeout(50);
  assert.equal(await p.evaluate(()=>document.getAnimations().length),0,'less motion means none');assert.equal(await p.locator('.fx,.coverOut').count(),0);
 };
 await Promise.all([run('phone',{viewport:{width:390,height:844},hasTouch:true,isMobile:true},700),run('computer',{viewport:{width:1280,height:800}},480),still()]);
 await done();
})().catch(e=>{console.error(e);process.exit(1)});
