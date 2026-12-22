// Moving covers on Now Playing and album pages: node tests/cover_motion.js (needs Playwright). SHOTS=<folder> saves pictures.
const {chromium}=require('playwright'),http=require('http'),fs=require('fs'),path=require('path'),assert=require('node:assert');
const root=path.join(__dirname,'..'),shots=process.env.SHOTS;
const art=`data:image/svg+xml,${encodeURIComponent('<svg xmlns="http://www.w3.org/2000/svg" width="800" height="800"><defs><linearGradient id="s" x2="0" y2="1"><stop stop-color="#2b1055"/><stop offset=".55" stop-color="#d5446f"/><stop offset="1" stop-color="#ffb36b"/></linearGradient></defs><rect width="800" height="800" fill="url(#s)"/><circle cx="400" cy="430" r="130" fill="#ffe3a8"/><path d="M0 560 170 420 300 540 470 380 640 530 800 430V800H0Z" fill="#4a1c55"/><path d="M0 680 220 560 430 690 610 590 800 680V800H0Z" fill="#1d0b2e"/></svg>')}`;
(async()=>{
 const server=http.createServer((q,r)=>{
  const f=path.join(root,path.basename(q.url.split('?')[0])||'index.html');
  if(!fs.existsSync(f)||!fs.statSync(f).isFile()){r.writeHead(404).end();return}
  r.writeHead(200,{'Content-Type':{'.html':'text/html','.js':'text/javascript'}[path.extname(f)]||'application/octet-stream'});r.end(fs.readFileSync(f));
 }).listen(0,'127.0.0.1');
 await new Promise(ok=>server.once('listening',ok));
 const browser=await chromium.launch(),errors=[];
 async function open(opts={}){
  const page=await (await browser.newContext({serviceWorkers:'block',viewport:{width:390,height:844},deviceScaleFactor:2,...opts})).newPage();
  page.on('pageerror',e=>errors.push(e.message));
  await page.goto(`http://127.0.0.1:${server.address().port}/index.html`);await page.waitForSelector('#lf');
  await page.evaluate(async art=>{
   auth={servers:[],token:'x',userId:'u',userName:'Test'};
   img=()=>art;api=async()=>({Items:[]});loadAudio=()=>{};djFetchPlan=()=>{};rcPush=()=>{};cacheFull=()=>{};npLookup=()=>{};
   shell();Q.list=[0,1].map(i=>({Id:'t'+i,Name:'Song '+(i+1),Artists:['Artist'],Album:'Album',Type:'Audio'}));Q.i=0;renderMini();
   await albumPage({Id:'a',Type:'MusicAlbum',Name:'Album',AlbumArtists:[]});
  },art);
  return page;
 }
 const pose=(p,box)=>p.evaluate(box=>{const c=getComputedStyle(document.querySelector(box+' .move i'));return[+c.scale,...c.translate.split(' ').map(parseFloat),parseFloat(c.rotate)]},box);
 const gap=(a,b)=>Math.max(...a.map((x,i)=>Math.abs(x-b[i])));
 const p=await open();
 const a=await pose(p,'.dhero');await p.waitForTimeout(1500);assert(gap(a,await pose(p,'.dhero'))>.01,'album cover moves');
 if(shots)await p.screenshot({path:path.join(shots,'album.png')});
 await p.evaluate(()=>openNP());await p.waitForTimeout(600);
 const still=await pose(p,'.dhero');await p.waitForTimeout(500);assert.deepEqual(await pose(p,'.dhero'),still,'the page under the player rests');
 // redrawing the player must not make the cover jump
 const jump=await p.evaluate(()=>{const g=()=>+getComputedStyle(document.querySelector('#np .move i')).scale,x=g();renderNP();return Math.abs(g()-x)});
 assert(jump<.004,'carries on after a redraw, got '+jump);
 // never shows an edge of the picture, at any moment
 const edge=await p.evaluate(()=>{
  const i=document.querySelector('#np .move i'),w=i.offsetWidth,an=i.getAnimations();let worst=1e9;
  for(const x of an)x.pause();
  for(let t=0;t<900;t+=.7){
   for(const x of an)x.currentTime=t*1000;
   const c=getComputedStyle(i),s=+c.scale,r=-parseFloat(c.rotate)*Math.PI/180,[tx,ty=0]=c.translate.split(' ').map(v=>parseFloat(v)*w/100);
   for(const[x,y]of[[-1,-1],[1,-1],[-1,1],[1,1]]){const u=x*w/2-tx,v=y*w/2-ty;
    worst=Math.min(worst,s*w/2-Math.abs(u*Math.cos(r)-v*Math.sin(r)),s*w/2-Math.abs(u*Math.sin(r)+v*Math.cos(r)))}
  }
  for(const x of an)x.play();return worst});
 assert(edge>=0,'edge showing by '+edge);
 if(shots)await p.screenshot({path:path.join(shots,'player.png')});
 await p.evaluate(()=>{S.set('coverMotion',false);renderNP()});assert.equal(await p.locator('#np .move').count(),0,'off in Settings');
 const q=await open({reducedMotion:'reduce'});assert.equal(await q.locator('.dhero .move').isVisible(),false,'reduced motion');
 assert.deepEqual(errors,[]);await browser.close();server.close();console.log('ok');
})().catch(e=>{console.error(e);process.exit(1)});
