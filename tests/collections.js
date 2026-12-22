// Film collections: node tests/collections.js (needs Playwright). SHOTS=<folder> saves pictures.
const {chromium}=require('playwright'),http=require('http'),fs=require('fs'),path=require('path'),assert=require('node:assert');
const root=path.join(__dirname,'..'),shots=process.env.SHOTS;
// A stand-in library: some Marvel, Spider-Man twice (stored and not), a film without an IMDb id, and a pair of children's films
const film=(n,name,y,imdb,o={})=>({Id:'f'+n,Name:name,Type:'Movie',ProductionYear:y,Path:o.stored?`/movies/${name}.mkv`:`/config/x/${name}.strm`,ProviderIds:imdb?{Imdb:imdb}:{},
 Genres:o.g||['Action'],OfficialRating:o.r||'GB-12A',RunTimeTicks:72e9,ImageTags:{Primary:'p'},BackdropImageTags:['b'],UserData:{Played:!!o.seen,PlaybackPositionTicks:o.pos||0}});
const cute={g:['Animation','Family'],r:'GB-U'};
const FILMS=[film(1,'Captain America: The First Avenger',2011,'tt0458339'),film(2,'Iron Man',2008,''),film(3,'Iron Man 2',2010,'tt1228705',{seen:1}),film(4,'The Avengers',2012,'tt0848228'),
 film(5,'Spider-Man',2002,'tt0145487',{seen:1}),film(6,'Spider-Man',2002,'tt0145487',{stored:1}),film(7,'Spider-Man 2',2004,'tt0316654',{stored:1}),film(8,'Spider-Man: Homecoming',2017,'tt2250912'),film(9,'Spider-Man: Into the Spider-Verse',2018,'tt4633694'),
 film(10,'Toy Story',1995,'tt0114709',cute),film(11,'Toy Story 2',1999,'tt0120363',cute),film(12,'Iron Man',1931,'tt0022002'),film(13,'Skyfall',2012,'tt1074638'),film(14,'Top Gun',1986,'tt0092099'),film(15,'Top Gun: Maverick',2022,'tt1745960',{pos:9e9})];
(async()=>{
 let lib=FILMS,home='',big=0;
 const server=http.createServer((q,r)=>{
  const url=new URL(q.url,'http://x'),p=url.pathname,s=url.searchParams,json=o=>{r.writeHead(200,{'Content-Type':'application/json'});r.end(JSON.stringify(o))},list=l=>json({Items:l,TotalRecordCount:l.length});
  if(p==='/config.js'){r.writeHead(200,{'Content-Type':'text/javascript'});return r.end('')}
  if(/\/Images\//.test(p)){const h=[...p].reduce((a,c)=>a*31+c.charCodeAt(0)|0,7)>>>0;r.writeHead(200,{'Content-Type':'image/svg+xml'});return r.end(`<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 200 300" preserveAspectRatio="none"><path fill="hsl(${h%360} 60% 45%)" d="M0 0h200v300H0z"/><circle cx="100" cy="110" r="60" fill="hsl(${h%300} 80% 70%)"/></svg>`)}
  if(p==='/api/theme')return json({theme:home?'baby':'',home});
  if(p.startsWith('/api')){r.writeHead(404);return r.end('{}')}
  if(p==='/UserViews')return list([{Id:'v1',Name:'Movies',CollectionType:'movies'}]);
  if(p==='/Users/Me')return json({Id:'u',Name:'u'});
  if(p==='/Items'){
   if(s.get('Ids')){const i=s.get('Ids').split(',');return list(lib.filter(f=>i.includes(f.Id)))}
   if(s.get('Fields')?.startsWith('ProviderIds,Path'))big++;
   return list(s.get('IncludeItemTypes')?.includes('Movie')?lib:[]);
  }
  const one=/^\/Items\/(f\d+)$/.exec(p);if(one)return json(lib.find(f=>f.Id===one[1]));
  const f=path.join(root,path.basename(p)||'index.html');
  if(fs.existsSync(f)&&fs.statSync(f).isFile()){r.writeHead(200,{'Content-Type':{'.html':'text/html','.js':'text/javascript','.svg':'image/svg+xml'}[path.extname(f)]||'application/octet-stream'});return r.end(fs.readFileSync(f))}
  list([]);
 }).listen(0,'127.0.0.1');
 await new Promise(ok=>server.once('listening',ok));
 const at=`http://127.0.0.1:${server.address().port}`,browser=await chromium.launch(),errors=[];
 const run=async(name,opts)=>{
  lib=FILMS;home='';big=0;
  const page=await(await browser.newContext({serviceWorkers:'block',...opts})).newPage();page.on('pageerror',e=>errors.push(e.message));
  const shot=async n=>{if(shots){await page.waitForTimeout(900);await page.screenshot({path:path.join(shots,`${name}-${n}.png`)})}};
  const go=h=>page.evaluate(h=>{location.hash=h},h),names=sel=>page.$$eval(sel,l=>l.map(e=>e.textContent.trim()));
  await page.addInitScript(a=>{if(!localStorage.mq_auth)localStorage.mq_auth=JSON.stringify({servers:[a],server:a,token:'t',userId:'u',userName:'u',dev:'d'})},at);
  await page.goto(at+'/index.html');
  // Home: a row, biggest first, each film once
  await page.waitForSelector('#rows .colcard',{state:'attached'});await page.locator('#rows .colcard').first().scrollIntoViewIfNeeded();
  assert.deepEqual((await names('#rows .colcard .t')).slice(0,2),['Marvel in order','Spider-Man']);
  assert.equal((await names('#rows .colcard .s'))[1],'4 films · 1 watched');await shot('home');
  assert(!(await names('#rows .colcard .t')).includes('James Bond'),'one film is no collection');
  // Marvel: found without an id by title and year (not the 1931 one), and both running orders
  await page.click('#rows .colcard');await page.waitForSelector('.colfilms .card');
  const order=()=>page.$$eval('.colfilms .card',l=>l.map(e=>e.dataset.id).join());
  assert.equal(await order(),'f2,f3,f1,f4,f8');assert.match(await page.textContent('.dhero [data-play]'),/Play Iron Man/);
  await page.click('[data-order="Story order"]');assert.equal(await order(),'f1,f2,f3,f4,f8');assert.match(await page.textContent('.dhero [data-play]'),/First Avenger/);
  assert.match(await page.textContent('.colmiss'),/Black Panther/);await shot('marvel');
  // the order is remembered, and the page fits
  await go('#/collection/spider-man');await page.waitForFunction(()=>document.querySelector('.dhero h3')?.textContent==='Spider-Man');
  assert.deepEqual(await names('.colfilms h2'),['Tobey Maguire','Tom Holland','Spider-Verse'],'no empty sections');
  assert.equal(await order(),'f6,f7,f8,f9','the stored copy, once');assert.equal(await page.locator('.colfilms .card').first().locator('.check').count(),1,'watched in the other copy counts');
  assert.match(await page.textContent('.dhero [data-play]'),/Play Spider-Man 2/);await shot('spider-man');
  assert(await page.evaluate(()=>document.documentElement.scrollWidth<=innerWidth),'no sideways scroll');
  await go('#/collection/marvel');await page.waitForFunction(()=>document.querySelector('.dhero h3')?.textContent==='Marvel in order');assert.equal(await order(),'f1,f2,f3,f4,f8');
  await go('#/collection/top-gun');await page.waitForFunction(()=>/Resume Top Gun: Maverick/.test(document.querySelector('.dhero [data-play]')?.textContent));
  // everything on one page, and from the film itself
  await go('#/collections');await page.waitForSelector('.colgrid');assert((await names('.colgrid .t')).includes('Top Gun'));await shot('all');
  await go('#/item/f7');await page.waitForSelector('#partof a');assert.deepEqual(await names('#partof a'),['Spider-Man collection']);await shot('film');
  // search
  for(const [q,want] of [['spiderman collection','Spider-Man'],['mcu','Marvel in order'],['top gun','Top Gun']]){
   await page.evaluate(q=>{S.set('lastq',q);location.hash='#/home'},q);await page.waitForTimeout(100);await go('#/search');
   await page.waitForFunction(w=>[...document.querySelectorAll('#res .colcard .t')].some(e=>e.textContent===w),want);
  }
  assert.equal(big,1,'the list of films is asked for once');
  // a film that got a new id is found again
  lib=FILMS.map(f=>f.Id==='f4'?{...f,Id:'f44'}:f);await go('#/collection/marvel');await page.waitForFunction(()=>document.querySelector('.colfilms .card[data-id=f44]'));assert.equal(big,2);
  // the little ones' home
  lib=FILMS;home='kids';await page.evaluate(()=>{location.hash='#/home'});await page.reload();await page.waitForSelector('#rows .colcard',{state:'attached'});
  assert.deepEqual(await names('#rows .colcard .t'),['Toy Story','Pixar']);await page.locator('#rows .colcard').first().scrollIntoViewIfNeeded();await shot('kids');
  await go('#/collections');await page.waitForSelector('[data-all]');assert.equal(await page.locator('.colcard').count(),2);
  await page.click('[data-all="1"]');await page.waitForFunction(()=>document.querySelectorAll('.colcard').length>3);
 };
 await run('desk',{viewport:{width:1280,height:800}});
 await run('phone',{viewport:{width:390,height:800},hasTouch:true,isMobile:true});
 assert.deepEqual(errors,[]);await browser.close();server.close();console.log('ok');
})().catch(e=>{console.error(e);process.exit(1)});
