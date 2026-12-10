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
  const files=['core','providers'].flatMap(d=>fs.readdirSync(path.join(tmp,d)).map(n=>path.join(tmp,d,n)));
  cp.execFileSync(process.platform==='win32'?'tsc.cmd':'tsc',['--strict','--target','ES2020','--module','commonjs','--outDir',path.join(tmp,'out'),...files],{stdio:'inherit',shell:process.platform==='win32'});
  const M=require(path.join(tmp,'out/core/Models')), P=require(path.join(tmp,'out/core/PathPolicy')), S=require(path.join(tmp,'out/core/Scheduler')), R=require(path.join(tmp,'out/core/Recovery')), V=require(path.join(tmp,'out/providers/Provider')), C=require(path.join(tmp,'out/providers/CloudScan'));
  let count=0; const test=async(name,fn)=>{await fn();console.log('PASS '+name);count++};
  const missing={inspect:async()=>({exists:false,regular:false,size:-1})};
  const spec=(name,n=3)=>V.directSpec('https://example.test/'+encodeURIComponent(name),name,n);
  const task=(id,state,batch='one',relativePath='资料/a.jpg')=>Object.assign(new M.DownloadTask(),{id,status:state,batchId:batch,relativePath});
  await test('Chinese and nested path preserved',()=>assert.equal(P.safeRelativePath('资料/中文 图.jpg'),'资料/中文 图.jpg'));
  await test('unsafe paths rejected',()=>{for(const p of ['../a','/a','a/../b','C:/x','a\\b','a//b','a/','CON.txt','a.','a/ x','a\x00b'])assert.throws(()=>P.safeRelativePath(p));});
  await test('URL validation and share recognition',()=>{assert.throws(()=>P.validateDirectUrl('file:///a'));assert.throws(()=>P.validateDirectUrl('https://user:pass@example.test/a'));assert.throws(()=>P.validateDirectUrl('https://a\\b/a'));assert.equal(V.classifyLink('https://pan.quark.cn/s/abc'),V.LinkKind.Quark);assert.throws(()=>V.directSpec('https://pan.quark.cn/s/abc'));assert.equal(P.urlFileName('https://example.test/a%2Fb'),'download.bin');});
  await test('batch TSV import and unknown length',()=>{const v=V.parseBatch('https://example.test/a\t资料/a\t3\nhttps://example.test/b');assert.equal(v.length,2);assert.equal(v[0].size,3);assert.equal(v[1].size,-1);assert.throws(()=>V.parseBatch('https://example.test/a\ta\t1.5'));});
  await test('task and batch status never reports 100% with failures',()=>{const a=task('1',M.TaskState.Completed);const b=task('2',M.TaskState.Failed);assert.equal(M.batchPercent(M.summarize([a,b])),50);assert.equal(M.batchPercent(M.summarize([a])),100);assert.equal(M.batchPercent(M.summarize([])),0);});
  await test('old and new batches separate, multiple directories stay one batch',()=>{const v=[task('1',M.TaskState.Completed,'old'),task('2',M.TaskState.Pending,'new'),task('3',M.TaskState.Pending,'new','其他/b')];assert.equal(M.groupBatches(v).length,2);assert.equal(M.groupBatches(v).find(x=>x.id==='new').stats.total,2);});
  await test('concurrency bounded including preparing and unknown',()=>{const a=[task('1',M.TaskState.Running),task('2',M.TaskState.Unknown),task('3',M.TaskState.Preparing),task('4',M.TaskState.Pending)];assert.equal(S.nextTasks(a,3).length,0);assert.equal(S.nextTasks(a,4)[0].id,'4');});
  await test('range plans exactly cover file with no overlap',()=>{for(let n of [1,9,1048577,100000001,10000000001]){const seg=S.planSegments(n,32,1024);assert.equal(seg[0].start,0);assert.equal(seg.at(-1).end,n-1);assert.ok(seg.length<=32);for(let i=1;i<seg.length;i++)assert.equal(seg[i-1].end+1,seg[i].start);}assert.equal(S.planSegments(0,4).length,0);assert.throws(()=>S.planSegments(-1,4));});
  await test('strict Content-Range validation',()=>{assert.equal(S.validContentRange('bytes 0-99/100',0,99,100),true);assert.equal(S.validContentRange('bytes 0-99/100',0,98,100),false);assert.equal(S.validContentRange('bytes 0-99/99',0,99,99),false);});
  await test('3825 unique, 3286 present, 539 missing with duplicate entries',async()=>{const specs=Array.from({length:3825},(_,i)=>spec('资料/'+i+'.jpg'));const p=await R.planRecovery([...specs,...specs.slice(0,100)],[],{inspect:async(p)=>({exists:parseInt(p.split('/')[1])<3286,regular:true,size:3})});assert.equal(p.scanned,3825);assert.equal(p.complete,3286);assert.equal(p.candidates.length,539);assert.equal(p.duplicates,100);assert.equal(p.conflicts.length,0);});
  await test('active and uncertain native tasks reserved',async()=>{const a=task('1',M.TaskState.Running);const b=task('2',M.TaskState.Failed,'other','资料/b.jpg');b.engineId='unconfirmed';const p=await R.planRecovery([spec('资料/a.jpg'),spec('资料/b.jpg')],[a,b],missing);assert.equal(p.active,2);assert.equal(p.candidates.length,0);});
  await test('unknown file size is not silently skipped; same-size zero valid',async()=>{const local={inspect:async()=>({exists:true,regular:true,size:0})};const p=await R.planRecovery([spec('a',-1),spec('b',0)],[],local);assert.equal(p.complete,1);assert.equal(p.conflicts.length,1);});
  await test('case and directory/file conflicts detected',async()=>{const a=await R.planRecovery([spec('A.jpg'),spec('a.jpg')],[],missing);assert.equal(a.conflicts.length,1);const b=await R.planRecovery([spec('a/b'),spec('a')],[],missing);assert.ok(b.conflicts.length>0);});
  await test('different directories with same basename stay distinct',async()=>{const p=await R.planRecovery([spec('a/x'),spec('b/x')],[],missing);assert.equal(p.candidates.length,2);});
  await test('10000 file preflight bounded without duplicates',async()=>{const p=await R.planRecovery(Array.from({length:10000},(_,i)=>spec('资料/'+i)),[],missing);assert.equal(p.candidates.length,10000);});
  const item=(id,name,directory=false)=>Object.assign(new V.CloudItem(),{id,name,directory,size:3});
  await test('cloud scan pagination, repeated entries, no download-link calls',async()=>{let links=0;const provider={listFiles:async(s,f,c)=>f==='root'?{entries:[item('d','folder',true),item('d','folder',true)],nextCursor:''}:c===''?{entries:[item('x','a')],nextCursor:'2'}:{entries:[item('x','a'),item('y','b')],nextCursor:''},resolveDownload:async()=>{links++;throw Error()}};const v=await C.scanCloud(provider,'s','root','资料',()=>false);assert.equal(v.length,2);assert.equal(links,0);});
  await test('cloud repeated cursor and cancellation fail closed',async()=>{const provider={listFiles:async()=>({entries:[],nextCursor:'again'}),resolveDownload:async()=>{throw Error()}};await assert.rejects(C.scanCloud(provider,'s','root','资料',()=>false));await assert.rejects(C.scanCloud(provider,'s','root','资料',()=>true));});
  await test('cloud cycle and target collision fail closed',async()=>{const p={listFiles:async()=>({entries:[item('root','cycle',true)],nextCursor:''}),resolveDownload:async()=>{throw Error()}};await assert.rejects(C.scanCloud(p,'s','root','资料',()=>false));const q={...p,listFiles:async()=>({entries:[item('a','X'),item('b','x')],nextCursor:''})};await assert.rejects(C.scanCloud(q,'s','root','资料',()=>false));});
  console.log('TOTAL '+count+' passed');
}
main().catch(e=>{console.error(e);process.exitCode=1}).finally(()=>fs.rmSync(tmp,{recursive:true,force:true}));
