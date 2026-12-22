// Opens the app in a real browser with four made-up songs and no server. Used by swipe.js and motion.js.
const {chromium}=require('playwright'),http=require('http'),fs=require('fs'),path=require('path'),assert=require('node:assert');
const root=path.join(__dirname,'..'),shots=process.env.SHOTS;
const cover=n=>`data:image/svg+xml,${encodeURIComponent(`<svg xmlns="http://www.w3.org/2000/svg" width="400" height="400"><rect width="400" height="400" fill="hsl(${n*75+200} 65% 55%)"/><circle cx="200" cy="200" r="110" fill="hsl(${n*75+240} 70% 75%)"/></svg>`)}`;
module.exports=async()=>{
 const server=http.createServer((q,r)=>{
  const f=path.join(root,path.basename(q.url.split('?')[0])||'index.html');
  if(!fs.existsSync(f)||!fs.statSync(f).isFile()){r.writeHead(404).end();return}
  r.writeHead(200,{'Content-Type':{'.html':'text/html','.js':'text/javascript','.svg':'image/svg+xml'}[path.extname(f)]||'application/octet-stream'});r.end(fs.readFileSync(f));
 }).listen(0,'127.0.0.1');
 await new Promise(ok=>server.once('listening',ok));
 const browser=await chromium.launch(),errors=[];
 async function open(opts){
  const page=await (await browser.newContext({serviceWorkers:'block',...opts})).newPage();
  page.on('pageerror',e=>errors.push(e.message));
  await page.goto(`http://127.0.0.1:${server.address().port}/index.html`);
  await page.waitForSelector('#lf');
  await page.evaluate(covers=>{
   auth={servers:[],token:'x',userId:'u',userName:'Test'};
   img=t=>covers[+t?.Id?.slice(1)]||'';api=async()=>({});loadAudio=()=>{};djFetchPlan=()=>{};rcPush=()=>{};cacheFull=()=>{};npLookup=()=>{};
   shell();main().innerHTML='<div class="page" style="height:3000px"><h1>Music</h1></div>';
   Q.list=covers.map((_,i)=>({Id:'t'+i,Name:'Song number '+(i+1),Artists:['Artist '+(i+1)],Album:'Test album',Type:'Audio'}));Q.i=1;renderMini();
  },[0,1,2,3].map(cover));
  page.i=()=>page.evaluate(()=>Q.i);
  page.y=()=>page.evaluate(()=>{const n=document.querySelector('#np');return n?Math.round(n.getBoundingClientRect().top):null});
  page.shot=async n=>shots&&page.screenshot({path:path.join(shots,n+'.png')});
  page.mid=async q=>{const b=await page.locator(q).first().boundingBox();return[b.x+b.width/2,b.y+b.height/2]};
  return page;
 }
 return{open,errors,done:async()=>{assert.deepEqual(errors,[]);await browser.close();server.close();console.log('ok')}};
};
