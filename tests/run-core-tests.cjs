// Compile the actual pure ArkTS source as TypeScript in a temporary directory.
// This is NOT an ArkTS compiler or a HarmonyOS device test.
const fs = require('node:fs'), os = require('node:os'), path = require('node:path');
const cp = require('node:child_process'), assert = require('node:assert/strict');
const tmp = fs.mkdtempSync(path.join(os.tmpdir(),'flowget-tests-'));
const source = path.join(__dirname,'../entry/src/main/ets');
async function main(){
  for(const dir of ['core','providers']){
    fs.mkdirSync(path.join(tmp,dir));
    for(const name of fs.readdirSync(path.join(source,dir))) if(name.endsWith('.ets')) fs.copyFileSync(path.join(source,dir,name),path.join(tmp,dir,name.replace(/\.ets$/,'.ts')));
  }
  fs.mkdirSync(path.join(tmp,'platform'));
  fs.copyFileSync(path.join(source,'platform/DouyinWeb.ets'),path.join(tmp,'platform/DouyinWeb.ts'));
  fs.mkdirSync(path.join(tmp,'design'));
  fs.copyFileSync(path.join(source,'design/Tokens.ets'),path.join(tmp,'design/Tokens.ts'));
  const files=['platform','core','providers','design'].flatMap(d=>fs.readdirSync(path.join(tmp,d)).map(n=>path.join(tmp,d,n)));
  const args=['--strict','--target','ES2020','--module','commonjs','--outDir',path.join(tmp,'out'),...files];
  if(process.env.FLOWGET_TSC) cp.execFileSync(process.execPath,[process.env.FLOWGET_TSC,...args],{stdio:'inherit'});
  else cp.execFileSync(process.platform==='win32'?'tsc.cmd':'tsc',args,{stdio:'inherit',shell:process.platform==='win32'});
  const M=require(path.join(tmp,'out/core/Models')), P=require(path.join(tmp,'out/core/PathPolicy')), S=require(path.join(tmp,'out/core/Scheduler')), R=require(path.join(tmp,'out/core/Recovery')), V=require(path.join(tmp,'out/providers/Provider')), C=require(path.join(tmp,'out/providers/CloudScan'));
  let count=0; const test=async(name,fn)=>{await fn();console.log('PASS '+name);count++};
  const {palette,transparentTint,controlTint}=require(path.join(tmp,'out/design/Tokens'));
  await test('light and dark controls keep contrast with system tint and solid fallback',()=>{
    // ArkUI uses #AARRGGBB. Composite the fill and highlight in sRGB before computing relative luminance.
    const rgb=hex=>hex.slice(-6).match(/../g).map(x=>parseInt(x,16));
    function blend(hex,base){
      const a=hex.length===9?parseInt(hex.slice(1,3),16)/255:1;
      return rgb(hex).map((x,i)=>x*a+base[i]*(1-a));
    }
    function luminance(channels){
      const [r,g,b]=channels.map(x=>x/255).map(x=>x<=0.04045?x/12.92:((x+0.055)/1.055)**2.4);
      return 0.2126*r+0.7152*g+0.0722*b;
    }
    for(const dark of [false,true]){
      const c=palette(dark);
      function check(fg,bg,strong=false){
        const ink=luminance(rgb(c[fg]));
        for(const color of [c[bg],controlTint(c[bg],strong)]){
          const surface=luminance(blend(color,rgb(c.surface)));
          const ratio=(Math.max(ink,surface)+0.05)/(Math.min(ink,surface)+0.05);
          assert.ok(ratio>=4.5,`${dark?'dark':'light'} ${fg}/${bg} ${color}: ${ratio.toFixed(2)}`);
        }
      }
      check('accentInk','navFill');
      check('dockSelected','surface');
      check('dockInk','surface');
      check('ink','surface');
      check('muted','surface');
      check('onSolid','accent',true);
      assert.ok(1.05/(luminance(rgb(c.saveAsBlue))+0.05)>=4.5);
      check('onSolid','error',true);
      check('primaryBtnInk','primaryBtn',true);
      check('primaryBtnInk','primaryLight',true);
      check('primaryBtnInk','primaryPressed',true);
      check('onSolid','accentLight',true);
      check('onSolid','accentPressed',true);
      check('ink','panelLight');
      check('muted','panelLight');
      check('ink',dark?'background':'threadFill');
      check('accentInk','surfaceAlt');
      check('controlMuted','surfaceAlt');
      check('errorInk','errorBg');
      for(const color of [c.sideGlow,c.skyGlow,c.progress]){
        assert.equal(transparentTint(color),'#00'+color.slice(-6));
      }
    }
  });
  const {VersionManifest,parseVersionManifest,mergeUpdatePolicy}=require(path.join(tmp,'out/core/UpdatePolicy'));
  const update=(versionCode, forceUpdate=false, minSupportedVersionCode=0) => parseVersionManifest(JSON.stringify({
    versionCode, forceUpdate, minSupportedVersionCode,
    downloadUrl:'https://example.test/updates/'+versionCode
  }));
  await test('mandatory floor survives later optional releases, restarts and stale mirrors',()=>{
    const forced = update(101, true);
    assert.equal(forced.minSupportedVersionCode, 101);
    const ordinary = update(102, false, 101);
    const known = mergeUpdatePolicy(new VersionManifest(), ordinary);
    assert.equal(known.minSupportedVersionCode, 101);
    const restarted = parseVersionManifest(JSON.stringify(known));
    const stale = mergeUpdatePolicy(restarted,update(100));
    assert.deepEqual(stale, known);
    const omittedFloor = mergeUpdatePolicy(stale, update(103));
    assert.equal(omittedFloor.minSupportedVersionCode, 101);
    assert.equal(omittedFloor.versionCode, 103);
    assert.equal(omittedFloor.downloadUrl,'https://example.test/updates/103');
    assert.equal(mergeUpdatePolicy(omittedFloor,update(104,true)).minSupportedVersionCode,104);
  });
  await test('invalid forced policies are rejected without enabling a dead-end gate',()=>{
    assert.throws(()=>update(10,false,11));
    assert.throws(()=>parseVersionManifest('{"versionCode":10,"forceUpdate":true}'));
    assert.throws(()=>parseVersionManifest('{"versionCode":10,"minSupportedVersionCode":"10"}'));
    assert.throws(()=>parseVersionManifest('{"versionCode":true}'));
    assert.equal(parseVersionManifest('{"versionCode":"10"}').minSupportedVersionCode,0);
  });
  const {ErrorJournal,Issue,errorCode}=require(path.join(tmp,'out/core/ErrorJournal'));
  await test('log extracts technical codes and never stores raw messages',()=>{
    const log=new ErrorJournal();
    const secret='https://example.test/private?token=secret Cookie: test';
    log.add(Issue.Resolve,new Error(secret),100);
    log.add(Issue.LiveStart,{code:1003500005,message:secret},110);
    log.add(Issue.Transfer,'分片下载失败（HTTP 403）',120);
    assert.deepEqual(log.list().map(row=>row.code),['HTTP 403','1003500005','FG-2001']);
    assert.equal(errorCode(Issue.Login,new Error('登录失败（错误码 1001502001）')),'1001502001');
    assert.equal(errorCode(Issue.Transfer,'系统下载未完成（42）'),'42');
    assert.equal(errorCode(Issue.Async,{code:secret}),'FG-1002');
    assert.doesNotMatch(log.serialize(),/secret|private|Cookie|example/);
  });
  await test('duplicate alerts stay acknowledged until a quiet minute, unread errors survive restart',()=>{
    const log=new ErrorJournal();
    log.add(Issue.Transfer,404,100);
    log.add(Issue.Transfer,404,200);
    assert.equal(log.list(true)[0].count,2);
    log.acknowledge();
    log.add(Issue.Transfer,404,59000);
    assert.equal(log.list(true).length,0);
    log.add(Issue.Transfer,404,119000);
    const restored=new ErrorJournal();
    restored.restore(log.serialize());
    assert.deepEqual(restored.list().map(r=>r.count),[1,3]);
    assert.equal(restored.list(true).length,1);
    restored.clear();
    assert.equal(restored.serialize(),'[]');
  });
  await test('log is bounded, rejects corrupt storage and discards unexpected fields',()=>{
    const log=new ErrorJournal();
    log.restore('{');
    for(let i=1;i<=120;i++) log.add(Issue.Async,i,100+i);
    assert.equal(log.list().length,100);
    const records=JSON.parse(log.serialize());
    records[0].stack='private';
    records[1].code='token=secret';
    log.restore(JSON.stringify(records));
    assert.equal(log.list().length,99);
    assert.doesNotMatch(log.serialize(),/private|secret/);
  });
  const {ChunkProgress,SpeedWindow,displayBytes}=require(path.join(tmp,'out/core/TransferSpeed'));
  await test('four progress updates before a chunk is saved, bounded by file size',()=>{
    const chunk=new ChunkProgress(), saved=0;
    let incoming=0;
    for(let i=1;i<=4;i++){
      incoming+=chunk.advance(i*125*1024,4*1024*1024);
      assert.equal(displayBytes(saved,incoming,8*1024*1024),i*125*1024);
    }
    assert.equal(displayBytes(20,10,100),20);
    assert.equal(displayBytes(20,120,100),100);
    assert.equal(displayBytes(20,50,-1),50);
    assert.equal(displayBytes(20,NaN,100),20);
  });
  await test('parallel 4 MiB ranges at 500 KiB/s stay steady until a real stall',()=>{
    const chunks=[new ChunkProgress(),new ChunkProgress()], win=new SpeedWindow();
    const length=4*1024*1024, rate=500*1024;
    let bytes=0;
    assert.equal(win.update(0,0),0);
    for(let second=1;second<=16;second++){
      for(const chunk of chunks) bytes+=chunk.advance(second*rate/2,length);
      assert.equal(win.update(bytes,second*1000),rate);
    }
    for(let second=17;second<=21;second++) win.update(bytes,second*1000);
    assert.equal(win.update(bytes,22000),0);
  });
  await test('retry, duplicate callbacks and missing tail never double count',()=>{
    const chunk=new ChunkProgress();
    assert.deepEqual([40,40,10,101,70,100,100].map(n=>chunk.advance(n,100)),[40,0,0,0,30,30,0]);
    assert.equal(new ChunkProgress().advance(100,100),100);
  });
  const missing={inspect:async()=>({exists:false,regular:false,size:-1})};
  const spec=(name,n=3)=>V.directSpec('https://example.test/'+encodeURIComponent(name),name,n);
  const task=(id,state,batch='one',relativePath='资料/a.jpg')=>Object.assign(new M.DownloadTask(),{id,status:state,batchId:batch,relativePath});
  await test('cold start releases only stale RCP targets and validates original share identity',async()=>{
    const lost=Object.assign(task('a',M.TaskState.Running),{
      engineId:'rcp:a',provider:'quark-guest',fileId:'example-id',expectedBytes:5
    });
    const original=Object.assign(new M.TransferSpec(),{
      provider:'quark-guest',fileId:'example-id',path:lost.relativePath,size:5
    });
    assert.equal(R.detachExpiredRange(lost),true);
    assert.equal(lost.status,M.TaskState.Failed);
    assert.equal(lost.engineId,'');
    assert.equal((await R.planRecovery([original],[lost],missing)).candidates.length,1);
    assert.equal(R.sameShareFile(lost,original),true);
    assert.equal(R.sameShareFile(lost,Object.assign(new M.TransferSpec(),original,{size:6})),false);
    for(const state of [M.TaskState.Unknown,M.TaskState.Completed]){
      assert.equal(R.detachExpiredRange(Object.assign(task('b',state),{engineId:'rcp:b'})),false);
    }
    assert.equal(R.detachExpiredRange(Object.assign(task('c',M.TaskState.Running),{engineId:'system-id'})),false);
  });
  const {DownloadProgress,ProgressThrottle}=require(path.join(tmp,'out/core/DownloadProgress'));
  const running=(id,total=100)=>Object.assign(task(id,M.TaskState.Running),{total,engineId:'rcp:'+id,speedBps:512000});
  await test('notifications count incoming bytes and exclude old downloads',()=>{
    const p=new DownloadProgress(), active=running('a'), old=task('old',M.TaskState.Completed);
    old.total=1000000;
    const s=p.snapshot([old,active],()=>42);
    assert.equal(s.totalCount,1);
    assert.equal(s.badge,'42%');
    assert.equal(s.detail,'42 B / 100 B · 500.0 KB/s');
    assert.equal(active.received,0);
    assert.equal(p.snapshot([active],()=>120).percent,99);
    active.status=M.TaskState.Completed;
    const done=p.snapshot([old,active],()=>0);
    assert.equal(done.percent,100);
    assert.equal(done.badge,'1/1');
    assert.equal(p.snapshot([old,active],()=>0).allCompleted,false);
  });
  await test('overlapping batches keep a common byte denominator until the queue ends',()=>{
    const p=new DownloadProgress(), a=running('a'), b=running('b',300);
    b.batchId='two';
    b.engineId='managed';
    assert.equal(p.snapshot([a,b],()=>0).needsTransfer,true);
    a.status=M.TaskState.Completed;
    const s=p.snapshot([a,b],()=>100);
    assert.equal(s.percent,50);
    assert.equal(s.needsTransfer,false);
    assert.equal(s.detail,'已完成 1/2 · 500.0 KB/s');
    assert.equal(p.snapshot([b],()=>120).percent,40);
    b.status=M.TaskState.Completed;
    assert.equal(p.snapshot([b],()=>0).allCompleted,true);
  });
  await test('unknown totals, pauses, errors and removals never announce success',()=>{
    for(const end of [M.TaskState.Paused,M.TaskState.Failed,M.TaskState.Unknown,'removed']){
      const p=new DownloadProgress(), a=running('a'), b=running('b',-1);
      const s=p.snapshot([a,b],()=>50);
      assert.ok(s.indeterminate && !s.badge.includes('%'));
      a.status=M.TaskState.Completed;
      b.status=end;
      assert.equal(p.snapshot(end==='removed'?[a]:[a,b],()=>0).allCompleted,false);
    }
  });
  await test('one-second notification cadence, live view 12s or 10 points, idle heartbeat',()=>{
    const p=new DownloadProgress(), a=running('a'), gate=new ProgressThrottle();
    const frame=n=>p.snapshot([a],()=>n);
    gate.mark(frame(20),0);
    assert.equal(gate.due(frame(31),999,true),false);
    assert.equal(gate.due(frame(30),1000,true),true);
    assert.equal(gate.due(frame(21),1000,false),true);
    assert.equal(gate.due(frame(21),11999,true),false);
    assert.equal(gate.due(frame(21),12000,true),true);
    assert.equal(gate.due(frame(20),30000,true),false);
    assert.equal(gate.due(frame(20),30000,false,true),true);
    gate.reset();
    assert.equal(gate.due(frame(20),10,false),true);
  });
  await test('Chinese and nested path preserved',()=>assert.equal(P.safeRelativePath('资料/中文 图.jpg'),'资料/中文 图.jpg'));
  await test('unsafe paths rejected',()=>{for(const p of ['../a','/a','a/../b','C:/x','a\\b','a//b','a/','CON.txt','a.','a/ x','a\x00b'])assert.throws(()=>P.safeRelativePath(p));});
  await test('URL validation and share recognition',()=>{assert.throws(()=>P.validateDirectUrl('file:///a'));assert.throws(()=>P.validateDirectUrl('https://user:pass@example.test/a'));assert.throws(()=>P.validateDirectUrl('https://a\\b/a'));assert.equal(V.classifyLink('https://pan.quark.cn/s/abc'),V.LinkKind.Quark);assert.throws(()=>V.directSpec('https://pan.quark.cn/s/abc'));assert.equal(P.urlFileName('https://example.test/a%2Fb'),'download.bin');});
  await test('batch TSV import and unknown length',()=>{const v=V.parseBatch('https://example.test/a\t资料/a\t3\nhttps://example.test/b');assert.equal(v.length,2);assert.equal(v[0].size,3);assert.equal(v[1].size,-1);assert.throws(()=>V.parseBatch('https://example.test/a\ta\t1.5'));});
  await test('task and batch status never reports 100% with failures',()=>{const a=task('1',M.TaskState.Completed);const b=task('2',M.TaskState.Failed);assert.equal(M.batchPercent(M.summarize([a,b])),50);assert.equal(M.batchPercent(M.summarize([a])),100);assert.equal(M.batchPercent(M.summarize([])),0);});
  await test('old and new batches separate, multiple directories stay one batch',()=>{const v=[task('1',M.TaskState.Completed,'old'),task('2',M.TaskState.Pending,'new'),task('3',M.TaskState.Pending,'new','其他/b')];assert.equal(M.groupBatches(v).length,2);assert.equal(M.groupBatches(v).find(x=>x.id==='new').stats.total,2);});
  await test('concurrency bounded including preparing and unknown',()=>{const a=[task('1',M.TaskState.Running),task('2',M.TaskState.Unknown),task('3',M.TaskState.Preparing),task('4',M.TaskState.Pending)];assert.equal(S.nextTasks(a,3).length,0);assert.equal(S.nextTasks(a,4)[0].id,'4');});
  await test('range plans exactly cover file with no overlap',()=>{for(let n of [1,9,1048577,100000001,10000000001]){const seg=S.planSegments(n,32,1024);assert.equal(seg[0].start,0);assert.equal(seg.at(-1).end,n-1);assert.ok(seg.length<=32);for(let i=1;i<seg.length;i++)assert.equal(seg[i-1].end+1,seg[i].start);}assert.equal(S.planSegments(0,4).length,0);assert.throws(()=>S.planSegments(-1,4));});
  await test('strict Content-Range validation',()=>{assert.equal(S.validContentRange('bytes 0-99/100',0,99,100),true);assert.equal(S.validContentRange('bytes 0-99/100',0,98,100),false);assert.equal(S.validContentRange('bytes 0-99/99',0,99,99),false);});
  await test('Bilibili DASH keeps the matching audio through preview, rename and enqueue',async()=>{
    const file=Object.assign(spec('资料/video.mp4'),{provider:'bilibili',audioUrl:'https://example.org/audio.m4s'});
    const preview=await R.planNewDownloads([file,file],[],missing);
    const queued=await R.planNewDownloads([preview.candidates[1]],[],missing);
    assert.equal(queued.candidates[0].audioUrl,file.audioUrl);
    assert.equal(queued.candidates[0].url,file.url);
    assert.equal(queued.candidates[0].path,'资料/video (1).mp4');
  });
  await test('new downloads keep each identical request separate, while recovery remains strict',async()=>{
    const file=spec('资料/a.mp4');
    const plan=await R.planNewDownloads([file,file,file],[],missing);
    assert.deepEqual(plan.candidates.map(f=>f.path),['资料/a.mp4','资料/a (1).mp4','资料/a (2).mp4']);
    assert.equal(plan.renamed,2);
    assert.ok(plan.candidates.every(f=>f.fileId===file.fileId && f.url===file.url));
    const only=await R.planNewDownloads([plan.candidates[2]],[],missing);
    assert.equal(only.candidates[0].path,'资料/a (2).mp4');
    assert.equal(file.path,'资料/a.mp4');
  });
  await test('repeat download avoids active, unknown, on-disk and newly occupied destinations',async()=>{
    const exists={inspect:async path=>({exists:path==='a.jpg',regular:true,size:3})};
    const tasks=['running','unknown'].map((status,i)=>Object.assign(new M.DownloadTask(),{status,relativePath:'a ('+(i+1)+').jpg'}));
    const plan=await R.planNewDownloads([spec('a.jpg'),spec('A.jpg')],tasks,exists);
    assert.deepEqual(plan.candidates.map(x=>x.path),['a (3).jpg','A (4).jpg']);
    const updated=await R.planNewDownloads(plan.candidates,tasks,{inspect:async p=>({exists:['a.jpg','a (3).jpg'].includes(p),regular:true,size:3})});
    assert.equal(updated.candidates.length,2);
    assert.equal(new Set(updated.candidates.map(x=>x.path.toLowerCase())).size,2);
    assert.ok(updated.candidates.every(x=>x.path.toLowerCase()!=='a (3).jpg'));
  });
  await test('renamed Quark task restores only the original share path and size',()=>{
    const file=Object.assign(spec('资料/file'),{provider:'quark-guest',fileId:'file'});
    const task=Object.assign(new M.DownloadTask(),{provider:file.provider,fileId:file.fileId,expectedBytes:file.size,
      sourcePath:file.path,relativePath:'资料/file (1)'});
    assert.ok(R.sameShareFile(task,file));
    assert.ok(!R.sameShareFile(task,{...file,path:task.relativePath}));
    assert.ok(!R.sameShareFile(task,{...file,size:4}));
  });
  await test('numbering handles extensionless files and maximum length names without overwriting',async()=>{
    const long='a'.repeat(116)+'.jpg';
    const plan=await R.planNewDownloads([spec('note'),spec('note'),spec(long),spec(long)],[],missing);
    assert.equal(plan.candidates[1].path,'note (1)');
    assert.equal(plan.candidates[3].path,'a'.repeat(112)+' (1).jpg');
    await assert.rejects(R.planNewDownloads([spec('资料/file')],[],{inspect:async p=>({exists:true,regular:true,size:1})}));
  });
  await test('3825 unique, 3286 present, 539 missing with duplicate entries',async()=>{const specs=Array.from({length:3825},(_,i)=>spec('资料/'+i+'.jpg'));const p=await R.planRecovery([...specs,...specs.slice(0,100)],[],{inspect:async(p)=>({exists:parseInt(p.split('/')[1])<3286,regular:true,size:3})});assert.equal(p.scanned,3825);assert.equal(p.complete,3286);assert.equal(p.candidates.length,539);assert.equal(p.duplicates,100);assert.equal(p.conflicts.length,0);});
  await test('active and uncertain native tasks reserved',async()=>{const a=task('1',M.TaskState.Running);const b=task('2',M.TaskState.Failed,'other','资料/b.jpg');b.engineId='unconfirmed';const p=await R.planRecovery([spec('资料/a.jpg'),spec('资料/b.jpg')],[a,b],missing);assert.equal(p.active,2);assert.equal(p.candidates.length,0);});
  await test('unknown file size is not silently skipped; same-size zero valid',async()=>{const local={inspect:async()=>({exists:true,regular:true,size:0})};const p=await R.planRecovery([spec('a',-1),spec('b',0)],[],local);assert.equal(p.complete,1);assert.equal(p.conflicts.length,1);});
  await test('case and directory/file conflicts detected',async()=>{const a=await R.planRecovery([spec('A.jpg'),spec('a.jpg')],[],missing);assert.equal(a.conflicts.length,1);const b=await R.planRecovery([spec('a/b'),spec('a')],[],missing);assert.ok(b.conflicts.length>0);});
  await test('different directories with same basename stay distinct',async()=>{const p=await R.planRecovery([spec('a/x'),spec('b/x')],[],missing);assert.equal(p.candidates.length,2);});
  await test('10000 file preflight bounded without duplicates',async()=>{const p=await R.planRecovery(Array.from({length:10000},(_,i)=>spec('资料/'+i)),[],missing);assert.equal(p.candidates.length,10000);});
  const item=(id,name,directory=false)=>Object.assign(new V.CloudItem(),{id,name,directory,size:3});
  await test('share browser loads one level, expands only selected branches and preserves paths',async()=>{
    const requests=[];
    const provider={listFiles:async(s,id,c)=>{
      requests.push(id+c);
      const entries={root:[item('a','资料',true),item('b','其他',true)],a:[item('x','文件.txt'),item('d','下层',true)],d:[item('y','视频.mp4')]};
      return {entries:entries[id],nextCursor:''};
    },resolveDownload:async()=>assert.fail('unexpected lease')};
    const tree=new C.CloudTree(provider,'s','root','',()=>false);
    const root=await tree.list(tree.root);
    assert.deepEqual(requests,['root']);
    const rows=await tree.list(root[0]);
    assert.deepEqual(requests,['root','a']);
    assert.deepEqual((await tree.collect([rows[0]])).map(x=>x.path),['资料/文件.txt']);
    assert.deepEqual(requests,['root','a']);
    assert.deepEqual((await tree.collect([rows[0],root[0],rows[1]])).map(x=>x.path),['资料/文件.txt','资料/下层/视频.mp4']);
    assert.deepEqual(requests,['root','a','d']);
    await assert.rejects(tree.collect([{fileId:'unknown'}]));
  });
  await test('cloud scan pagination, repeated entries, no download-link calls',async()=>{let links=0;const provider={listFiles:async(s,f,c)=>f==='root'?{entries:[item('d','folder',true),item('d','folder',true)],nextCursor:''}:c===''?{entries:[item('x','a')],nextCursor:'2'}:{entries:[item('x','a'),item('y','b')],nextCursor:''},resolveDownload:async()=>{links++;throw Error()}};const v=await C.scanCloud(provider,'s','root','资料',()=>false);assert.equal(v.length,2);assert.equal(links,0);});
  await test('cloud repeated cursor and cancellation fail closed',async()=>{const provider={listFiles:async()=>({entries:[],nextCursor:'again'}),resolveDownload:async()=>{throw Error()}};await assert.rejects(C.scanCloud(provider,'s','root','资料',()=>false));await assert.rejects(C.scanCloud(provider,'s','root','资料',()=>true));});
  await test('cloud cycles fail while distinct same-name files retain their source identities',async()=>{const p={listFiles:async()=>({entries:[item('root','cycle',true)],nextCursor:''}),resolveDownload:async()=>{throw Error()}};await assert.rejects(C.scanCloud(p,'s','root','资料',()=>false));const q={...p,listFiles:async()=>({entries:[item('a','X'),item('b','x')],nextCursor:''})};assert.deepEqual((await C.scanCloud(q,'s','root','资料',()=>false)).map(f=>f.fileId),['a','b']);});
  const I=require(path.join(tmp,'out/core/ShareText'));
  const {sharedLinkText}=require(path.join(tmp,'out/core/SharedLinks'));
  await test('share panel registers text and hyperlink targets separately for single and multiple shares',()=>{
    const manifest=JSON.parse(fs.readFileSync(path.join(source,'../module.json5'),'utf8'));
    const entry=manifest.module.abilities.find(a=>a.name==='EntryAbility');
    assert.equal(entry.exported,true);
    for(const action of ['ohos.want.action.sendData','ohos.want.action.sendMultipleData']){
      const skills=entry.skills.filter(s=>s.actions.includes(action));
      for(const utd of ['general.hyperlink','general.text','general.plain-text']){
        assert.ok(skills.some(s=>s.uris.some(u=>u.scheme==='file' && u.utd===utd && u.maxFileSupported>=100)
          && s.uris.every(u=>u.utd && (u.utd==='general.hyperlink')===(utd==='general.hyperlink'))));
        const content='https://example.test/fixture.mp4';
        assert.equal(sharedLinkText([{utd,content}]),content);
      }
    }
  });
  await test('system share accepts hyperlinks and share text, keeping passwords and repeated requests',()=>{
    const link={utd:'general.hyperlink',content:'https://example.test/a.mp4'};
    const text=sharedLinkText([link,{utd:'general.plain-text',content:'分享 https://pan.quark.cn/s/abc\r\n提取码：abcd'},link]);
    const items=I.parseInputs(text);
    assert.deepEqual(items.map(i=>i.url),[link.content,'https://pan.quark.cn/s/abc',link.content]);
    assert.equal(items[1].code,'abcd');
    assert.equal(I.parseInputs(sharedLinkText([{...link,content:link.content+'\tother.mp4'}]))[0].name,'');
  });
  await test('system share ignores file metadata and rejects oversized or invalid requests',()=>{
    assert.throws(()=>sharedLinkText([{utd:'general.image',title:'https://example.test/',uri:'file://test'}]));
    assert.throws(()=>sharedLinkText([{utd:'general.plain-text',content:'没有链接'}]));
    assert.throws(()=>sharedLinkText(Array(101).fill({utd:'general.hyperlink',content:'https://example.test/a'})));
  });
  let PageHandlers;
  await test('share page waits for readiness, serializes downloads and preserves auto mode for login',async()=>{
    // Exercise the real page handlers without ArkUI. Substitute only OS, network and storage dependencies.
    const page=fs.readFileSync(path.join(source,'pages/Index.ets'),'utf8');
    const names=['canConsumeShare','consumeShare','preview','enqueueSelected','inputChanged','clearShareCodes','selectTab','setNotice',
      'chooseCloud','closeCloud','browseCloud','toggleCloud','cloudCovered','cloudChecked','cloudAll',
      'switchValue','changeSetting','visible','isSavedOnlyInAlbum'];
    const methods=names.map(name=>{
      const start=page.search(new RegExp('  private (?:async )?'+name+'\\('));
      assert.ok(start>=0,name);
      return page.slice(start,page.indexOf('\n  }',start)+4);
    });
    const harness=path.join(tmp,'share-page.ts');
    fs.writeFileSync(harness,`// @ts-nocheck
      import {parseInputs} from './out/core/ShareText';
      import {TaskState} from './out/core/Models';
      import {platformLabel,isNetdisk,classifyLink} from './out/providers/Provider';
      export const pending=[], queued=[];
      const hasIncomingShare=()=>pending.length>0, takeIncomingShare=()=>pending.shift();
      const resetLastPrompted=()=>{}, getHuaweiAccount=()=>({}), resolveInputBatch=async url=>[{url,path:'a.mp4'}];
      const animateTo=(options,fn)=>fn(), T={}, Curve={};
      export class Home {
        input=''; pageVisible=true; ready=false; modalQueue=[]; needAuth=false;
        service={preview:async candidates=>({candidates,conflicts:[]}),
          enqueue:async candidates=>{queued.push(candidates[0].url);return {candidates}}};
        syncLocalLists(){} async refreshFeatures(){} promptMissingAccount(){return this.needAuth}
        ${methods.join('\n')}
      }`);
    const args=['--target','ES2020','--module','commonjs',harness];
    if(process.env.FLOWGET_TSC) cp.execFileSync(process.execPath,[process.env.FLOWGET_TSC,...args],{stdio:'inherit'});
    else cp.execFileSync(process.platform==='win32'?'tsc.cmd':'tsc',args,{stdio:'inherit',shell:process.platform==='win32'});
    const {Home,pending,queued}=require(path.join(tmp,'share-page.js'));
    PageHandlers=Home;
    const h=new Home(), a='https://example.test/a', b='https://example.test/b';
    pending.push({text:a},{text:b});
    await h.consumeShare();
    assert.equal(pending.length,2);
    h.ready=true; h.updateRequired=true;
    await h.consumeShare();
    assert.equal(pending.length,2);
    h.updateRequired=false;
    await Promise.all([h.consumeShare(),h.consumeShare()]);
    assert.deepEqual(queued,[a]);
    assert.equal(h.tab,1);
    await h.consumeShare();
    assert.deepEqual(queued,[a,b]);
    h.needAuth=true; pending.push({text:a});
    await h.consumeShare();
    assert.equal(h.resumeShareDownload,true);
    assert.equal(queued.length,2);
    h.needAuth=false;
    await h.preview(h.resumeShareDownload);
    assert.deepEqual(queued,[a,b,a]);
    pending.push({error:'no link'});
    await h.consumeShare();
    assert.equal(h.notice,'no link');
    assert.equal(queued.length,3);
  });
  await test('picker keeps cross-directory choices, collapses parent selection and ignores late results',async()=>{
    const h=new PageHandlers();
    const dir={fileId:'d',ancestors:['root'],directory:true}, sibling={fileId:'s',ancestors:['root']};
    const child={fileId:'f',ancestors:['root','d']};
    const tree={root:{fileId:'root'},list:async node=>node===dir?[child]:[dir,sibling]};
    const result=h.chooseCloud(tree,[dir,sibling],'test');
    h.toggleCloud([sibling],true);
    await h.browseCloud([tree.root,dir]);
    h.toggleCloud([child],true);
    assert.ok(h.cloudAll());
    await h.browseCloud([tree.root]);
    assert.ok(h.cloudChecked(sibling));
    h.toggleCloud([dir],true);
    await h.browseCloud([tree.root,dir]);
    assert.ok(h.cloudCovered() && h.cloudChecked(child));
    h.closeCloud(true);
    assert.deepEqual(await result,[sibling,dir]);
    const canceled=h.chooseCloud(tree,[dir],'test');
    const late=h.browseCloud([tree.root,dir]);
    h.closeCloud(false);
    await late;
    assert.deepEqual(await canceled,[]);
    assert.deepEqual(h.cloudRows,[]);
  });
  await test('new downloads appear first before pagination without changing queue or file order',()=>{
    const h=new PageHandlers();
    h.tab=1; h.filter=0; h.batch='';
    h.rows=Array.from({length:52},(_,i)=>Object.assign(task(String(i),M.TaskState.Completed,i<50?'old':'new'),{createdAt:i,updatedAt:100-i}));
    h.rows[51].status=M.TaskState.Pending;
    assert.deepEqual(h.visible().slice(0,50).map(t=>t.id),Array.from({length:50},(_,i)=>String(51-i)));
    h.filter=2; h.batch='new';
    assert.deepEqual(h.visible().map(t=>t.id),['50']);
    h.filter=0;
    assert.deepEqual(h.visible().map(t=>t.id),['51','50']);
    assert.equal(h.rows[0].id,'0');
    h.tab=2;
    assert.equal(h.visible()[0].id,'0');
  });
  await test('settings switches recover after denied permission and serialize changes',async()=>{
    const h=new PageHandlers();
    h.autoSaveAlbumOn=false;
    h.autoClipOn=false;
    h.toggleAutoSaveAlbum=async()=>{};
    h.toggleAutoClipboard=async()=>{h.autoClipOn=true};
    const denied=h.changeSetting('album',true);
    assert.equal(h.switchValue('album'),true);
    await h.changeSetting('clipboard',true);
    await denied;
    assert.equal(h.switchValue('album'),false);
    assert.equal(h.switchValue('clipboard'),false);
    await h.changeSetting('clipboard',true);
    assert.equal(h.switchValue('clipboard'),true);
  });
  await test('Chinese share text extracts URL and code',()=>{const v=I.parseInputs('分享资料：https://pan.quark.cn/s/abc，提取码：a1B2');assert.equal(v.length,1);assert.equal(v[0].url,'https://pan.quark.cn/s/abc');assert.equal(v[0].code,'a1B2');});
  await test('multiple links in one line preserve signed query',()=>{const v=I.parseInputs('资料：https://example.test/a?sig=a%2Fb%3D&x=1；另一个：https://example.test/b');assert.equal(v.length,2);assert.equal(v[0].url,'https://example.test/a?sig=a%2Fb%3D&x=1');assert.equal(v[1].url,'https://example.test/b');});
  await test('Markdown link and separate access code',()=>{const v=I.parseInputs('[文件](https://example.test/a)\n提取码：abc1');assert.equal(v[0].url,'https://example.test/a');assert.equal(v[0].code,'abc1');});
  await test('direct batch accepts surrounding Chinese text',()=>{assert.equal(V.parseBatch('资料下载：https://example.test/a.zip。')[0].path,'a.zip');assert.throws(()=>I.parseInputs('无链接'));});
  await test('Dropbox preserves share authorization parameters',()=>{assert.equal(V.dropboxDownloadUrl('https://www.dropbox.com/scl/fi/abc/a.zip?rlkey=xyz&dl=0'),'https://www.dropbox.com/scl/fi/abc/a.zip?rlkey=xyz&dl=1');assert.throws(()=>V.dropboxDownloadUrl('https://www.dropbox.com/scl/fo/abc/folder'));});
  await test('Bilibili requests the selected cap and labels the actual returned tier',()=>{
    const B=require(path.join(tmp,'out/core/BiliQuality'));
    assert.deepEqual(['highest','1080p','720p','540p','360p'].map(B.biliQn),[127,80,64,32,16]);
    assert.equal(B.biliQualityLabel(64),'720P');
    assert.equal(B.biliQualityLabel(16),'360P');
    assert.equal(B.biliQualityLabel(0),'');
    assert.equal(B.biliPart('https://example.test/video?p=2',11,[11,22]),22);
    assert.throws(()=>B.biliPart('https://example.test/video?p=3',11,[11,22]));
    assert.ok(B.biliMediaUrl('https://example.bilivideo.com/test'));
    assert.ok(!B.biliMediaUrl('https://example.bilivideo.com.example.test/test'));
    assert.ok(!B.biliMediaUrl('https://example.bilivideo.com:443@example.test/test'));
  });
  await test('every cloud category reserves a passcode field, ordinary URLs and video pages do not',()=>{
    const other=[V.LinkKind.Direct,V.LinkKind.PeerTube,V.LinkKind.GitHub,V.LinkKind.VideoPage];
    for(const kind of Object.values(V.LinkKind)) assert.equal(V.isNetdisk(kind),!other.includes(kind));
    for(const host of ['pan.quark.cn','pan.baidu.com','fast.uc.cn','pan.xunlei.com','yun.139.com','www.123pan.com','115.com','guangyapan.com','ilanzou.com','lanzou.com','www.dropbox.com','www.alipan.com','cloud.189.cn','drive.google.com']){
      assert.ok(V.isNetdisk(V.classifyLink('https://'+host+'/s/test')),host);
    }
  });
  await test('manual passcode changes apply to a single share and never leak to neighboring entries',()=>{
    const items=I.parseInputs('https://pan.quark.cn/s/test?pwd=abcd\nhttps://example.test/file\nhttps://drive.uc.cn/s/test 提取码: 2345');
    assert.deepEqual(items.map(i=>i.code),['abcd','','2345']);
    V.applyShareCodes(items,['new1','ignored','']);
    assert.deepEqual(items.map(i=>i.code),['new1','','']);
    V.applyShareCodes(items,['']);
    assert.deepEqual(items.map(i=>i.code),['','','']);
  });
  await test('authorization maps pasted short links to their own platform and leaves public platforms guest-first',()=>{
    const A=require(path.join(tmp,'out/core/PlatformAuth'));
    const list=I.parseInputs('https://v.douyin.com/Test/ 分享 https://b23.tv/abc');
    assert.equal(A.promptBeforeParse(list[0].url),'');
    assert.equal(A.promptBeforeParse(list[1].url),'bilibili');
    for(const u of ['https://bili2233.cn/abc','https://bilibili.com/video/BV1234567890','https://m.bilibili.com/video/av123'])
      assert.equal(A.promptBeforeParse(u),'bilibili');
    assert.equal(A.authFailureKey('https://xhslink.cn/a/abc','小红书需要登录后访问'),'xhs');
    assert.equal(A.authFailureKey('https://iesdouyin.com/share/video/12345678901','登录墙'),'douyin');
    assert.equal(A.authFailureKey(list[1].url,'网络超时'),'');
    assert.equal(A.promptBeforeParse('https://b23.tv.example.test/abc'),'');
    assert.equal(A.promptBeforeParse('https://example.test/file?u=https://b23.tv/abc'),'');
    assert.equal(A.promptBeforeParse('https://pan.quark.cn/s/abc'),'quark');
    assert.equal(A.promptBeforeParse('https://fast.uc.cn/s/abc'),'uc');
  });
  await test('desktop Douyin extraction keeps higher bitrate alternatives with a playable preview',()=>{
    const web=require(path.join(tmp,'out/platform/DouyinWeb'));
    const page=require(path.join(tmp,'out/core/VideoPage'));
    const video={play_addr:{url_list:['https://media.example.test/preview']},bit_rate:[540,1080,720].map(width=>({
      play_addr:{width,height:width*16/9,url_list:['https://media.example.test/'+width],data_size:width*1234}
    }))};
    const raw=require('node:vm').runInNewContext(web.DOUYIN_EXTRACT_JS,{
      window:{__fgAwemeDetail:JSON.stringify({aweme_detail:{aweme_id:'123456789012',desc:'test',video}})},
      document:{querySelectorAll:()=>[],querySelector:()=>null,title:''},location:{pathname:'/video/123456789012'}
    });
    const streams=web.decodePayload(raw).streams;
    assert.equal(streams.length,4);
    for(const [quality,height] of [['highest',1080],['720p',720],['360p',540]]){
      assert.equal(streams.slice().sort((a,b)=>page.streamOrder(a,b,quality))[0].height,height);
    }
    assert.ok(page.mediaHostAllowed('https://v9-dy.ixigua.com/test',page.MediaSite.Douyin));
    assert.ok(!page.mediaHostAllowed('https://v9-dy.ixigua.com.example.test/test',page.MediaSite.Douyin));
  });
  await test('Quark concurrency stays bounded without starving ordinary downloads',()=>{
    const quarks=Array.from({length:5},()=>Object.assign(new M.DownloadTask(),{provider:'quark-guest'}));
    const normal=new M.DownloadTask();
    quarks[0].status=M.TaskState.Running;
    assert.deepEqual(S.nextTasks([...quarks,normal],8),[quarks[1],normal]);
    quarks[1].status=M.TaskState.Unknown;
    assert.deepEqual(S.nextTasks([...quarks,normal],8),[normal]);
  });
  await test('Quark response session fields prefer Set-Cookie over older cookie jar values',()=>{
    const {quarkResponseCookies}=require(path.join(tmp,'out/core/QuarkCookies'));
    assert.deepEqual(quarkResponseCookies({'Set-Cookie':['__puus=fresh; Path=/; Secure','ignored=other','__pus=next; HttpOnly']},
      '__puus=old; __pugs=guest'),['__pugs=guest','__puus=fresh','__pus=next']);
    assert.deepEqual(quarkResponseCookies({},'.example.test\tTRUE\t/\tTRUE\t0\t__puus\tupdated\n'),['__puus=updated']);
    assert.deepEqual(quarkResponseCookies({'set-cookie':'invalid__puus=test; Path=/'},''),[]);
  });
  await test('Quark native HTTP protocol failure requires a known empty terminal task',()=>{
    const task=Object.assign(new M.DownloadTask(),{provider:'quark-guest',id:'q',engineId:'123',
      status:M.TaskState.Failed,error:'系统下载未完成（Http protocol error）'});
    assert.ok(S.quarkProtocolFailure(task));
    for(const change of [{status:M.TaskState.Unknown},{received:1},{engineId:'rcp:q'},{provider:'direct'},{error:'timeout'}]){
      assert.ok(!S.quarkProtocolFailure({...task,...change}));
    }
  });
  await test('Quark fallback only once on a confirmed empty failed range task',()=>{
    const task=Object.assign(new M.DownloadTask(),{provider:'quark-guest',id:'a',engineId:'rcp:a',
      status:M.TaskState.Failed,error:'分片下载失败（HTTP 403）'});
    assert.ok(S.canFallbackQuark(task));
    for(const change of [{status:M.TaskState.Unknown},{singleConnection:true},{received:1},{engineId:'native'},{provider:'direct'}]){
      assert.ok(!S.canFallbackQuark({...task,...change}));
    }
  });
  await test('video page routing and PeerTube API path',()=>{assert.equal(V.classifyLink('https://v.douyin.com/abc/'),V.LinkKind.VideoPage);assert.equal(V.classifyLink('https://www.bilibili.com/video/BV123'),V.LinkKind.VideoPage);assert.throws(()=>V.directSpec('https://v.douyin.com/abc/'));assert.equal(V.peerTubeApi('https://video.example.test/w/abcdefgh'),'https://video.example.test/api/v1/videos/abcdefgh');assert.equal(V.peerTubeApi('http://video.example.test/w/abcdefgh'),'');});
  await test('resolved file metadata retained and conflicting size rejected',()=>{const input=new I.LinkInput();const s=V.resolvedSpec(input,'https://example.test/a.mp4','peertube','a.mp4',123,'video-id');assert.equal(s.provider,'peertube');assert.equal(s.fileId,'video-id');assert.equal(s.size,123);input.size=10;assert.throws(()=>V.resolvedSpec(input,'https://example.test/a.mp4','peertube','a.mp4',123,'video-id'));});
  await test('all reference cloud hosts route without treating pages as files',()=>{const cases=[['https://pan.quark.cn/s/abc',V.LinkKind.Quark],['https://drive.uc.cn/s/abc',V.LinkKind.UC],['https://pan.baidu.com/s/1abc',V.LinkKind.Baidu],['https://pan.xunlei.com/s/abc',V.LinkKind.Xunlei],['https://yun.139.com/shareweb/#/w/i/abc',V.LinkKind.C139],['https://www.123865.com/s/ab-cd',V.LinkKind.Pan123],['https://abc.share.123pan.cn/123pan/ab-cd',V.LinkKind.Pan123],['https://115cdn.com/s/swabc',V.LinkKind.Pan115],['https://www.guangyapan.com/s/abc',V.LinkKind.Guangya],['https://www.ilanzou.com/s/abc',V.LinkKind.ILanzou],['https://abc.lanzn.com/iabc',V.LinkKind.Lanzou],['https://github.com/example/repo/releases/latest',V.LinkKind.GitHub]];for(const [url,kind] of cases){assert.equal(V.classifyLink(url),kind);assert.throws(()=>V.directSpec(url));}});
  await test('all reference media hosts recognized with exact domain boundaries',()=>{for(const url of ['https://v.douyin.com/abc','https://www.bilibili.com/video/BV123','https://v.kuaishou.com/abc','https://xhslink.com/a','https://weibo.cn/status/abc','https://www.acfun.cn/v/ac123','https://www.pixiv.net/artworks/123'])assert.equal(V.classifyLink(url),V.LinkKind.VideoPage);assert.equal(V.classifyLink('https://pan.quark.cn.example.test/a'),V.LinkKind.Direct);assert.equal(V.classifyLink('https://github.com/example/repo/releases/download/v1/a.zip'),V.LinkKind.Direct);});
  const MF=require(path.join(tmp,'out/core/MediaFormat'));
  const bytes=(arr)=>new Uint8Array(arr);
  const strBytes=(s)=>Uint8Array.from([...s].map(c=>c.charCodeAt(0)));
  await test('album title is short, readable and extension free',()=>{
    const title=MF.albumTitle('资料 1.2.3 | 🎬'+ '中文'.repeat(56)+'.mp4');
    assert.ok(title.startsWith('资料_1_2_3_中文'));
    assert.ok(Buffer.byteLength(title+'.mp4')<255);
    assert.equal(MF.albumTitle('...\x01🎬.webp'),'FlowGet');
    assert.equal(MF.albumTitle('旅行.jpg'),'旅行');
  });
  const fmt=(k,e,a=false)=>new MF.MediaFormat(k,e,a);
  await test('media signatures identify JPEG, PNG, GIF, static/animated WebP, AVIF, HEIC, MP4, MOV, WebM and reject unknown',()=>{
    assert.deepEqual(MF.identifyMedia(bytes([0xFF,0xD8,0xFF,0xE0,0,0,0,0,0,0,0,0])),fmt('image','jpg'));
    assert.deepEqual(MF.identifyMedia(bytes([0x89,0x50,0x4E,0x47,0x0D,0x0A,0x1A,0x0A,0,0,0,0])),fmt('image','png'));
    assert.deepEqual(MF.identifyMedia(strBytes('GIF89a\x00\x00\x00\x00\x00\x00')),fmt('image','gif',true));
    assert.deepEqual(MF.identifyMedia(strBytes('RIFF\x80\x00\x00\x00WEBPVP8X\x0a\x00\x00\x00\x02')),fmt('image','webp',true));

    assert.deepEqual(MF.identifyMedia(strBytes('RIFF\x10\x00\x00\x00WEBPVP8 \x00\x00')),fmt('image','webp',false));
    assert.deepEqual(MF.identifyMedia(strBytes('RIFF\x10\x00\x00\x00WEBPVP8X\x00\x00ANIM')),fmt('image','webp',true));
    assert.deepEqual(MF.identifyMedia(strBytes('\x00\x00\x00\x18ftypavif\x00\x00\x00\x00')),fmt('image','avif',false));
    assert.deepEqual(MF.identifyMedia(strBytes('\x00\x00\x00\x18ftypheic\x00\x00\x00\x00')),fmt('image','heic',false));
    assert.deepEqual(MF.identifyMedia(strBytes('\x00\x00\x00\x18ftypisom\x00\x00\x00\x00')),fmt('video','mp4',false));
    assert.deepEqual(MF.identifyMedia(strBytes('\x00\x00\x00\x18ftypqt  \x00\x00\x00\x00')),fmt('video','mov',false));
    assert.deepEqual(MF.identifyMedia(bytes([0x1A,0x45,0xDF,0xA3,0x9F,0x42,0x82,0x84,0x77,0x65,0x62,0x6D])),fmt('video','webm',false));
    assert.equal(MF.identifyMedia(strBytes('PK\x03\x04\x14\x00\x00\x00\x08\x00\x00\x00')),undefined);
    assert.equal(MF.identifyMedia(bytes([0xFF,0xD8,0xFF])),undefined);
  });
  await test('video quality preference degrades downward to closest available height and falls back safely',()=>{
    assert.equal(MF.pickQualityIndex([1080,540,360],'720p'),1);
    assert.equal(MF.pickQualityIndex([1080,720,540,360],'720p'),1);
    assert.equal(MF.pickQualityIndex([1080,540,360],'highest'),0);
    assert.equal(MF.pickQualityIndex([1080,720],'360p'),1);
    assert.equal(MF.pickQualityIndex([360,540,1080],'720p'),1);
    assert.equal(MF.pickQualityIndex([],'720p'),-1);
    assert.equal(MF.isLikelyAlbumMediaPath('资料/clip.MP4'),true);
    assert.equal(MF.isLikelyAlbumMediaPath('资料/photo.webp'),true);
    assert.equal(MF.isLikelyAlbumMediaPath('资料/archive.zip'),false);
  });
  await test('kuaishou manifest selects highest bitrate stream and degrades downward cleanly',()=>{
    const VP=require(path.join(tmp,'out/core/VideoPage'));
    const html='window.INIT_STATE = {"p1":{"photo":{"photoId":"ks1","caption":"测试","mainMvUrls":[{"url":"https://v1.kwimgs.com/low.mp4"}],"manifest":{"adaptationSet":[{"representation":[{"url":"https://v1.kwimgs.com/540.mp4","width":540,"height":960,"fileSize":2100000},{"url":"https://v1.kwimgs.com/1080.mp4","width":1080,"height":1920,"fileSize":28000000}]}]}}}}';
    assert.equal(VP.kuaishouResult(html,'ks1','highest').video,'https://v1.kwimgs.com/1080.mp4');
    assert.equal(VP.kuaishouResult(html,'ks1','720p').video,'https://v1.kwimgs.com/540.mp4');
    assert.equal(VP.kuaishouResult(html,'ks1','highest').height,1080);
    const html2='window.INIT_STATE = {"p1":{"photo":{"photoId":"ks2","caption":"测试2","mainMvUrls":[{"url":"https://v1.kwimgs.com/orig.mp4"}],"manifestH265":{"adaptationSet":[{"representation":[{"url":"https://v1.kwimgs.com/hevc1080.mp4","width":1080,"height":1920,"fileSize":32000000}]}]}}}}';
    const r2=VP.kuaishouResult(html2,'ks2','highest');
    assert.equal(r2.streams.length,2);
    assert.equal(r2.video,'https://v1.kwimgs.com/hevc1080.mp4');
  });
  await test('Bilibili DASH selector picks highest/capped quality and prefers H.264/HEVC',()=>{
    const BQ=require(path.join(tmp,'out/core/BiliQuality'));
    const mk=(id,bw,cc,url)=>Object.assign(new BQ.BiliDashTrack(),{id,bandwidth:bw,codecid:cc,url});
    const tracks=[
      mk(120,9000000,12,'https://xy.bilivideo.com/4k.m4s'),
      mk(80,3000000,13,'https://xy.bilivideo.com/1080av1.m4s'),
      mk(80,2800000,7,'https://xy.bilivideo.com/1080h264.m4s'),
      mk(64,1500000,7,'https://xy.bilivideo.com/720.m4s')
    ];
    assert.equal(BQ.pickBiliDashVideo(tracks,'highest').id,120);
    assert.equal(BQ.pickBiliDashVideo(tracks,'1080p').codecid,7);
    assert.equal(BQ.pickBiliDashVideo(tracks,'720p').id,64);
    assert.equal(BQ.pickBiliDashVideo(tracks,'360p').id,64);
    const audios=[mk(30216,64000,0,'https://xy.bilivideo.com/a64.m4s'),mk(30280,192000,0,'https://xy.bilivideo.com/a192.m4s')];
    assert.equal(BQ.pickBiliDashAudio(audios).id,30280);
  });
  await test('Fmp4Muxer merges video and audio fMP4 tracks into valid two-track MP4',()=>{
    const MX=require(path.join(tmp,'out/core/Fmp4Muxer'));
    const box=(type,body)=>{
      const b=new Uint8Array(8+body.length);
      const dv=new DataView(b.buffer);
      dv.setUint32(0,b.length);
      for(let i=0;i<4;i++) b[4+i]=type.charCodeAt(i);
      b.set(body,8);
      return b;
    };
    const cat=(...arrs)=>{const n=arrs.reduce((s,a)=>s+a.length,0);const o=new Uint8Array(n);let p=0;for(const a of arrs){o.set(a,p);p+=a.length;}return o;};
    const mkTrack=(payloadByte)=>{
      const mvhd=new Uint8Array(100); new DataView(mvhd.buffer).setUint32(96,2);
      const tkhd=new Uint8Array(84); new DataView(tkhd.buffer).setUint32(12,1);
      const trex=new Uint8Array(24); new DataView(trex.buffer).setUint32(4,1);
      const moov=box('moov',cat(box('mvhd',mvhd),box('trak',box('tkhd',tkhd)),box('mvex',box('trex',trex))));
      const mfhd=new Uint8Array(8); new DataView(mfhd.buffer).setUint32(4,1);
      const tfhd=new Uint8Array(8); new DataView(tfhd.buffer).setUint32(4,1);
      const moof=box('moof',cat(box('mfhd',mfhd),box('traf',box('tfhd',tfhd))));
      const mdat=box('mdat',new Uint8Array([payloadByte,payloadByte,payloadByte,payloadByte]));
      return cat(box('ftyp',new Uint8Array(12)),moov,moof,mdat);
    };
    const memSrc=(buf)=>({size:buf.length,read:(off,len)=>buf.subarray(off,off+len)});
    const chunks=[];
    MX.muxFmp4(memSrc(mkTrack(0xAA)),memSrc(mkTrack(0xBB)),{write:(c)=>chunks.push(new Uint8Array(c))});
    const out=cat(...chunks);
    const MF2=require(path.join(tmp,'out/core/MediaFormat'));
    assert.deepEqual(MF2.identifyMedia(out.subarray(0,32)),new MF2.MediaFormat('video','mp4',false));
    const dv=new DataView(out.buffer);
    let pos=0, moovCount=0, moofCount=0, mdatCount=0, audioTrackFound=false;
    while(pos+8<=out.length){
      const sz=dv.getUint32(pos);
      const t=String.fromCharCode(out[pos+4],out[pos+5],out[pos+6],out[pos+7]);
      if(t==='moov') moovCount++;
      if(t==='moof'){
        moofCount++;
        // Check second moof has track_ID === 2 in tfhd
        if(moofCount===2 && dv.getUint32(pos+8+16+8+12)===2) audioTrackFound=true;
      }
      if(t==='mdat') mdatCount++;
      pos+=sz;
    }
    assert.equal(moovCount,1);
    assert.equal(moofCount,2);
    assert.equal(mdatCount,2);
    assert.equal(audioTrackFound,true);
  });
  console.log('TOTAL '+count+' passed');
}
main().catch(e=>{console.error(e);process.exitCode=1}).finally(()=>fs.rmSync(tmp,{recursive:true,force:true}));
