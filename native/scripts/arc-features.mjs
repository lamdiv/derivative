// Auto-archive, restore after restart, ⌘T commands, and the peek card, on an isolated profile.
import { spawn } from 'node:child_process';
import { createServer } from 'node:http';
import { mkdtemp, mkdir, rm, realpath, writeFile, readFile, readdir } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import { join, resolve } from 'node:path';
import assert from 'node:assert/strict';
import { command, waitFor } from './driver.mjs';

const server=createServer((req,res)=>{res.setHeader('content-type','text/html');res.end(`<!doctype html><title>Page ${req.url}</title><h1>${req.url}</h1>`);});
await new Promise(r=>server.listen(0,'127.0.0.1',r));
const address=`http://127.0.0.1:${server.address().port}`;
const profile=await mkdtemp(join(tmpdir(),'derivative-arc-'));
const driver=join(profile,'test-driver');
const executable=await realpath(resolve('native/build/Derivative.app/Contents/MacOS/Derivative'));
const now=Date.now()/1000, old=now-13*3600;
const tab=(id,path,extra={})=>({id,spaceId:'personal',url:address+path,title:'Page '+path,pinned:false,lastActive:now,...extra});
// Seed: one stale Today tab, one stale pinned tab, and two fresh tabs open in a split.
await mkdir(profile,{recursive:true});
await writeFile(join(profile,'native-state.json'),JSON.stringify({version:2,activeSpaceId:'personal',activeTabId:'fresh',
  spaces:[{id:'personal',name:'Personal',icon:'camera.macro',color:'lavender'}],favorites:[],folders:[],history:[],
  tabs:[tab('stale','/stale',{lastActive:old}),tab('pinnedold','/pinned',{lastActive:old,pinned:true}),tab('fresh','/fresh'),tab('other','/other')],
  split:['fresh','other'],splitRatio:0.4,closedTabs:[tab('gone','/gone')],
  preferences:{theme:'dark',sidebarMode:'fixed',sidebarSize:'comfortable',searchEngine:'google',restoreSession:true}}));
let app,logs='';
function launch(){app=spawn(executable,['--use-mock-keychain'],{env:{...process.env,DERIVATIVE_NATIVE_USER_DATA:profile,DERIVATIVE_NATIVE_TEST_DIRECTORY:driver,DERIVATIVE_NATIVE_AUTOMATED:'1'},stdio:['ignore','ignore','pipe']});app.stderr.on('data',c=>{logs+=c;});}
async function quit(){const exited=new Promise(r=>app.once('exit',r));await command(driver,'quit').catch(()=>{});await Promise.race([exited,new Promise(r=>setTimeout(r,8000))]);if(app.exitCode===null)app.kill();}
const snapshot=(query)=>command(driver,'snapshot',query?{query}:{});
try{
  launch();
  await waitFor(async()=>{try{return (await snapshot()).state.tabs.length>0;}catch{return false;}},'Browser did not start');
  let s=await snapshot();
  // Archive: the stale Today tab moves to the archive; pinned and fresh tabs stay.
  assert.deepEqual(s.state.tabs.map(t=>t.id).sort(),['fresh','other','pinnedold']);
  assert.equal(s.state.archive.length,1);assert.equal(s.state.archive[0].url,address+'/stale');
  // Restore: split view and the closed-tab list came back.
  assert.deepEqual(s.splitIDs,['fresh','other']);assert.equal(s.closedTabCount,1);
  // ⌘T: archived tabs and commands are searchable.
  s=await snapshot('archive');assert.ok(s.suggestions.some(r=>r.kind==='archive'&&r.url===address+'/stale'),'archive listing');
  s=await snapshot('stale');assert.ok(s.suggestions.some(r=>r.kind==='archive'),'archived match in normal search');
  s=await snapshot('dark');assert.equal(s.suggestions[0].id,'command.darkMode','dark mode command first');
  s=await snapshot('new sp');assert.equal(s.suggestions[0].id,'command.newSpace');
  s=await snapshot('copy');assert.ok(s.suggestions.some(r=>r.id==='copy'));
  await command(driver,'command.darkMode');await waitFor(async()=>(await snapshot()).dark===false,'dark mode toggle');
  const spaces=(await snapshot()).state.spaces.length;
  await command(driver,'command.newSpace');await waitFor(async()=>(await snapshot()).state.spaces.length===spaces+1,'new Space command');
  await command(driver,'selectSpace',{id:'personal'}).catch(()=>{});
  // Restore from archive.
  const archivedID=(await snapshot()).state.archive[0].id;
  await command(driver,'archive.restore',{id:archivedID});
  await waitFor(async()=>{const s=await snapshot();return s.state.tabs.some(t=>t.url===address+'/stale')&&s.state.archive.length===0;},'restore from archive');
  // Peek: opens as a card over the page, not in the sidebar; close discards it, keep adopts it.
  const count=(await snapshot()).state.tabs.length;
  // Holding ⇧ over a link preloads it, so the card opens with the page already there.
  await command(driver,'peek.prewarm',{url:address+'/peek0'});
  let warm;await waitFor(async()=>{const s=await snapshot();warm=s.peekPrewarmID;return s.peekPrewarmTitle==='Page /peek0';},'prewarm did not load');
  await command(driver,'peek.open',{url:address+'/peek0'});
  s=await snapshot();assert.equal(s.peekID,warm,'peek reuses the preloaded page');assert.equal(s.peekTitle,'Page /peek0','preloaded title shows at once');
  {const t=Date.now();await waitFor(async()=>(await snapshot()).peekCardAlpha>=0.99,'preloaded card did not appear');assert.ok(Date.now()-t<700,'preloaded card appears quickly');}
  await command(driver,'peek.close');await waitFor(async()=>!(await snapshot()).peekOpen,'peek close');
  await command(driver,'peek.open',{url:address+'/peek1'});
  await waitFor(async()=>{const s=await snapshot();return s.peekOpen&&s.peekTitle==='Page /peek1';},'peek did not load');
  s=await snapshot();assert.equal(s.state.tabs.length,count,'peek must not add a sidebar tab');
  await command(driver,'peek.close');
  await waitFor(async()=>!(await snapshot()).peekOpen,'peek close');
  assert.equal((await snapshot()).state.tabs.length,count);
  await command(driver,'peek.open',{url:address+'/peek2'});
  await waitFor(async()=>(await snapshot()).peekTitle==='Page /peek2','peek 2 did not load');
  await command(driver,'peek.keep');
  await waitFor(async()=>{const s=await snapshot();return !s.peekOpen&&s.state.tabs.length===count+1&&s.state.tabs.find(t=>t.id===s.state.activeTabId)?.url===address+'/peek2';},'peek keep');
  // A kept peek is a normal tab: closing it removes it from the sidebar.
  {const kept=(await snapshot()).state.activeTabId;await command(driver,'closeTab',{id:kept});
  await waitFor(async()=>{const s=await snapshot();return s.state.tabs.length===count&&!s.state.tabs.some(t=>t.id===kept);},'kept peek tab did not close');
  await command(driver,'peek.open',{url:address+'/peek2'});await waitFor(async()=>(await snapshot()).peekTitle==='Page /peek2','peek 2 did not reload');
  await command(driver,'peek.keep');await waitFor(async()=>{const s=await snapshot();return !s.peekOpen&&s.state.tabs.length===count+1;},'second peek keep');}
  // The peek card's split button keeps it as a tab beside the page underneath.
  {const base=(await snapshot()).state.activeTabId;
  await command(driver,'peek.open',{url:address+'/peek3'});await waitFor(async()=>(await snapshot()).peekTitle==='Page /peek3','peek 3 did not load');
  await command(driver,'peek.split');
  let peeked;await waitFor(async()=>{const s=await snapshot();peeked=s.state.tabs.find(t=>t.url===address+'/peek3');return !s.peekOpen&&peeked&&s.splitIDs.join()===[base,peeked.id].join()&&s.splitCloseButtons===2;},'peek split did not open split view');
  await command(driver,'split.close');await command(driver,'closeTab',{id:peeked.id});
  await waitFor(async()=>(await snapshot()).state.tabs.length===count+1,'peek split tab did not close');}
  // Dragging a sidebar tab onto the page splits it beside the current tab.
  {const tabs=(await snapshot()).state.tabs;const a=tabs.find(t=>t.url===address+'/fresh'),b=tabs.find(t=>t.url===address+'/other');
  await command(driver,'selectTab',{id:a.id});await command(driver,'dragTab',{id:b.id});
  await waitFor(async()=>(await snapshot()).splitDropAttached,'page drop target did not appear while dragging');
  await command(driver,'splitDrop',{id:b.id,left:true});
  await waitFor(async()=>{const s=await snapshot();return s.splitIDs.join()===[b.id,a.id].join()&&!s.splitDropAttached;},'drop on the left half did not split');
  await command(driver,'split.close');await command(driver,'selectTab',{id:a.id});
  await command(driver,'splitDrop',{id:b.id,left:false});
  await waitFor(async()=>{const s=await snapshot();return s.splitIDs.join()===[a.id,b.id].join()&&s.state.activeTabId===b.id;},'drop on the right half did not split');
  await command(driver,'split.close');
  // Each split pane has a × that closes that pane's tab; the other tab stays open on its own.
  await command(driver,'selectTab',{id:a.id});await command(driver,'split.open',{id:a.id,withId:b.id});
  await waitFor(async()=>(await snapshot()).splitCloseButtons===2,'split panes need their close buttons');
  // Visiting another tab keeps the split as a group; going back shows it again.
  {const other=(await snapshot()).state.tabs.find(t=>t.id!==a.id&&t.id!==b.id&&!t.favoriteId);
  await command(driver,'selectTab',{id:other.id});
  await waitFor(async()=>{const s=await snapshot();return s.splitIDs.length===2&&s.splitCloseButtons===0&&s.pageFrames.length===1;},'another tab shows alone and keeps the split group');
  await command(driver,'selectTab',{id:a.id});
  await waitFor(async()=>{const s=await snapshot();return s.splitCloseButtons===2&&s.pageFrames.length===2;},'going back to a split tab shows the split again');}
  const [left,right]=(await snapshot()).splitIDs,closedURL=(await snapshot()).state.tabs.find(t=>t.id===right).url;
  await command(driver,'splitCloseButton',{index:1});
  await waitFor(async()=>{const s=await snapshot();return s.splitIDs.length===0&&s.splitCloseButtons===0&&!s.state.tabs.some(t=>t.id===right)&&s.state.tabs.some(t=>t.id===left);},'right pane × must close only that tab');
  await command(driver,'reopen');await waitFor(async()=>(await snapshot()).state.tabs.some(t=>t.url===closedURL),'reopen the closed split tab');
  // ⌃⇧= (Arc's shortcut) opens an empty pane beside the tab with the search; picking a tab fills it. 262144 = control, 131072 = shift.
  const reopened=(await snapshot()).state.tabs.find(t=>t.url===closedURL);
  await command(driver,'selectTab',{id:left});
  await command(driver,'menuKey',{key:'=',modifiers:262144+131072});
  await waitFor(async()=>{const s=await snapshot();return s.searchOpen&&s.paneIDs.join()===left+','&&s.splitCloseButtons===2&&s.pageFrames.length===1;},'⌃⇧= did not open an empty pane with the search');
  await command(driver,'dismissSearch');
  await waitFor(async()=>{const s=await snapshot();return !s.searchOpen&&s.paneIDs.length===0&&s.splitCloseButtons===0;},'closing the search must remove the empty pane');
  await command(driver,'menuKey',{key:'=',modifiers:262144+131072});
  await waitFor(async()=>(await snapshot()).searchOpen,'⌃⇧= again');
  await command(driver,'searchChoose',{id:reopened.id});
  await waitFor(async()=>{const s=await snapshot();return !s.searchOpen&&s.splitIDs.join()===[left,reopened.id].join()&&s.splitCloseButtons===2&&s.pageFrames.length===2;},'picking a tab did not fill the empty pane');
  await command(driver,'split.close');
  // Right-click → Open in Split View does the same for that tab.
  await command(driver,'split.empty',{id:reopened.id});
  await waitFor(async()=>{const s=await snapshot();return s.searchOpen&&s.paneIDs.join()===reopened.id+',';},'Open in Split View did not open an empty pane');
  await command(driver,'dismissSearch');
  await command(driver,'split.close');}
  // The split group stays where its tab is in the list instead of jumping to the top.
  {const tabs=(await snapshot()).state.tabs.filter(t=>!t.pinned&&!t.favoriteId);assert.ok(tabs.length>=3);
  const last=tabs[tabs.length-1],first=tabs[0];
  await command(driver,'selectTab',{id:last.id});await command(driver,'split.open',{id:first.id});
  await waitFor(async()=>(await snapshot()).splitIDs.length===2,'split for ordering');
  const rows=(await snapshot()).sidebarControls;const y=id=>rows.find(r=>r.label==='sidebar-tab-select:'+id)?.bounds.y;
  const group=rows.find(r=>r.label==='sidebar-tab-split');assert.ok(group,'split group renders');
  const middle=tabs.filter(t=>t.id!==last.id&&t.id!==first.id);
  assert.ok(middle.length&&middle.every(t=>y(t.id)<group.bounds.y),'split group stays at its tab\'s place (bottom), not the top');
  await command(driver,'split.close');}
  // Private browsing: an in-memory Space whose tabs never reach history or disk.
  {await command(driver,'private.open');
  await waitFor(async()=>(await snapshot()).state.activeSpaceId==='private','private Space did not open');
  await command(driver,'submit',{input:address+'/secret',newTab:true});
  await waitFor(async()=>(await snapshot()).state.tabs.some(t=>t.spaceId==='private'&&t.title==='Page /secret'),'private tab did not load');
  await command(driver,'flush').catch(()=>{});await new Promise(r=>setTimeout(r,600));
  let s=await snapshot();assert.ok(!s.state.history.some(h=>h.url===address+'/secret'),'private visits must not reach history');
  const disk=await readFile(join(profile,'native-state.json'),'utf8');
  assert.ok(!disk.includes('/secret')&&!disk.includes('"private"'),'private tabs must not be written to disk');
  assert.ok(!(await readdir(profile)).includes('Space-private'),'the private profile must stay in memory');
  s=await snapshot('secret');assert.ok(s.suggestions.some(r=>r.kind==='tab'),'private tab is searchable inside the Private Space');
  await command(driver,'private.close');
  await waitFor(async()=>{const s=await snapshot();return s.state.activeSpaceId!=='private'&&!s.state.spaces.some(x=>x.id==='private')&&!s.state.tabs.some(t=>t.spaceId==='private');},'ending private browsing did not clean up');
  s=await snapshot('secret');assert.ok(!s.suggestions.some(r=>r.url===address+'/secret'&&r.kind!=='search'),'nothing private remains in search');}
  // Restore across a restart: close a tab, split two tabs, quit and relaunch.
  const kept=(await snapshot()).state.tabs;const a=kept.find(t=>t.url===address+'/fresh'),b=kept.find(t=>t.url===address+'/other');
  await command(driver,'selectTab',{id:a.id});await command(driver,'split.open',{id:b.id});
  await waitFor(async()=>(await snapshot()).splitIDs.length===2,'split open');
  await quit();
  const saved=JSON.parse(await readFile(join(profile,'native-state.json'),'utf8'));
  assert.equal(saved.split?.length,2,'split saved');assert.ok((saved.closedTabs?.length??0)>=1,'closed tabs saved');
  launch();
  await waitFor(async()=>{try{return (await snapshot()).splitIDs.length===2;}catch{return false;}},'split not restored after restart');
  assert.ok((await snapshot()).closedTabCount>=1,'closed tabs not restored');
  // Turning restore off forgets them.
  await command(driver,'preferences',{restoreSession:'false'});
  s=await snapshot();assert.equal(s.state.split,undefined);assert.equal(s.state.closedTabs,undefined);
  console.log('PASS: idle Today tabs archive and restore, split views and closed tabs survive restart, ⌘T runs commands and finds archived tabs, and peek cards close or become tabs.');
}catch(error){console.error(logs.slice(-3000));throw error;}
finally{if(app&&app.exitCode===null){const exited=new Promise(r=>app.once('exit',r));app.kill();await exited;}server.close();await rm(profile,{recursive:true,force:true,maxRetries:5});}
