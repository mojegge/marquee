const src=require('fs').readFileSync('index.html','utf8'), assert=require('node:assert');
const S={get:(k,d)=>d},auth={},localMode=false;
Object.defineProperty(globalThis,'navigator',{value:{onLine:true}});
const song={Name:"Don't Talk To Me (feat. Juice WRLD & Gunna)",Artists:['Lil Durk'],RunTimeTicks:2418458000,yt:{}};
const results=[
 {trackName:"Don't Talk To Me",artistName:'Lil Durk',duration:178,syncedLyrics:'[00:01]original'},
 {trackName:song.Name,artistName:'Lil Durk',duration:242,syncedLyrics:'[00:02]remix'}
];
const fetch=async url=>url.includes('/get?')?{status:404}:{ok:true,json:async()=>results};
eval(src.slice(src.indexOf('function parseLrc'),src.indexOf('async function showLyrics'))+`
(async()=>{
 const data=await resolveLyrics(song);
 assert.equal(data.Lyrics[0].Start,20000000);
 assert(isTimed(data.Lyrics));
})()`);
