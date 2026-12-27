"use strict";
/* The Playground: Marquee TV, visuals, sing-along, sound lab, Guess the song, Movie match, film crates and film glow.
   Loaded by loadFun() in index.html after sign-in, and shares that page's helpers (api, qs, img, S, Q, audio, V, playVideo...).
   Everything runs on this device. The only server part is Movie match (server/moviematch.py). */
document.head.insertAdjacentHTML('beforeend',`<style>
.fun .back2{display:inline-block;color:var(--link);font-weight:700;margin-bottom:10px}
.fun .lead{color:var(--dim);max-width:60ch;margin:-8px 0 22px}
.fungrid{display:grid;grid-template-columns:repeat(auto-fill,minmax(250px,1fr));gap:22px 16px}
.fungrid .card{width:auto}
@media (max-width:820px){.fungrid{grid-template-columns:1fr 1fr;gap:18px 12px}}
.switch{display:flex;align-items:center;gap:14px;margin-top:34px;padding:16px 18px;border-radius:18px;background:var(--panel);width:100%;max-width:560px;text-align:left}
.switch>span{flex:1}.switch b{display:block}.switch small{color:var(--dim)}
.switch i{width:50px;height:30px;border-radius:15px;background:var(--panel2);box-shadow:inset 0 0 0 2px var(--edge);position:relative;flex:none;transition:background-color .2s}
.switch i::after{content:"";position:absolute;left:4px;top:4px;width:22px;height:22px;border-radius:50%;background:var(--ink);transition:transform .2s}
.switch[aria-checked=true] i{background:var(--acc)}.switch[aria-checked=true] i::after{transform:translateX(20px);background:var(--on)}
/* Marquee TV guide */
.epg{overflow-x:auto;overflow-y:hidden;margin:0 -40px;padding:0 40px 12px;scrollbar-width:thin}
@media (max-width:820px){.epg{margin:0 -16px;padding:0 16px 12px}}
.epg .in{position:relative;width:calc(var(--ch) + var(--w))}
.epg{--ch:168px}@media (max-width:820px){.epg{--ch:104px}}
.epg .line{display:flex;height:74px;margin-bottom:6px}
.epg .times{height:26px;color:var(--dim);font-size:12px;font-weight:700;position:relative;margin-left:var(--ch)}
.epg .times span{position:absolute;top:2px}
.epg .chn{position:sticky;left:0;z-index:3;width:var(--ch);flex:none;background:var(--bg);padding-right:8px;display:flex;text-align:left;align-items:stretch}
.epg .chn>span{flex:1;min-width:0;background:var(--panel2);border-radius:12px;padding:8px 10px;display:flex;flex-direction:column;justify-content:center}
.epg .chn small{color:var(--dim);font-weight:700;font-size:11px}.epg .chn b{overflow-wrap:anywhere;display:-webkit-box;-webkit-line-clamp:3;-webkit-box-orient:vertical;overflow:hidden;line-height:1.15;font-size:14px}
.epg .slots{position:relative;width:var(--w);flex:none;overflow:hidden}
.epg .slot{position:absolute;top:0;bottom:0;border-radius:12px;background:var(--panel);padding:9px 12px;text-align:left;overflow:hidden;box-shadow:inset 0 0 0 1px var(--line)}
.epg .slot b,.epg .slot small{display:block;white-space:nowrap;overflow:hidden;text-overflow:ellipsis}.epg .slot small{color:var(--dim);margin-top:3px}
.epg .slot.now{background:color-mix(in srgb,var(--acc) 24%,var(--panel))}
.epg .slot:hover,.epg .chn:hover>span{box-shadow:inset 0 0 0 2px var(--acc2)}
.epg .hand{position:absolute;top:22px;bottom:0;width:2px;background:var(--acc);z-index:2;pointer-events:none}
#static{position:fixed;inset:0;z-index:76;background:#000;color:#fff;transition:opacity .35s}
#static.off{opacity:0;pointer-events:none}
#static canvas{width:100%;height:100%;image-rendering:pixelated;opacity:.55}
#static .no{position:absolute;right:max(24px,5vw);top:calc(24px + var(--safe-t));text-align:right;font:800 clamp(44px,9vw,96px)/1 ui-monospace,Menlo,Consolas,monospace;color:#5dff8a;text-shadow:0 0 24px #17c34a}
#static .no small{display:block;font-size:.3em;margin-top:8px}
#vp.tv{touch-action:none}[data-look=baby] #stage{--acc:#ff9ec4;--on:#4a1530}
#vp.tv #v-seek,#vp.tv #v-rw,#vp.tv #v-ff,#vp.tv #v-tm{display:none}
#vp .tvbar{display:flex;align-items:center;gap:8px;flex-wrap:wrap;color:#fff}
#vp .tvbar .bug{font-weight:800;margin-right:8px}#vp .tvbar .bug em{font-style:normal;color:var(--acc);margin-right:6px}
#vp .tvbar button{background:#ffffff26;color:#fff;border-radius:22px;padding:9px 15px;font-weight:700;font-size:14px}#vp .tvbar button:hover{background:#ffffff40}
/* film glow: a tiny copy of the picture, blurred, behind the film */
#vp .glow{position:absolute;inset:-6%;width:112%;height:112%;filter:blur(46px) saturate(1.7) brightness(.8);pointer-events:none}
#vp.glows video{background:transparent;position:relative}
/* stage: visuals and sing-along */
#stage{position:fixed;inset:0;z-index:65;background:#050308;color:#fff;overflow:hidden;user-select:none;-webkit-user-select:none}
#stage>canvas{position:absolute;inset:0;width:100%;height:100%}
#stage .art{position:absolute;inset:-60px;background:center/cover;filter:blur(60px) saturate(1.6) brightness(.4)}
#stage.vis .art{display:none}#stage.vis .words{text-shadow:0 2px 18px #000,0 0 4px #000}
#stage .words{position:absolute;inset:0;padding:calc(70px + var(--safe-t)) 6vw 190px;display:flex;flex-direction:column;justify-content:center;gap:3.500vh;text-align:center;pointer-events:none}
#stage .words p{margin:0;font-weight:800;line-height:1.14;font-size:clamp(20px,3.400vw,42px);opacity:.42;overflow-wrap:anywhere}
#stage .words p.cur{font-size:clamp(32px,6.600vw,92px);opacity:1}
#stage .words .cur span{background:linear-gradient(90deg,var(--acc) calc(var(--p)*1%),#fff calc(var(--p)*1% + 1%));-webkit-background-clip:text;background-clip:text;color:transparent;text-shadow:none;-webkit-box-decoration-break:clone;box-decoration-break:clone}
#stage.vis .words .cur span{filter:drop-shadow(0 2px 10px #000)}
#stage .dots{letter-spacing:.3em}
#stage .hud{position:absolute;left:0;right:0;bottom:0;padding:50px 20px calc(20px + var(--safe-b));background:linear-gradient(transparent,#000c);display:flex;flex-direction:column;align-items:center;gap:14px;transition:opacity .4s}
#stage.idle .hud,#stage.idle .x{opacity:0}#stage.idle{cursor:none}
#stage .hud .ti{font-weight:700;text-align:center;max-width:90vw;white-space:nowrap;overflow:hidden;text-overflow:ellipsis}#stage .hud .ti small{color:#fffb;font-weight:500}
#stage .bs{display:flex;flex-wrap:wrap;justify-content:center;gap:8px}
#stage .bs button{background:#ffffff24;border-radius:24px;padding:10px 16px;font-weight:700;font-size:14px;display:flex;align-items:center;gap:7px}#stage .bs button svg{width:19px;height:19px}
#stage .bs button[aria-pressed=true]{background:var(--acc);color:var(--on)}
#stage .x{position:absolute;right:16px;top:calc(14px + var(--safe-t));width:46px;height:46px;border-radius:50%;background:#0008;display:grid;place-items:center;transition:opacity .4s}
/* bottom sheet: vibes and sound lab */
#sheet{position:fixed;inset:0;z-index:90;background:#0009;display:grid;place-items:end center}
@media (min-width:821px){#sheet{place-items:center}}
#sheet .bx{background:var(--pop);color:var(--ink);width:min(460px,100%);max-height:86vh;overflow:auto;border-radius:24px 24px 0 0;padding:22px 18px calc(22px + var(--safe-b))}
@media (min-width:821px){#sheet .bx{border-radius:24px}}
#sheet h2{margin:0 6px 12px}
#sheet .op{display:flex;width:100%;text-align:left;align-items:center;gap:12px;padding:12px;border-radius:14px}
#sheet .op:hover{background:var(--panel2)}#sheet .op>span{flex:1}#sheet .op small{display:block;color:var(--dim)}#sheet .op[aria-pressed=true]{background:color-mix(in srgb,var(--acc) 26%,var(--pop))}
#sheet .op svg{width:22px;height:22px;flex:none}
/* games */
.quiz{max-width:680px;margin:0 auto;text-align:center}
.quiz .cov{width:min(46vw,250px);aspect-ratio:1;margin:10px auto 18px;border-radius:22px;background:var(--panel2) center/cover;overflow:hidden;display:grid;place-items:center}
.quiz .bars{display:flex;gap:7px;align-items:center;height:90px}.quiz .bars i{width:11px;height:26px;border-radius:6px;background:var(--acc);animation:qb .7s ease-in-out infinite alternate}
.quiz .bars i:nth-child(2n){animation-duration:.46s;background:var(--acc2)}.quiz .bars i:nth-child(3n){animation-duration:.58s}
@keyframes qb{to{height:88px}}
.quiz .tb{height:10px;border-radius:6px;background:var(--panel2);overflow:hidden;margin:0 0 18px}.quiz .tb i{display:block;height:100%;background:var(--acc);transform-origin:left}
.quiz .ans{display:grid;grid-template-columns:1fr 1fr;gap:10px}@media (max-width:560px){.quiz .ans{grid-template-columns:1fr}}
.quiz .ans button{background:var(--panel2);border-radius:16px;padding:13px 16px;font-weight:700;min-height:66px}.quiz .ans button small{display:block;color:var(--dim);font-weight:500}
.quiz .ans button:not(:disabled):hover{box-shadow:0 0 0 2px var(--acc2)}
.quiz .ans .ok{background:#1c8c4d;color:#fff}.quiz .ans .no{background:#b3243c;color:#fff}.quiz .ans :is(.ok,.no) small{color:#fffc}
.quiz .top{display:flex;justify-content:space-between;font-weight:800}
.quiz .big{font-weight:800;font-size:clamp(64px,16vw,120px);line-height:1;color:var(--acc);margin:16px 0 4px}
.quiz .res{display:flex;justify-content:center;gap:6px;margin:14px 0 22px}.quiz .res i{width:22px;height:22px;border-radius:7px;background:var(--panel2)}.quiz .res i.y{background:#1c8c4d}.quiz .res i.n{background:#b3243c}
.deck{position:relative;width:min(76vw,330px,calc((100vh - 400px)*.67));min-width:190px;aspect-ratio:2/3;margin:6px auto 20px;touch-action:pan-y}
.deck .sw{position:absolute;inset:0;border-radius:22px;background:var(--panel2) center/cover;box-shadow:0 14px 34px #0007;touch-action:pan-y;cursor:grab;user-select:none;-webkit-user-select:none;display:flex;align-items:flex-end;overflow:hidden}
.deck .sw .c{width:100%;padding:60px 16px 16px;background:linear-gradient(transparent,#000d);color:#fff;font-weight:800;font-size:19px;line-height:1.15}.deck .sw .c small{display:block;font-weight:500;font-size:13px;opacity:.85;margin-top:4px}
.deck .sw .st{position:absolute;top:22px;font-weight:900;font-size:32px;padding:4px 14px;border-radius:12px;border:4px solid;opacity:0}.deck .st.y{left:18px;color:#4be08a;transform:rotate(-12deg)}.deck .st.n{right:18px;color:#ff6b81;transform:rotate(12deg)}
.votes{display:flex;justify-content:center;gap:26px}.votes button{width:68px;height:68px;border-radius:50%;background:var(--panel2);display:grid;place-items:center}.votes button svg{width:30px;height:30px}.votes .y{background:var(--acc);color:var(--on)}
.who{display:flex;flex-wrap:wrap;gap:8px;justify-content:center;margin:0 0 16px}.who span{background:var(--panel2);border-radius:20px;padding:6px 13px;font-weight:700;font-size:13px}
.code{font:800 40px/1 ui-monospace,Menlo,Consolas,monospace;letter-spacing:.14em;color:var(--acc)}
.mid{text-align:center}.mid .btns{justify-content:center;display:flex;flex-wrap:wrap;gap:10px;margin-top:18px}
.reel{position:relative;overflow:hidden;border-radius:20px;background:var(--panel);padding:16px 0;margin:10px 0 24px}
.reel::after{content:"";position:absolute;left:50%;top:0;bottom:0;width:4px;margin-left:-2px;background:var(--acc);box-shadow:0 0 18px var(--acc)}
.reel .strip{display:flex;gap:10px;will-change:transform}
.reel .it{width:130px;flex:none;aspect-ratio:2/3;border-radius:12px;background:var(--panel2) center/cover;border-bottom:7px solid var(--rc)}
.won{display:flex;gap:26px;align-items:center;justify-content:center;flex-wrap:wrap;text-align:left}
.won .po{width:190px;aspect-ratio:2/3;border-radius:18px;background:center/cover;box-shadow:0 0 0 4px var(--rc),0 0 70px var(--rc)}
.won .rr{display:inline-block;background:var(--rc);color:#fff;font-weight:800;border-radius:20px;padding:4px 14px}
.won .tx{max-width:420px}.won h2{margin:12px 0 6px}
.conf{position:fixed;z-index:95;top:-20px;width:11px;height:17px;pointer-events:none;animation:cf linear forwards}@keyframes cf{to{transform:translate(var(--dx),108vh) rotate(var(--r))}}
@media (prefers-reduced-motion:reduce){.conf{display:none}.quiz .bars i{animation:none}}
</style>`);

const calm=()=>matchMedia('(prefers-reduced-motion: reduce)').matches;
const onFun=(...ids)=>{const [,p,a]=location.hash.split('/');return p==='fun'&&(!ids.length||ids.includes(a||''))};
const kidsOnly=()=>look.home==='kids';
// The same text always gives the same number, so every phone works out the same TV schedule
function fhash(s){let h=2166136261;for(let i=0;i<s.length;i++){h^=s.charCodeAt(i);h=Math.imul(h,16777619)}h^=h>>>13;h=Math.imul(h,1540483477);return(h^h>>>15)>>>0}
function confetti(){
 if(calm())return;
 const cs=getComputedStyle(document.documentElement),cols=[cs.getPropertyValue('--acc'),cs.getPropertyValue('--acc2'),'#fff','#5dd6a0'];
 for(let i=0;i<70;i++){const c=document.createElement('i');c.className='conf';c.style.cssText=`left:${Math.random()*100}vw;background:${cols[i%4]};--dx:${Math.random()*240-120}px;--r:${Math.random()*1400-700}deg;animation-duration:${2+Math.random()*2.2}s;animation-delay:${Math.random()*.5}s`;document.body.append(c);setTimeout(()=>c.remove(),5200)}
}
const page=(title,lead,body)=>{main().innerHTML=`<div class="page fun"><a class="back2" href="#/fun">‹ Playground</a><h1>${title}</h1>${lead?`<p class="lead">${lead}</p>`:''}${body}</div>`};

async function funPage(id,arg){
 setNav('fun');
 if(id==='tv')return tvGuide();
 if(id==='quiz')return quizStart();
 if(id==='match')return matchPage(arg);
 if(id==='crate')return cratePage();
 main().innerHTML=`<div class="page fun"><h1>Playground</h1><p class="lead">Extra things to do with your films, shows and music.</p><div class="fungrid">${funCards()}</div>
 <button class="switch" role="switch" id="glowSw" aria-checked="${glowOn()}"><span><b>Film glow</b><small>Fills the black bars with light that follows the picture</small></span><i></i></button></div>`;
 $('#glowSw').onclick=e=>{S.set('glow',!glowOn());e.currentTarget.setAttribute('aria-checked',glowOn())};
 for(const [k,f] of [['visuals',()=>openStage('visuals')],['sing',()=>openStage('sing')],['sound',soundLab]])$(`.fungrid [href="#/fun/${k}"]`).onclick=e=>{e.preventDefault();f()};
 if(id==='visuals'||id==='sing'||id==='sound'){history.replaceState(null,'','#/fun');id==='sound'?soundLab():openStage(id)}
}

/* ---------- sound: effects after the player's own mixer ---------- */
const lab={fx:'off',voc:false,nodes:[],post:null,an:null};
const SOUNDS=[['off','Normal','The song as it was made'],['slow','Slowed + reverb','Late-night drive'],['fast','Sped up','Nightcore style'],['8d','8D','Moves around your head. Use headphones'],['bass','Bass boost','For good speakers'],['next','Next door','A party through the wall'],['radio','Old radio','Straight out of 1940']];
function hall(secs,decay){
 const n=ctx.sampleRate*secs|0,b=ctx.createBuffer(2,n,ctx.sampleRate);
 for(let c=0;c<2;c++){const d=b.getChannelData(c);for(let i=0;i<n;i++)d[i]=(Math.random()*2-1)*Math.pow(1-i/n,decay)}
 return b;
}
// Ready the audio graph on the player that's running now. Call from a tap.
function wire(){
 labOn=true;armMixer();resumeMixer();if(!ctx)return false;
 out();
 if(!lab.post){
  lab.post=ctx.createGain();lab.an=ctx.createAnalyser();lab.an.fftSize=1024;lab.post.connect(ctx.destination);lab.post.connect(lab.an);rebuild();
 }
 plug();return true;
}
function plug(){
 if(!labOn||!ctx||gains.has(audio)||!audio.getAttribute('src')||wireless())return;
 if(!audio.crossOrigin){ // started without permission to read its samples: load it again at the same spot
  const at=audio.currentTime,go=!audio.paused,a=audio;
  a.crossOrigin='anonymous';a.addEventListener('loadedmetadata',()=>{try{a.currentTime=at}catch{}},{once:true});a.src=a.src;if(go)playAudio();
 }
 try{connectDeck(audio)}catch{}
}
onAudio('playing',plug);
function rebuild(){
 if(!ctx||!lab.post)return;
 bus.disconnect();
 for(const n of lab.nodes){try{n.stop?.()}catch{}try{n.disconnect()}catch{}}
 lab.nodes=[];
 const mk=(n,set={})=>{lab.nodes.push(n);for(const [k,v] of Object.entries(set)){if(n[k] instanceof AudioParam)n[k].value=v;else n[k]=v}return n};
 const gain=v=>mk(ctx.createGain(),{gain:v}),filt=(type,frequency,g=0,Qv=.7)=>mk(ctx.createBiquadFilter(),{type,frequency,gain:g,Q:Qv});
 const chain=(...a)=>{for(let i=1;i<a.length;i++)a[i-1].connect(a[i]);return a[a.length-1]};
 let head=bus;
 if(lab.voc){
  // Lead vocals sit in the middle of a stereo mix: left minus right removes them. Bass and sparkle are kept from the original.
  const two=mk(ctx.createGain(),{channelCount:2,channelCountMode:'explicit'}),sp=mk(ctx.createChannelSplitter(2)),inv=gain(-1),side=gain(.95),end=gain(1);
  chain(head,two,sp);sp.connect(side,0);sp.connect(inv,1);inv.connect(side);
  chain(side,filt('highpass',160),end);chain(two,filt('lowpass',150),filt('lowpass',150),end);chain(two,filt('highpass',9000),gain(.6),end);
  head=end;
 }
 const wet=(from,secs,decay,amount,to)=>{const c=mk(ctx.createConvolver());c.buffer=hall(secs,decay);chain(from,c,gain(amount),to)};
 const f=lab.fx,safe=mk(ctx.createDynamicsCompressor(),{threshold:-6,ratio:8,attack:.004,release:.2});
 if(f==='off')head.connect(lab.post);
 else{
  safe.connect(lab.post);
  if(f==='slow'){const l=chain(head,filt('highshelf',5500,-4),gain(.85));l.connect(safe);wet(l,3.2,2.6,.34,safe)}
  else if(f==='fast')chain(head,filt('highshelf',6000,1.5),gain(.9),safe);
  else if(f==='bass')chain(head,gain(.62),filt('lowshelf',95,11),safe);
  else if(f==='next'){const l=chain(head,filt('lowpass',330),filt('lowpass',420),gain(1.1));l.connect(safe);wet(l,.7,3,.3,safe)}
  else if(f==='radio')chain(head,mk(ctx.createGain(),{channelCount:1,channelCountMode:'explicit',gain:1.3}),filt('highpass',480),filt('lowpass',2700),filt('peaking',1500,7,1),gain(.75),safe);
  else if(f==='8d'){
   const p=mk(ctx.createPanner(),{panningModel:'HRTF',distanceModel:'linear',rolloffFactor:0}),turn=(phase,param)=>{ // sine and cosine make the circle
    const o=ctx.createOscillator(),w=ctx.createPeriodicWave(new Float32Array([0,phase?1:0]),new Float32Array([0,phase?0:1]),{disableNormalization:true});
    o.setPeriodicWave(w);o.frequency.value=1/9;const g=gain(2);o.connect(g);g.connect(param);lab.nodes.push(o);return o};
   if(p.positionX){p.positionX.value=0;p.positionZ.value=0;p.positionY.value=.3;const a=turn(0,p.positionX),b=turn(1,p.positionZ),t0=ctx.currentTime+.05;a.start(t0);b.start(t0)}
   chain(head,p,gain(1.25),safe);wet(head,1.6,3,.1,safe);
  }
 }
 pace();
}
function pace(){
 const slowOrFast=labRate!==1;
 for(const d of decks){const own=!slowOrFast;d.preservesPitch=own;d.webkitPreservesPitch=own;d.mozPreservesPitch=own}
 if(slowOrFast&&audio.playbackRate!==labRate)audio.playbackRate=labRate;
}
for(const ev of ['loadedmetadata','playing'])onAudio(ev,()=>{if(labRate!==1)pace()});
function setSound(f){
 if(!wire()){toast('This browser can’t do sound effects.');return}
 const was=labRate;lab.fx=f;labRate=f==='slow'?.84:f==='fast'?1.24:1;
 if(was!==labRate){cancelMix();audio.playbackRate=labRate}
 rebuild();
 if(wireless())toast('Effects don’t reach AirPlay speakers.');
}
function setVocals(low){if(!wire())return;lab.voc=low;rebuild()}

/* ---------- sheets ---------- */
function sheet(title,html){
 $('#sheet')?.remove();const d=document.createElement('div');d.id='sheet';d.innerHTML=`<div class="bx" role="dialog" aria-label="${title}"><h2>${title}</h2>${html}</div>`;
 d.onclick=e=>{if(e.target===d)d.remove()};document.body.append(d);return d;
}
addEventListener('popstate',()=>$('#sheet')?.remove());
addEventListener('keydown',e=>{if(e.key==='Escape')$('#sheet')?.remove()});
function vibesMenu(){
 const d=sheet('Vibes',[['visuals','star','Visuals','Trippy pictures that move to the music'],['sing','music','Sing along','Big words, quieter vocals'],['sound','mix','Sound lab',SOUNDS.find(x=>x[0]===lab.fx)[1]]].map(([k,i,t,s])=>`<button class="op" data-v="${k}">${ic(i)}<span><b>${t}</b><small>${s}</small></span></button>`).join(''));
 for(const b of $$('[data-v]',d))b.onclick=()=>{d.remove();b.dataset.v==='sound'?soundLab():openStage(b.dataset.v)};
}
function soundLab(){
 if(!Q.list[Q.i]){startMusic().then(ok=>ok&&soundLab());return}
 const d=sheet('Sound lab',SOUNDS.map(([k,t,s])=>`<button class="op" data-f="${k}" aria-pressed="${lab.fx===k}"><span><b>${t}</b><small>${s}</small></span></button>`).join('')+`<button class="op" data-voc aria-pressed="${lab.voc}"><span><b>Quieter vocals</b><small>Works with any sound above. Some songs keep more voice than others</small></span></button>`);
 const show=()=>{for(const b of $$('[data-f]',d))b.setAttribute('aria-pressed',b.dataset.f===lab.fx);$('[data-voc]',d).setAttribute('aria-pressed',lab.voc)};
 d.addEventListener('click',e=>{const b=e.target.closest('.op');if(!b)return;if(b.dataset.f)setSound(b.dataset.f);else setVocals(!lab.voc);if(audio.paused)toggleAudio();show();stageSync()});
}
// Something to play when nothing is: songs you know, shuffled
async function startMusic(){
 if(Q.list[Q.i]){if(audioPaused())toggleAudio();return true}
 const list=await songPool(false).catch(()=>[]);if(!list.length){toast('No music in your library yet');return false}
 await playTracks(shuffle(list.slice()).slice(0,60));return true;
}
let poolJob={};
function songPool(all){
 const k=U()+all;return poolJob[k]||=(async()=>{
  const get=o=>api(`/Items?${qs({userId:U(),Recursive:true,IncludeItemTypes:'Audio',EnableTotalRecordCount:false,ImageTypeLimit:1,EnableImageTypes:'Primary',...o})}`).then(r=>r.Items||[]);
  const known=all?[]:await get({Filters:'IsPlayed',SortBy:'PlayCount',SortOrder:'Descending',Limit:250});
  return known.length>=40?known:[...known,...await get({SortBy:'Random',Limit:250})];
 })().catch(e=>{delete poolJob[k];throw e});
}

/* ---------- stage: visuals + words ---------- */
let stage=null,bcJob=null;
const script=src=>new Promise((ok,no)=>{const s=document.createElement('script');s.src=src+'?1';s.onload=ok;s.onerror=()=>{s.remove();no(Error('Could not load the visuals'))};document.head.append(s)});
function loadVisuals(){return bcJob||=(async()=>{await script('visuals.min.js');await script('visuals-presets.min.js')})().catch(e=>{bcJob=null;throw e})}
async function openStage(kind){
 if(!wire()){toast('This browser can’t show visuals.');return}
 if(!await startMusic())return;
 wire();closeStage();
 if(npOpen){closeNP();history.replaceState({stage:1},'',location.hash)}else history.pushState({stage:1},'',location.hash);
 const el=document.createElement('div');el.id='stage';
 el.innerHTML=`<div class="art"></div><div class="words" aria-live="off"></div><button class="x" aria-label="Close">${ic('close')}</button><div class="hud"><div class="ti"></div><div class="bs"><button data-b="prev" aria-label="Previous song">${ic('prev')}</button><button data-b="pp" aria-label="Play or pause"></button><button data-b="next" aria-label="Next song">${ic('next')}</button><button data-b="vis">Visuals</button><button data-b="new">New visual</button><button data-b="words">Words</button><button data-b="voc">Quiet vocals</button><button data-b="sound">Sound</button></div></div>`;
 document.body.append(el);
 const st=stage={el,vis:false,words:kind==='sing',rows:[],track:null,viz:null,hadVoc:lab.voc,raf:0,cur:null};
 if(kind==='sing')setVocals(true);
 const awake=()=>{el.classList.remove('idle');clearTimeout(st.idle);st.idle=setTimeout(()=>el.classList.add('idle'),3500)};
 el.addEventListener('pointermove',awake);el.addEventListener('pointerdown',e=>{st.slept=el.classList.contains('idle');awake()});awake();
 $('.x',el).onclick=()=>history.back();
 el.addEventListener('click',e=>{
  const b=e.target.closest('[data-b]')?.dataset.b;if(st.slept){st.slept=false;return}
  if(!b){if(st.vis&&!e.target.closest('.hud'))nextVisual();return}
  if(b==='pp')toggleAudio();else if(b==='next')next();else if(b==='prev')prev();else if(b==='vis')showVisuals(!st.vis);else if(b==='new')nextVisual();
  else if(b==='words'){st.words=!st.words;stageSync()}else if(b==='voc'){setVocals(!lab.voc);stageSync()}else if(b==='sound')soundLab();
 });
 try{st.lock=await navigator.wakeLock?.request('screen')}catch{}
 if(stage!==st){st.lock?.release?.();return}
 stageSync();if(kind==='visuals')showVisuals(true);
 const tick=()=>{if(stage!==st)return;st.raf=requestAnimationFrame(tick);if(st.viz&&st.vis)try{st.viz.render()}catch{showVisuals(false)}if(st.words)sing(st)};tick();
}
function closeStage(){
 const st=stage;if(!st)return;stage=null;cancelAnimationFrame(st.raf);clearInterval(st.auto);clearTimeout(st.idle);st.lock?.release?.();st.el.remove();
 st.canvas?.getContext('webgl2')?.getExtension('WEBGL_lose_context')?.loseContext();
 if(lab.voc&&!st.hadVoc)setVocals(false);
}
addEventListener('popstate',closeStage);
addEventListener('keydown',e=>{if(!stage)return;if(e.key==='Escape'&&!$('#sheet'))history.back();else if(e.key===' '&&!e.target.closest?.('button')){e.preventDefault();toggleAudio()}else if(e.key==='ArrowRight')nextVisual()});
function stageSync(){
 const st=stage,t=Q.list[Q.i];if(!st||!t)return;const who=(t.Artists||[]).join(', ')||t.AlbumArtist||'',$b=n=>$(`[data-b=${n}]`,st.el);
 $('.ti',st.el).innerHTML=`${esc(t.Name)} <small>${esc(who)}</small>`;$('.art',st.el).style.backgroundImage=`url("${img(t,'Primary',400)}")`;
 $b('pp').innerHTML=ic(audioPaused()?'play':'pause');$b('vis').setAttribute('aria-pressed',st.vis);$b('words').setAttribute('aria-pressed',st.words);$b('voc').setAttribute('aria-pressed',lab.voc);
 $b('new').classList.toggle('hidden',!st.vis);st.el.classList.toggle('vis',st.vis);
 if(!st.words)$('.words',st.el).replaceChildren(),st.cur=null;
 if(st.words&&st.track!==t){
  st.track=t;st.rows=[];st.cur=null;$('.words',st.el).innerHTML='<p>Finding the words…</p>';
  resolveLyrics(t,false).catch(()=>null).then(d=>{
   if(stage!==st||st.track!==t)return;let rows=lyricRows(d);
   rows=rows.length&&isTimed(rows)?rows.map(r=>({t:Math.max(0,(r.Start+(+d.Metadata?.Offset||0))/1e7),x:r.Text})).sort((a,b)=>a.t-b.t):[];
   st.rows=rows;st.cur=null;if(!rows.length&&st.words)$('.words',st.el).innerHTML='<p>No timed words for this song. Try the next one.</p>';
  });
 }
}
for(const ev of ['play','pause','loadstart'])onAudio(ev,()=>stageSync());
function sing(st){
 const r=st.rows;if(!r.length)return;
 const t=audio.currentTime+.12;let i=r.length-1;while(i>=0&&r[i].t>t)i--;
 const from=i<0?0:r[i].t,to=r[i+1]?.t??Math.min(from+6,aDur()||from+6),sung=Math.min(to-from,Math.max(1.4,(r[i]?.x.length||0)*.085));
 // A long gap after a line: count the singer back in with dots
 const wait=to-t,gap=r[i+1]&&t>from+sung+1&&to-from-sung>4||i<0&&to>3,key=i+(gap?'g'+Math.min(4,Math.ceil(wait)):'');
 const box=$('.words',st.el);
 if(st.cur!==key){
  st.cur=key;const p=(x,c='')=>x?`<p class="${c}"><span>${esc(x)}</span></p>`:'';
  box.innerHTML=gap?`<p class="cur dots"><span>${'●'.repeat(Math.max(1,Math.min(4,Math.ceil(wait))))}</span></p>${p(r[i+1]?.x)}`:p(r[i-1]?.x)+p(r[i].x,'cur')+p(r[i+1]?.x);
 }
 $('.cur',box)?.style.setProperty('--p',gap?0:Math.min(100,(t-from)/sung*100).toFixed(1));
}
async function showVisuals(on){
 const st=stage;if(!st)return;st.vis=on;stageSync();
 if(st.canvas)st.canvas.style.display=on?'':'none';
 if(!on||st.viz)return;
 try{
  await loadVisuals();if(stage!==st)return;
  const make=butterchurn.default||butterchurn,packs=butterchurnPresets.default||butterchurnPresets;
  const c=st.canvas=document.createElement('canvas');st.el.prepend(c);
  const size=()=>{const k=Math.min(1,1280/Math.max(innerWidth,innerHeight))*(innerWidth<821?1.25:1);return[Math.round(innerWidth*k),Math.round(innerHeight*k)]};
  let [w,h]=size();c.width=w;c.height=h;
  const viz=make.createVisualizer(ctx,c,{width:w,height:h,pixelRatio:1,textureRatio:1});viz.connectAudio(lab.an);
  st.presets=packs.getPresets();st.names=shuffle(Object.keys(st.presets));st.n=-1;st.viz=viz;
  st.resize=()=>{if(stage!==st){removeEventListener('resize',st.resize);return}[w,h]=size();c.width=w;c.height=h;viz.setRendererSize(w,h)};addEventListener('resize',st.resize);
  nextVisual(0);st.auto=setInterval(()=>{if(!audio.paused&&!document.hidden)nextVisual()},24000);
 }catch(e){if(stage===st){st.vis=false;stageSync();toast('Visuals need a newer browser or graphics driver.')}}
}
function nextVisual(blend=2.5){const st=stage;if(!st?.viz||!st.vis)return;for(let k=0;k<4;k++)try{st.viz.loadPreset(st.presets[st.names[++st.n%st.names.length]],blend);return}catch{}}

/* ---------- Marquee TV ----------
   Channels made from the library. What's on is worked out from the clock, the same on every device, so nothing runs on the server. */
const TV={list:null,i:0,on:false,at:0};
const WEEK=6048e5,WEEK0=Date.UTC(2024,0,1,5);
const CHANNELS=[['Marquee One',x=>x.CommunityRating>=7],['Action Max',['Action']],['Laugh Track',['Comedy']],['Nightmare',['Horror']],['Orbit',['Science Fiction','Sci-Fi']],['Toon Town',['Animation']],['Quest',['Adventure','Fantasy']],['The Edge',['Thriller','Mystery']],['Underworld',['Crime']],['Date Night',['Romance']],['Big Feelings',['Drama']],['Rewind',x=>x.ProductionYear<2000],['Real Life',['Documentary']]];
const KIDCHANNELS=[['Cartoon Cloud',x=>x.kid==='cuddly'&&x.Genres.includes('Animation')],['Story Time',x=>x.kid==='cuddly'&&!x.Genres.includes('Animation')],['Silly Street',x=>x.kid==='bigger']];
function channel(name,items,anchor,ordered){
 const seen=new Set();items=items.filter(x=>{const m=(x.RunTimeTicks||0)/6e8;return m>=4&&m<=300&&!seen.has(x.Id)&&seen.add(x.Id)});
 if(!ordered){const k=new Map(items.map(x=>[x.Id,fhash(x.Id+name+anchor)]));items.sort((a,b)=>k.get(a.Id)-k.get(b.Id)||(a.Id<b.Id?-1:1))}
 const at=[0];for(const x of items)at.push(at[at.length-1]+x.RunTimeTicks/1e4);
 return{name,items,at,total:at[at.length-1],anchor};
}
function slotAt(ch,t){
 let p=(t-ch.anchor)%ch.total;if(p<0)p+=ch.total;let lo=0,hi=ch.items.length-1;while(lo<hi){const m=lo+hi+1>>1;ch.at[m]<=p?lo=m:hi=m-1}
 return{it:ch.items[lo],start:t-p+ch.at[lo],end:t-p+ch.at[lo+1]};
}
// Typical slot lengths in minutes when neither the episode nor series has one.
const kidsRegulars=new Map([['Bluey',7],['Peppa Pig',5],['PAW Patrol',11],['Barbie Dreamhouse Adventures',23],['Phineas and Ferb',11],['Sofia the First',23]]);
function kidsLineup(shows,day){
 const regular=[],rotate=[];
 for(const s of shows){
  if(kidsRegulars.has(s.Name))regular.push(s);
  else if(s.RunTimeTicks>=4*6e8&&s.RunTimeTicks<=60*6e8)rotate.push(s);
 }
 const names=[...kidsRegulars.keys()];
 regular.sort((a,b)=>names.indexOf(a.Name)-names.indexOf(b.Name));
 rotate.sort((a,b)=>fhash(a.Id+day)-fhash(b.Id+day));
 return regular.concat(rotate).slice(0,12);
}
function kidsEpisodes(s,eps){
 const ticks=s.RunTimeTicks||kidsRegulars.get(s.Name)*6e8;
 return eps.filter(e=>!e.OfficialRating||LITTLE.test(e.OfficialRating))
  .map(e=>e.RunTimeTicks?e:{...e,RunTimeTicks:ticks});
}
async function tvChannels(){
 const now=Date.now(),wk=WEEK0+Math.floor((now-WEEK0)/WEEK)*WEEK,day=Math.floor(now/864e5)*864e5,key=U()+kidsOnly()+day;
 if(TV.list&&TV.key===key&&now-TV.at<36e5)return TV.list;
 const common={userId:U(),Recursive:true,ImageTypeLimit:1,EnableImageTypes:'Primary,Backdrop,Thumb',EnableTotalRecordCount:false};
 let films,shows;
 if(kidsOnly()){const l=await kids();films=l.filter(x=>x.Type==='Movie');shows=l.filter(x=>x.Type==='Series'&&x.kid==='cuddly')}
 else[films,shows]=await Promise.all([api(`/Items?${qs({...common,IncludeItemTypes:'Movie',Fields:'Genres,ProductionYear'})}`).then(r=>r.Items||[]),api(`/Items?${qs({...common,IncludeItemTypes:'Series',Fields:'ProductionYear'})}`).then(r=>r.Items||[])]);
 // The same film can be in the library twice
 {const seen=new Set();films=films.filter(x=>{const k=x.Name+x.ProductionYear;return !seen.has(k)&&seen.add(k)})}
 const list=(kidsOnly()?KIDCHANNELS:CHANNELS).map(([n,w])=>channel(n,films.filter(typeof w==='function'?w:x=>w.some(g=>(x.Genres||[]).includes(g))),wk)).filter(c=>c.items.length>=4);
 const child=kidsOnly();
 const best=child?kidsLineup(shows,day):bestOf(shows).slice(0,Math.max(12,shows.length>>1)).sort((a,b)=>fhash(a.Id+day)-fhash(b.Id+day)).slice(0,6);
 const sets=await Promise.all(best.map(s=>api(`/Shows/${s.Id}/Episodes?${qs({userId:U(),EnableImages:!child,Limit:child?100:400})}`).then(r=>[s,(r.Items||[]).filter(e=>e.LocationType!=='Virtual'&&e.ParentIndexNumber)]).catch(()=>[s,[]])));
 let added=0;
 for(const [s,eps] of sets){
  const c=channel(s.Name,child?kidsEpisodes(s,eps):eps,0,true);
  if(c.items.length<5)continue;
  c.anchor=day-c.at[fhash(s.Id+day)%c.items.length];c.box=true;list.push(c);
  if(++added===(child?10:3))break;
 }
 list.forEach((c,i)=>c.no=i+1);TV.key=key;TV.at=now;return TV.list=list;
}
const slotName=it=>it.Type==='Episode'?`S${it.ParentIndexNumber}:E${it.IndexNumber??'?'} · ${it.Name}`:it.Name;
const hhmm=t=>new Date(t).toLocaleTimeString([],{hour:'2-digit',minute:'2-digit'});
async function tvGuide(){
 loading();const list=await tvChannels();if(!onFun('tv'))return;
 if(!list.length){page('Marquee TV','','<div class="empty">Not enough films or shows yet to run a channel.</div>');return}
 const PX=innerWidth<821?3.2:4.4,now=Date.now(),t0=Math.floor((now-10*6e4)/18e5)*18e5,span=6*36e5,w=Math.round(span/6e4*PX),x=t=>(t-t0)/6e4*PX;
 let times='';for(let t=t0;t<t0+span;t+=18e5)times+=`<span style="left:${x(t)}px">${hhmm(t)}</span>`;
 const rows=list.map((c,i)=>{
  let h='',t=t0+1;for(let n=0;t<t0+span&&n<90;n++){const s=slotAt(c,t),l=Math.max(0,x(s.start)),r=Math.min(w,x(s.end)),on=s.start<=now&&s.end>now;
   h+=`<button class="slot ${on?'now':''}" style="left:${l}px;width:${Math.max(4,r-l-4)}px" ${on?`data-tune="${i}"`:`data-info="${s.it.SeriesId||s.it.Id}"`} title="${esc(slotName(s.it))}"><b>${esc(slotName(s.it))}</b><small>${hhmm(s.start)} – ${hhmm(s.end)}</small></button>`;t=s.end+1}
  return`<div class="line"><button class="chn" data-tune="${i}"><span><small>CH ${String(c.no).padStart(2,'0')}</small><b>${esc(c.name)}</b></span></button><div class="slots">${h}</div></div>`}).join('');
 page('Marquee TV','Always on. Tune in and you land wherever the film or show is right now. Up and down arrows, or a swipe, change channel.',`<div class="btns" style="margin:0 0 20px"><button class="btn pri" data-tune="${Math.min(TV.i,list.length-1)}">${ic('play')}Turn on the TV</button></div><div class="epg" style="--w:${w}px"><div class="in"><div class="times">${times}</div>${rows}<div class="hand" style="left:calc(var(--ch) + ${x(now)}px)"></div></div></div>`);
 main().firstElementChild.onclick=e=>{const b=e.target.closest('[data-tune],[data-info]');if(!b)return;if(b.dataset.tune!==undefined)tune(+b.dataset.tune,true);else location.hash='#/item/'+b.dataset.info};
 clearInterval(TV.guide);TV.guide=setInterval(()=>{if(!onFun('tv')||!$('.epg'))clearInterval(TV.guide);else if(!vpOpen&&!document.hidden&&Date.now()-now>12e4&&$('.epg').scrollLeft<40)tvGuide()},3e4);
}
function noise(ch){
 let el=$('#static');if(!el){el=document.createElement('div');el.id='static';el.innerHTML='<canvas width="160" height="90"></canvas><div class="no"></div>';document.body.append(el)}
 el.classList.remove('off');TV.shown=Date.now();$('.no',el).innerHTML=`${String(ch.no).padStart(2,'0')}<small>${esc(ch.name)}</small>`;
 const g=$('canvas',el).getContext('2d'),d=g.createImageData(160,90);cancelAnimationFrame(TV.raf);let last=0;
 const draw=t=>{if(!el.isConnected||el.classList.contains('off'))return;if(t-last>45){last=t;for(let i=0;i<d.data.length;i+=4){d.data[i]=d.data[i+1]=d.data[i+2]=Math.random()*190;d.data[i+3]=255}g.putImageData(d,0,0)}if(!calm())TV.raf=requestAnimationFrame(draw)};draw(99);
 clearTimeout(TV.hide);TV.hide=setTimeout(clearNoise,12000);
}
function clearNoise(){const el=$('#static');if(el&&!el.classList.contains('off')){el.classList.add('off');setTimeout(()=>{if(el.classList.contains('off'))el.remove()},400)}}
function tune(i,now){
 const n=TV.list.length;TV.i=(i+n)%n;TV.on=true;const ch=TV.list[TV.i],turn=TV.turn=(TV.turn||0)+1;noise(ch);if(vpOpen)$('#vp video')?.pause();
 clearTimeout(TV.t);
 const go=async()=>{
  let t=Date.now(),s=slotAt(ch,t);if(s.end-t<15e3)s=slotAt(ch,t=s.end+1);
  try{await playVideo(s.it.Id,Math.max(0,Math.floor((t-s.start)*1e4)),{tv:true})}catch{}
  if(TV.turn===turn&&!vpOpen){TV.on=false;clearNoise();toast('That channel has no signal. Try another.')}
 };
 if(now)go();else TV.t=setTimeout(go,650); // flicking past channels shouldn't start a film on each one
}
const tvLive=()=>TV.on&&vpOpen&&V?.opts?.tv;
function tvBar(){
 const vp=$('#vp'),ch=TV.list[TV.i];if($('.tvbar',vp)||!$('.bot',vp))return;
 vp.classList.add('tv');const b=document.createElement('div');b.className='tvbar';
 b.innerHTML=`<span class="bug"><em>LIVE</em>${String(ch.no).padStart(2,'0')} ${esc(ch.name)}</span><button data-c="1">Channel +</button><button data-c="-1">Channel −</button><button data-r>Start from the beginning</button>`;
 $('.bot',vp).prepend(b);
 b.onclick=e=>{const x=e.target.closest('button');if(!x)return;e.stopPropagation();if(x.dataset.c)tune(TV.i+ +x.dataset.c);else{TV.on=false;playVideo(V.id,0)}};
 let y0=null,x0=0;vp.addEventListener('touchstart',e=>{y0=e.touches.length===1&&!e.target.closest('input,.menu')?e.touches[0].clientY:null;x0=e.touches[0].clientX},{passive:true});
 vp.addEventListener('touchend',e=>{if(y0===null)return;const dy=e.changedTouches[0].clientY-y0,dx=e.changedTouches[0].clientX-x0;y0=null;if(Math.abs(dy)>80&&Math.abs(dy)>Math.abs(dx)*1.5)tune(TV.i+(dy<0?1:-1))},{passive:true});
}
document.addEventListener('playing',e=>{if(TV.on&&e.target.closest?.('#vp'))setTimeout(clearNoise,Math.max(0,700-(Date.now()-TV.shown)))},true);
document.addEventListener('ended',e=>{if(tvLive()&&e.target.closest?.('#vp')){e.stopImmediatePropagation();tune(TV.i,true)}},true);
addEventListener('keydown',e=>{if(!tvLive())return;const d={ArrowUp:1,PageUp:1,ArrowDown:-1,PageDown:-1}[e.key];if(d){e.preventDefault();tune(TV.i+d)}});

/* ---------- film glow ---------- */
const glowOn=()=>S.get('glow',true)&&!navigator.connection?.saveData;
function glow(vp){
 const v=$('video',vp);let c=$('.glow',vp);
 if(!glowOn()||V?.external||!v){if(c){c.remove();vp.classList.remove('glows')}return}
 if(!c){c=document.createElement('canvas');c.className='glow';c.width=32;c.height=18;vp.prepend(c);vp.classList.add('glows');c.g=c.getContext('2d')}
 if(v.readyState<2||v.paused&&c.done||document.hidden)return;
 // No bars, nothing to light
 const k=v.videoWidth/v.videoHeight/(vp.clientWidth/vp.clientHeight);if(Math.abs(k-1)<.02){c.style.display='none';return}c.style.display='';
 c.g.globalAlpha=c.done?.3:1;try{c.g.drawImage(v,0,0,32,18);c.done=true}catch{c.remove();S.set('glow',false)}
}
setInterval(()=>{
 const vp=$('#vp');
 if(!vp||!vpOpen){if(TV.on&&!vpOpen&&!$('#static'))TV.on=false;return}
 glow(vp);
 if(TV.on&&TG.on){TV.on=false;$('.tvbar',vp)?.remove();vp.classList.remove('tv')} // a watch-together room takes over from the channel
 if(tvLive()){tvBar();if(V.next)V.next=null}
},120);
addEventListener('popstate',()=>{TV.turn=(TV.turn||0)+1;clearTimeout(TV.t);clearNoise();TV.on=false});

/* ---------- Guess the song ---------- */
let quiz=null;
function quizStart(){
 quizStop();const best=S.get('quizBest:'+U(),0);
 page('Guess the song','Ten songs from your library. The faster you tap, the more you score.',`<div class="mid">${best?`<p>Your best: <b>${best}</b></p>`:''}<div class="btns"><button class="btn pri" data-q="0">${ic('play')}Songs I play</button><button class="btn" data-q="1">Any song</button></div></div>`);
 for(const b of $$('[data-q]'))b.onclick=()=>quizGo(b.dataset.q==='1');
}
function quizStop(){if(!quiz)return;clearInterval(quiz.t);clearTimeout(quiz.w);quiz.a.pause();quiz.a.removeAttribute('src');quiz=null}
addEventListener('hashchange',()=>{if(!onFun('quiz'))quizStop()});
async function quizGo(all){
 if(!audio.paused)audio.pause();
 const a=new Audio();a.src=SILENCE;a.play().catch(()=>{}); // unlocks sound on iPhone during the tap
 const q=quiz={a,all,n:0,score:0,res:[],songs:[]};loading();
 let list=await songPool(all).catch(()=>[]);if(quiz!==q)return;
 const seen=new Set();list=shuffle(list.slice()).filter(t=>{const k=fold(t.Name);return t.RunTimeTicks>6e8&&!seen.has(k)&&seen.add(k)});
 if(list.length<8){quizStop();page('Guess the song','','<div class="empty">Add a few more songs to play this.</div>');return}
 q.pool=list;q.songs=list.slice(0,10);quizRound(q);
}
const who=t=>t.Artists?.[0]||t.AlbumArtist||'';
function quizRound(q){
 if(quiz!==q)return;const t=q.songs[q.n];if(!t)return quizEnd(q);
 const others=q.pool.filter(x=>x!==t),mates=others.filter(x=>who(x)===who(t)),wrong=[];
 for(const x of [...shuffle(mates).slice(0,1),...shuffle(others)]){if(wrong.length<3&&!wrong.includes(x))wrong.push(x)}
 const opts=shuffle([t,...wrong]),LEN=15;let tries=0,t0=0,done=false;
 main().innerHTML=`<div class="page fun"><div class="quiz"><div class="top"><span>${q.n+1} of ${q.songs.length}</span><span>${q.score}</span></div><div class="cov"><div class="bars">${'<i></i>'.repeat(7)}</div></div><div class="tb"><i></i></div><div class="ans">${opts.map((o,i)=>`<button data-o="${i}">${esc(o.Name)}<small>${esc(who(o))}</small></button>`).join('')}</div></div></div>`;
 const a=q.a,at=t.RunTimeTicks/1e7*(.25+Math.random()*.35),bar=$('.tb i');
 const skip=()=>{if(quiz!==q||done)return;q.songs.splice(q.n,1);const more=q.pool.find(x=>!q.songs.includes(x)&&x!==t&&!q.bad?.has(x.Id));(q.bad||=new Set()).add(t.Id);if(more)q.songs.push(more);quizRound(q)};
 const load=()=>{a.src=audioUrl(t,tries?2:0);a.volume=1;a.play().catch(()=>{})};
 a.onloadedmetadata=()=>{try{a.currentTime=at}catch{}};
 a.onerror=()=>{if(done||quiz!==q)return;if(!tries++)load();else skip()};
 load();clearInterval(q.t);const since=Date.now();
 q.t=setInterval(()=>{
  if(quiz!==q)return;
  if(!t0){if(!a.paused&&a.readyState>2&&!a.seeking&&a.currentTime>.3)t0=Date.now();else if(Date.now()-since>15000){clearInterval(q.t);skip()}return}
  const p=1-(Date.now()-t0)/LEN/1000;bar.style.transform=`scaleX(${Math.max(0,p)})`;if(p<=0)pick(-1);
 },80);
 const pick=i=>{
  if(done||quiz!==q)return;done=true;clearInterval(q.t);const ok=opts[i]===t,secs=t0?(Date.now()-t0)/1000:0;
  if(ok)q.score+=Math.round(100-Math.min(LEN,secs)/LEN*70);q.res.push(ok);
  $$('.ans button').forEach((b,k)=>{b.disabled=true;if(opts[k]===t)b.classList.add('ok');else if(k===i)b.classList.add('no')});
  const c=$('.cov'),s=img(t,'Primary',500);c.innerHTML='';if(s)c.style.backgroundImage=`url("${s}")`;$('.quiz .top span:last-child').textContent=q.score;
  q.w=setTimeout(()=>{q.n++;quizRound(q)},2600);
 };
 for(const b of $$('.ans button'))b.onclick=()=>pick(+b.dataset.o);
}
function quizEnd(q){
 const k='quizBest:'+U(),old=S.get(k,0),rec=q.score>old,right=q.res.filter(Boolean).length,all=q.all;if(rec)S.set(k,q.score);quizStop();if(rec&&q.score)confetti();
 main().innerHTML=`<div class="page fun"><a class="back2" href="#/fun">‹ Playground</a><div class="quiz"><div class="big">${q.score}</div><p>${right} of ${q.res.length} right. ${rec?'New best!':'Your best is '+old+'.'}</p><div class="res">${q.res.map(x=>`<i class="${x?'y':'n'}"></i>`).join('')}</div><button class="btn pri" id="again">Play again</button></div></div>`;
 $('#again').onclick=()=>quizGo(all);
}

/* ---------- films for Movie match and crates ---------- */
async function filmPool(n){
 if(kidsOnly())return pickSome((await kids()).filter(x=>x.Type==='Movie'&&x.kid==='cuddly'),n);
 const r=await api(`/Items?${qs({userId:U(),Recursive:true,IncludeItemTypes:'Movie',IsPlayed:false,SortBy:'Random',Limit:n+10,ImageTypes:'Primary',Fields:'ProductionYear,Genres,CommunityRating,CriticRating,Overview',ImageTypeLimit:1,EnableImageTypes:'Primary',EnableTotalRecordCount:false})}`);
 const seen=new Set();return(r.Items||[]).filter(x=>{const k=x.Name+x.ProductionYear;return !seen.has(k)&&seen.add(k)}).slice(0,n);
}
const filmLine=x=>[x.ProductionYear,T(x.RunTimeTicks),x.CommunityRating&&'★ '+x.CommunityRating.toFixed(1),(x.Genres||[]).slice(0,2).join(', ')].filter(Boolean).join(' · ');

/* ---------- Movie match ---------- */
let mm=null;
const mmApi=(code,opt)=>fetch(MUSIC_API+'/match'+(code?'/'+code:'')+(opt?'':'?dev='+encodeURIComponent(devId)),{method:opt?'POST':'GET',headers:{'X-Emby-Token':auth.token,'Content-Type':'application/json'},body:opt?JSON.stringify({dev:devId,...opt}):undefined}).then(async r=>{const j=await r.json().catch(()=>({}));if(!r.ok)throw Object.assign(Error(j.error||'Could not reach the game'),{status:r.status});return j});
async function matchPage(code){
 clearInterval(mm?.t);mm=null;
 if(!MUSIC_API){page('Movie match','','<div class="empty">This needs Marquee’s own server.</div>');return}
 if(code)return matchJoin(code.toUpperCase().replace(/[^A-Z0-9]/g,'').slice(0,5));
 page('Movie match','Everyone swipes the same 20 unwatched films on their own phone. A film you all want is a match.','<div class="mid"><div class="btns"><button class="btn pri" id="mmnew">Start a game</button></div><div id="open"></div></div>');
 $('#mmnew').onclick=async e=>{e.currentTarget.disabled=true;try{const f=await filmPool(20);if(f.length<2)throw Error('No unwatched films left to swipe');const r=await mmApi('',{items:f.map(x=>x.Id),kids:kidsOnly()});location.hash='#/fun/match/'+r.code}catch(x){toast(x.message);const b=$('#mmnew');if(b)b.disabled=false}};
 const look4=async()=>{const r=await mmApi('').catch(()=>null),box=$('#open');if(!box||!r)return;const l=r.rooms.filter(x=>!kidsOnly()||x.kids);box.innerHTML=l.length?'<h2 style="justify-content:center">Waiting for you</h2><div class="btns">'+l.map(x=>`<a class="btn" href="#/fun/match/${x.code}">Join ${esc(x.host)}</a>`).join('')+'</div>':''};
 look4();const me=mm={};me.t=setInterval(()=>{if(mm!==me||!$('#open'))clearInterval(me.t);else if(!document.hidden)look4()},4000);
}
async function matchJoin(code){
 loading();const m=mm={code,seen:new Set()};let r,films;
 try{r=await mmApi(code);if(kidsOnly()&&!r.kids)throw Error('That game has films for grown-ups');
  films=(await api(`/Items?${qs({userId:U(),Ids:r.items.join(','),Fields:'ProductionYear,Genres,Overview',ImageTypeLimit:1})}`)).Items||[];
 }catch(e){if(mm===m)page('Movie match','',`<div class="mid"><p>${esc(e.message)}.</p><div class="btns"><a class="btn pri" href="#/fun/match">Start a new one</a></div></div>`);return}
 if(mm!==m||!onFun('match'))return;
 const by=new Map(films.map(x=>[x.Id,x]));m.films=r.items.map(i=>by.get(i)).filter(Boolean);m.mine={...r.mine};r.matches.forEach(x=>m.seen.add(x));m.by=by;
 page('Movie match','','<div class="mid"><div class="who"></div><div id="swipe"></div></div>');
 const url=location.origin+location.pathname+'#/fun/match/'+code;
 m.show=s=>{
  m.last=s;if(!$('.who'))return;$('.who').innerHTML=s.people.map(p=>`<span>${esc(p.name)}${p.me?' (you)':''} · ${p.done}/${r.items.length}</span>`).join('')+`<button class="btn" id="inv" style="padding:6px 14px;font-size:13px">Invite · ${code}</button>`;
  $('#inv').onclick=()=>{if(navigator.share)navigator.share({title:'Pick a film with me',url}).catch(()=>{});else navigator.clipboard?.writeText(url).then(()=>toast('Link copied'),()=>toast(url))};
  for(const id of s.matches)if(!m.seen.has(id)){m.seen.add(id);confetti();toast('It’s a match: '+(by.get(id)?.Name||'a film'))}
  if(m.ended)matchEnd(m);
 };
 m.show(r);matchCard(m);
 m.t=setInterval(async()=>{if(mm!==m||!onFun('match')){clearInterval(m.t);return}if(document.hidden)return;try{m.show(await mmApi(code))}catch(e){if(e.status===404){clearInterval(m.t);toast('That game has finished')}}},2500);
}
function matchCard(m){
 const left=m.films.filter(x=>!(x.Id in m.mine)),box=$('#swipe');if(!box)return;if(!left.length){m.ended=true;matchEnd(m);return}
 const cardHtml=(x,top)=>`<div class="sw" ${top?'id="sw"':''} style="background-image:url('${img(x,'Primary',600)}')">${top?'<span class="st y">YES</span><span class="st n">NOPE</span>':''}<div class="c">${esc(x.Name)}<small>${esc(filmLine(x))}</small></div></div>`;
 box.innerHTML=`<div class="deck">${left[1]?cardHtml(left[1]):''}${cardHtml(left[0],true)}</div><div class="votes"><button class="n" aria-label="No">${ic('close')}</button><button class="y" aria-label="Yes">${ic('heart')}</button></div>`;
 const c=$('#sw');let x0=null,dx=0,gone=false;
 const vote=yes=>{if(gone)return;gone=true;m.mine[left[0].Id]=yes;c.style.transition='transform .28s ease-in';c.style.transform=`translateX(${yes?130:-130}vw) rotate(${yes?24:-24}deg)`;
  const send=n=>mmApi(m.code,{id:left[0].Id,yes}).then(s=>mm===m&&m.show(s)).catch(()=>{if(n)setTimeout(()=>send(n-1),1500)});send(3);setTimeout(()=>mm===m&&matchCard(m),220)};
 c.onpointerdown=e=>{x0=e.clientX;dx=0;c.setPointerCapture(e.pointerId);c.style.transition=''};
 c.onpointermove=e=>{if(x0===null||gone)return;dx=e.clientX-x0;c.style.transform=`translateX(${dx}px) rotate(${dx/16}deg)`;$('.st.y',c).style.opacity=Math.max(0,Math.min(1,dx/80));$('.st.n',c).style.opacity=Math.max(0,Math.min(1,-dx/80))};
 c.onpointerup=c.onpointercancel=e=>{if(x0===null)return;x0=null;if(e.type==='pointerup'&&Math.abs(dx)>85)vote(dx>0);else if(!gone){c.style.transition='transform .2s';c.style.transform='';$$('.st',c).forEach(s=>s.style.opacity=0)}};
 $('.votes .y').onclick=()=>vote(true);$('.votes .n').onclick=()=>vote(false);m.vote=vote;
}
addEventListener('keydown',e=>{if(mm?.vote&&onFun('match')&&$('#sw')&&!vpOpen&&!stage){if(e.key==='ArrowRight')mm.vote(true);else if(e.key==='ArrowLeft')mm.vote(false)}});
function matchEnd(m){
 const box=$('#swipe'),s=m.last;if(!box)return;const alone=s.people.length<2,busy=!alone&&s.people.some(p=>p.done<m.films.length);
 const list=(alone?m.films.filter(x=>m.mine[x.Id]):s.matches.map(i=>m.by.get(i)).filter(Boolean)),sig=[alone,busy,...list.map(x=>x.Id)].join();if(m.sig===sig&&$('.endd'))return;m.sig=sig;
 box.innerHTML=`<div class="endd"><h2 style="justify-content:center">${alone?'Your yes pile':list.length?(s.people.length>2?'You all want these':'You both want these'):busy?'Nothing yet':'No matches this time'}</h2><p style="color:var(--dim)">${alone?'Nobody else has joined. Send the invite to compare.':busy?'Still waiting for the others to finish.':''}</p><div class="fungrid" style="grid-template-columns:repeat(auto-fill,minmax(130px,1fr));text-align:left">${list.map(x=>card(x)).join('')}</div><div class="btns">${list.length>1?'<button class="btn pri" id="fate">Pick one for us</button>':''}<a class="btn" href="#/fun/match">New game</a></div></div>`;
 if($('#fate'))$('#fate').onclick=()=>crateOpen(list,$('.endd'));
}

/* ---------- film crates ---------- */
const RARE=[[8.3,'Legendary','#d99a00'],[7.6,'Epic','#a63df0'],[7,'Rare','#2f7bff'],[6,'Uncommon','#1f9d57'],[0,'Wildcard','#6d7480']];
const rarity=x=>RARE.find(r=>(x.CommunityRating||0)>=r[0]);
function cratePage(){
 page('Film crate','One unwatched film from your library, picked by luck. Better ratings are rarer colours.',`<div id="crate" class="mid"><div class="btns"><button class="btn pri" id="crk">Open a crate</button></div></div>`);
 $('#crk').onclick=async e=>{e.currentTarget.disabled=true;try{const f=await filmPool(40);if(f.length<3)throw Error('No unwatched films left');crateOpen(f,$('#crate'))}catch(x){toast(x.message);cratePage()}};
}
function crateOpen(films,box){
 if(!box)return;const W=140,N=42,win=films[Math.random()*films.length|0],strip=[];while(strip.length<N)strip.push(...shuffle(films.slice()));strip.length=N;strip[N-6]=win;
 box.innerHTML=`<div class="reel"><div class="strip">${strip.map(x=>`<div class="it" style="--rc:${rarity(x)[2]};background-image:url('${img(x,'Primary',260)}')"></div>`).join('')}</div></div><div id="dropped"></div>`;
 const s=$('.strip',box),mid=$('.reel',box).clientWidth/2,to=-((N-6)*W+65-mid)+(Math.random()*90-45),secs=calm()?.1:5.6;
 s.style.transform=`translateX(${mid-65}px)`;s.getBoundingClientRect();s.style.transition=`transform ${secs}s cubic-bezier(.08,.72,.08,1)`;s.style.transform=`translateX(${to}px)`;
 setTimeout(()=>{
  const d=$('#dropped',box);if(!d?.isConnected)return;const r=rarity(win);if(win.CommunityRating>=7.6)confetti();
  d.innerHTML=`<div class="won" style="--rc:${r[2]}"><div class="po" style="background-image:url('${img(win,'Primary',500)}')"></div><div class="tx"><span class="rr">${r[1]}</span><h2>${esc(win.Name)}</h2><p>${esc(filmLine(win))}</p><div class="btns" style="justify-content:flex-start;margin-top:14px"><button class="btn pri" data-play="${win.Id}" data-type="Movie">${ic('play')}Play</button><a class="btn" href="#/item/${win.Id}">More info</a><button class="btn" id="re">Open another</button></div></div></div>`;
  if(d.getBoundingClientRect().bottom>innerHeight-90)d.scrollIntoView({behavior:'smooth',block:'center'});
  $('#re').onclick=()=>onFun('crate')?(cratePage(),$('#crk').click()):crateOpen(films,box);
 },secs*1000+150);
}
