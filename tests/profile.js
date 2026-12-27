// The profile button, and two people on one device: node tests/profile.js (needs Playwright). SHOTS=<folder> saves pictures.
const {chromium}=require('playwright'),http=require('http'),fs=require('fs'),path=require('path'),assert=require('node:assert');
const root=path.join(__dirname,'..'),shots=process.env.SHOTS;
const LOOKS={ann:{theme:'kuromi'},bea:{theme:'baby'},cat:{theme:''}};
(async()=>{
 const logins=[],revoked=[],seen=[]; // a stand-in Jellyfin: a token is "<name>|<device>"
 const server=http.createServer(async(q,r)=>{
  const url=new URL(q.url,'http://x'),p=url.pathname,h=q.headers.authorization||'',token=/ Token="([^"]*)"/.exec(h)?.[1]||q.headers['x-emby-token'];
  const json=(o,code=200)=>{r.writeHead(code,{'Content-Type':'application/json'});r.end(JSON.stringify(o))};
  let body='';for await(const c of q)body+=c;
  if(p==='/config.js'){r.writeHead(200,{'Content-Type':'text/javascript'});return r.end('')}
  if(p==='/System/Info/Public')return json({});
  if(p==='/Users/AuthenticateByName'){
   const {Username:n,Pw}=JSON.parse(body),dev=/DeviceId="([^"]*)"/.exec(h)[1];if(!LOOKS[n]||Pw!=='pw')return json({},401);
   logins.push({n,dev});return json({AccessToken:n+'|'+dev,User:{Id:'id-'+n,Name:n,PrimaryImageTag:n==='bea'?'t1':undefined}});
  }
  if(p==='/UserImage'){r.writeHead(200,{'Content-Type':'image/svg+xml'});return r.end('<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 9 9"><path fill="#4aa" d="M0 0h9v9H0z"/><circle cx="4.5" cy="4.500" r="3" fill="#fe9"/></svg>')}
  const f=path.join(root,path.basename(p)||'index.html');
  if(q.method==='GET'&&!p.startsWith('/api')&&fs.existsSync(f)&&fs.statSync(f).isFile()){r.writeHead(200,{'Content-Type':{'.html':'text/html','.js':'text/javascript','.svg':'image/svg+xml'}[path.extname(f)]||'application/octet-stream'});return r.end(fs.readFileSync(f))}
  if(p==='/Sessions/Logout'){revoked.push(token);return json({})}
  if(!token||revoked.includes(token))return json({},p.startsWith('/api')?403:401);
  const n=token.split('|')[0];seen.push(n);
  if(p==='/api/theme')return json(LOOKS[n]);
  if(p==='/Users/Me')return json({Id:'id-'+n,Name:n,PrimaryImageTag:n==='bea'?'t1':undefined});
  if(p.startsWith('/api'))return json({error:'no'},404);
  json({Items:[],TotalRecordCount:0});
 }).listen(0,'127.0.0.1');
 await new Promise(ok=>server.once('listening',ok));
 const home=`http://127.0.0.1:${server.address().port}`,browser=await chromium.launch(),errors=[];
 const run=async(name,opts)=>{
  const page=await (await browser.newContext({serviceWorkers:'block',...opts})).newPage();page.on('pageerror',e=>errors.push(e.message));
  const phone=!!opts.isMobile,get=k=>page.evaluate(k=>S.get(k),k);
  const shot=async n=>{if(shots){await page.waitForTimeout(700);await page.screenshot({path:path.join(shots,`${name}-${n}.png`)})}};
  const signIn=async n=>{await page.fill('#srv',home);await page.fill('#srv2','');await page.fill('#usr',n);await page.fill('#pw','pw');await page.click('#lf .acc')};
  const here=async n=>{await page.waitForFunction(n=>document.querySelector('#who')?.title===n&&(document.documentElement.dataset.look||'')===({ann:'kuromi',bea:'baby',cat:''})[n],n)};
  const menu=async()=>{await page.click('#who');await page.waitForSelector('.whoMenu[open]');await page.waitForTimeout(500)};
  await page.goto(home+'/index.html');await signIn('ann');await here('ann');
  // the last thing in the bar, on screen, and it stands in for Settings on a phone
  const b=await page.locator('#who').boundingBox();assert(b.x+b.width<=opts.viewport.width&&b.x+b.width>opts.viewport.width-50,'at the right edge');assert(b.width>=44&&b.height>=44,'big enough to tap');
  assert.equal(await page.locator('#top [data-n=settings]').isVisible(),!phone);
  const all=await page.$$eval('#top>:not(.xl)',l=>l.map(e=>e.getBoundingClientRect()).filter(r=>r.width).map(r=>[r.left,r.right]));
  for(let i=1;i<all.length;i++)assert(all[i][0]>=all[i-1][1]-1,'nothing in the bar overlaps');
  // closes by tapping outside and with Escape, and leads to Settings
  await menu();const m=await page.locator('.whoMenu').boundingBox();assert(m.x>=0&&m.x+m.width<=opts.viewport.width&&m.y>=b.y+b.height-6,'menu under the button');
  await page.mouse.click(10,opts.viewport.height-10);await page.waitForFunction(()=>!document.querySelector('.whoMenu'));
  await menu();await page.keyboard.press('Escape');await page.waitForFunction(()=>!document.querySelector('.whoMenu'));
  await menu();await page.click('.whoMenu [value=settings]');await page.waitForSelector('.settings');
  // a second person: the first stays signed in, and nothing of theirs is left behind
  await page.evaluate(()=>{S.set('lastq','anns search');location.hash='#/home'});await page.waitForSelector('#who');
  await menu();await page.click('.whoMenu [value=add]');await page.waitForSelector('#login .people');
  assert.equal(await page.evaluate(()=>document.documentElement.dataset.look),undefined,'plain sign-in page');assert.equal(await page.inputValue('#usr'),'');await shot('login');
  assert.equal(await get('lastq'),null);
  await signIn('bea');await here('bea');await page.waitForSelector('#who img');
  const [one,two]=logins.slice(-2);assert.notEqual(one.dev,two.dev,'each person has a device id');
  seen.length=0;await menu();
  for(const glass of [0,1]){await page.evaluate(g=>{S.set('liquidGlass',!!g);setLook(look)},glass);await shot('bea-glass'+glass)}
  await page.click('.whoMenu [value="0"]');await here('ann');assert.equal(await get('lastq'),'anns search','their own search is back');
  await menu();for(const glass of [0,1]){await page.evaluate(g=>{S.set('liquidGlass',!!g);setLook(look)},glass);await shot('ann-glass'+glass)}
  await page.waitForTimeout(300);seen.length=0;await page.keyboard.press('Escape');await page.reload();await here('ann');await page.waitForTimeout(300);assert(seen.length&&seen.every(n=>n==='ann'),'only their own token is used');
  // signing out forgets that person only
  await menu();await page.click('.whoMenu [value=out]');await page.waitForSelector('#login .people');
  assert.deepEqual((await get('people')).map(p=>p.userName),['bea']);assert(!JSON.stringify(await page.evaluate(()=>({...localStorage}))).includes('ann|'),'no token left');
  await page.click('#login .people button');await here('bea');assert.deepEqual(await get('people'),[]);
  // signing out and in as someone else, without the button
  await menu();await page.click('.whoMenu [value=out]');await page.waitForSelector('#lf');assert.equal(await page.locator('#login .people').count(),0);
  await signIn('cat');await here('cat');await menu();for(const glass of [0,1]){await page.evaluate(g=>{S.set('liquidGlass',!!g);setLook(look)},glass);await shot('cat-glass'+glass)}
  // a saved sign-in that no longer works asks for the password
  await page.click('.whoMenu [value=add]');await page.waitForSelector('#login .people');revoked.push((await get('people'))[0].token);
  await page.click('#login .people button');await page.waitForFunction(()=>document.querySelector('#usr')?.value==='cat'&&!document.querySelector('#login .people'));
 };
 await run('desk',{viewport:{width:1280,height:800}});
 revoked.length=0;await run('phone',{viewport:{width:375,height:740},hasTouch:true,isMobile:true});
 assert.deepEqual(errors,[]);await browser.close();server.close();console.log('ok');
})().catch(e=>{console.error(e);process.exit(1)});
