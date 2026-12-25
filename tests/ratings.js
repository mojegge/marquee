const test=require('node:test'), assert=require('node:assert/strict'), vm=require('node:vm');
const html=require('node:fs').readFileSync('index.html','utf8');
const ctx={auth:{userId:'one'},U:()=>ctx.auth.userId,S:{get:k=>k==='musicFilter:one'}};
vm.runInNewContext(html.slice(html.indexOf('function musicRating('),html.indexOf('function card(it,kind)')),ctx);
test('ratings respect metadata, leave unrated editions alone and exclude movies',()=>{
 assert.equal(ctx.ratingBadge({yt:{explicit:false}}),'');
 assert.match(ctx.ratingBadge({Type:'MusicAlbum'},[{Tags:['Explicit']}]),/>E</);
 assert.match(ctx.ratingBadge({Name:'Song (Clean Version)'}),/>Clean</);
 assert.equal(ctx.ratingBadge({Type:'Movie',Tags:['Explicit']}),'');
});
test('queue keeps selection when earlier explicit songs are filtered',()=>{
 const list=[{yt:{explicit:true}},{Name:'Selected'},{OfficialRating:'Explicit'}];
 const q=ctx.filteredQueue(list,1);
 assert.equal(q.list.length,1);
 assert.equal(q.list[q.i],list[1]);
 ctx.auth.userId='two';
 assert.equal(ctx.filteredQueue(list,1).list.length,3);
});

test('rating markup stays out of the queue button label',()=>{
 const rowCtx={auth:null,Q:{list:[],i:0},savedSongs:new Set(),addBtn:()=>''};
 vm.runInNewContext(html.match(/const esc=.*$/m)[0]+'\n'+
  html.slice(html.indexOf('function musicRating('),html.indexOf('function card(it,kind)'))+
  html.slice(html.indexOf('function trackRow('),html.indexOf('function bindTracks(')),rowCtx);
 for(const yt of [{explicit:true},{clean:true},{}]){
  const row=rowCtx.trackRow({Id:'test',Name:'A "B" & C',yt},0,false);
  assert.match(row,/aria-label="Queue options for A &quot;B&quot; &amp; C" data-more>•••<\/button>/);
  assert.equal((row.match(/class="ex"/g)||[]).length,yt.explicit||yt.clean?1:0);
 }
});
