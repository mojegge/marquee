const test=require('node:test'),assert=require('node:assert/strict');
const vm=require('node:vm'),html=require('node:fs').readFileSync('index.html','utf8');
const part=(a,b)=>html.slice(html.indexOf(a),html.indexOf(b));
const {pickAudio,canPlayFile}=vm.runInNewContext(part('const extraAudio=','function standardAudio')+
 part('function pickAudio','async function playVideo(')+'({pickAudio,canPlayFile})');
const a=(Index,Language,Title,o={})=>({Type:'Audio',Index,Language,Title,DisplayTitle:Title,Codec:'aac',...o});
test('audio description and commentary are never the default',()=>{
 assert.equal(pickAudio([a(1,'eng','English Audio Description'),a(2,'eng','English 5.1')],1),2);
 for(const name of ['English AD','Descriptive Audio','Director\'s Commentary','English (Visually Impaired)','DVS','audio_description'])
  assert.equal(pickAudio([a(1,'eng',name),a(2,'fra','French'),a(3,'eng','Stereo')],1),3,name);
 assert.equal(pickAudio([a(1,'jpn','Commentary'),a(2,'jpn','Japanese'),a(3,'eng','English')],1,'ja'),2);
});
test('normal choices are left alone',()=>{
 assert.equal(pickAudio([a(1,'ita',null),a(2,'eng',null)],2),2);
 assert.equal(pickAudio([a(1,'jpn','Japanese'),a(2,'eng','English Dub')],1,'ja'),1);
 assert.equal(pickAudio([a(1,'eng','English Audio Description')],1),1);
 assert.equal(pickAudio([a(1,'eng','Loaded in Adelaide')],1),1);
 assert.equal(pickAudio([],undefined),undefined);
});
test('a foreign voice-over gives way to English, whatever it is called',()=>{
 const girls=[a(1,'rus','AC3 5.1 @ 384 - BraveSound',{IsDefault:true}),a(2,'eng','Original')];
 assert.equal(pickAudio(girls,1,'en'),2);
 assert.equal(pickAudio(girls,1),2);
 assert.equal(pickAudio([a(1,'hin','Org 5.1'),a(2,'eng','English')],1,'en'),2);
 assert.equal(pickAudio([a(1,'rus','DUB'),a(2,'ukr','DUB')],1,'en'),1);
 assert.equal(pickAudio([a(1,'rus','DUB'),a(2,'eng','Commentary')],1,'en'),1);
});
test('the file is only played as it is when the browser can play the wanted track',()=>{
 const profile={DirectPlayProfiles:[{Type:'Video',Container:'mkv',VideoCodec:'h264,hevc',AudioCodec:'aac,mp3'},{Type:'Video',Container:'mp4,mov',VideoCodec:'h264',AudioCodec:'aac'}]};
 const ms=(Container,...auds)=>({Container,MediaStreams:[{Type:'Video',Codec:'h264'},...auds]});
 assert(canPlayFile(ms('mkv',a(1)),1,profile));
 assert(canPlayFile(ms('mov,mp4,m4a',a(1)),1,profile));
 assert(!canPlayFile(ms('mkv',a(1,'eng','',{Codec:'eac3'})),1,profile));
 assert(!canPlayFile(ms('avi',a(1)),1,profile));
 assert(!canPlayFile(ms('mkv',a(1),a(2)),2,profile));
 assert(!canPlayFile(ms('mkv',a(1),a(2,'eng','',{IsDefault:true})),1,profile));
 assert(canPlayFile(ms('mkv',a(1,'eng','',{IsDefault:true}),a(2)),1,profile));
});
test('only real Safari counts as playing HLS by itself',()=>{
 const src=part('const canNativeHls=','function deviceProfile(')+'canNativeHls()';
 const check=ua=>vm.runInNewContext(src,{navigator:{userAgent:ua},document:{createElement:()=>({canPlayType:()=>'maybe'})}});
 assert.equal(check('Mozilla/5.0 (Windows NT 10.0) AppleWebKit/537.36 Chrome/156.0.0.0 Safari/537.36'),false);
 assert.equal(check('Mozilla/5.0 (Windows NT 10.0) AppleWebKit/537.36 Chrome/156.0.0.0 Safari/537.36 Edg/156.0'),false);
 assert.equal(check('Mozilla/5.0 (iPhone; CPU iPhone OS 20_0 like Mac OS X) AppleWebKit/605.1.15 Version/20.0 Mobile/15E148 Safari/604.1'),true);
 assert.equal(check('Mozilla/5.0 (iPhone; CPU iPhone OS 20_0 like Mac OS X) AppleWebKit/605.1.15 CriOS/156.0 Mobile/15E148 Safari/604.1'),true);
});
