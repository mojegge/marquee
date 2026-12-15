// Cache the public player shell only. Audio stays in account-specific IndexedDB.
const shell='marquee-player-v1';
const home=new URL('./',self.location.href).href;
self.addEventListener('install',event=>event.waitUntil((async()=>{
 const cache=await caches.open(shell);
 await cache.add(new Request(home,{cache:'reload'}));
 await self.skipWaiting();
})()));
self.addEventListener('activate',event=>event.waitUntil(self.clients.claim()));
self.addEventListener('fetch',event=>{
 const req=event.request,url=new URL(req.url);
 if(req.method!=='GET'||url.origin!==location.origin)return;
 if(url.pathname===new URL('config.js',home).pathname){
  event.respondWith(fetch(req).catch(()=>new Response('',{headers:{'Content-Type':'application/javascript'}})));
  return;
 }
 if(req.mode!=='navigate'||![home,home+'index.html'].includes(url.origin+url.pathname))return;
 event.respondWith((async()=>{
  const cache=await caches.open(shell);
  try{
   const res=await fetch(req);
   if(res.ok&&!res.redirected&&res.headers.get('Content-Type')?.includes('text/html')){
    try{await cache.put(home,res.clone())}catch{}
    return res;
   }
   return res.status>=500?(await cache.match(home)||res):res;
  }catch{
   return await cache.match(home)||Response.error();
  }
 })());
});
