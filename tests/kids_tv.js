const test=require('node:test'),assert=require('node:assert/strict'),vm=require('node:vm'),fs=require('node:fs');
const f=fs.readFileSync('fun.js','utf8'),h=fs.readFileSync('index.html','utf8');
test('kids TV fills ten slots from allowed series without changing episode metadata',async()=>{
 const shows=Array.from({length:14},(_,i)=>({Type:'Series',kid:i===13?'bigger':'cuddly',Id:String(i),Name:i?'Show '+i:'Bluey',RunTimeTicks:i?12*6e8:0}));
 const eps=Array.from({length:8},(_,i)=>({Id:String(i),ParentIndexNumber:i===0?0:1,OfficialRating:i===1?'TV-14':'TV-Y',LocationType:i===2?'Virtual':'FileSystem',RunTimeTicks:i===3?9*6e8:0}));
 const requests=[];
 const c={U:()=>1,kidsOnly:()=>true,kids:async()=>shows,qs:()=>'',api:async url=>{requests.push(url);return {Items:eps}}};
 vm.runInNewContext(h.match(/const LITTLE=.*/)[0]+f.match(/function fhash.*/)[0]+f.slice(f.indexOf('const TV={'),f.indexOf('const slotName=')),c);
 const list=await c.tvChannels();
 assert.equal(list.length,10);
 assert.equal(list[0].name,'Bluey');
 assert.equal(list[0].items.length,5);
 assert.equal(list[0].items[0].RunTimeTicks,9*6e8);
 assert.equal(list[0].items[1].RunTimeTicks,7*6e8);
 assert.equal(eps[4].RunTimeTicks,0);
 assert.ok(!requests.some(x=>x.includes('/13/')));
 assert.equal(await c.tvChannels(),list);
});
