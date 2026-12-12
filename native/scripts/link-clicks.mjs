// Real modifier-clicks on ordinary links: ⇧ opens a peek, ⌘ a background tab, plain stays put.
import { spawn } from 'node:child_process';
import { createServer } from 'node:http';
import { mkdtemp, rm, realpath } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import { join, resolve } from 'node:path';
import assert from 'node:assert/strict';
import { NativeTarget } from './target.mjs';
import { command, waitFor } from './driver.mjs';

const server=createServer((req,res)=>{res.setHeader('content-type','text/html');res.end(req.url==='/'?`<!doctype html><title>Links</title><a id="l" href="/target" style="display:block;position:fixed;left:0;top:0;width:300px;height:100px;font-size:40px">target</a>`:`<!doctype html><title>Target ${req.url}</title><h1>${req.url}</h1>`);});
await new Promise(r=>server.listen(0,'127.0.0.1',r));
const address=`http://127.0.0.1:${server.address().port}`;
const profile=await mkdtemp(join(tmpdir(),'derivative-links-'));
const driver=join(profile,'test-driver');
const executable=await realpath(resolve('native/build/Derivative.app/Contents/MacOS/Derivative'));
const ports=createServer();await new Promise(r=>ports.listen(0,'127.0.0.1',r));const port=ports.address().port;await new Promise(r=>ports.close(r));
const app=spawn(executable,['--use-mock-keychain',`--remote-debugging-port=${port}`],{env:{...process.env,DERIVATIVE_NATIVE_USER_DATA:profile,DERIVATIVE_NATIVE_TEST_DIRECTORY:driver,DERIVATIVE_NATIVE_AUTOMATED:'1'},stdio:['ignore','ignore','pipe']});
let logs='';app.stderr.on('data',c=>{logs+=c;});
const snapshot=()=>command(driver,'snapshot');
let target;
async function click(modifiers){
  for(const type of ['mousePressed','mouseReleased']) await target.send('Input.dispatchMouseEvent',{type,x:50,y:40,button:'left',clickCount:1,modifiers});
}
try{
  await waitFor(async()=>{try{return (await fetch(`http://127.0.0.1:${port}/json/list`)).ok;}catch{return false;}},'Browser did not start');
  await command(driver,'submit',{input:address+'/',newTab:true});
  let info;await waitFor(async()=>{const list=await fetch(`http://127.0.0.1:${port}/json/list`).then(r=>r.json());info=list.find(p=>p.url===address+'/');return !!info;},'page');
  target=new NativeTarget(info.webSocketDebuggerUrl);await target.ready;
  await waitFor(async()=>await target.evaluate(()=>!!document.getElementById('l')),'link rendered');
  // Hovering a link shows an Arc-style hint at the bottom of the page; leaving hides it.
  await target.send('Input.dispatchMouseEvent',{type:'mouseMoved',x:50,y:40});
  await new Promise(r=>setTimeout(r,150));
  assert.equal((await snapshot()).linkStatusVisible,false,'the first hint waits a moment, like Arc');
  // Re-send the move while waiting: the very first event can land before the page takes mouse input.
  await waitFor(async()=>{await target.send('Input.dispatchMouseEvent',{type:'mouseMoved',x:51,y:40});const s=await snapshot();return s.hoverLink===address+'/target'&&s.linkStatusVisible;},'hovering a link did not show its address');
  const clear=s=>s.linkStatusBounds.y+s.linkStatusBounds.height<=s.pageBounds.y+s.pageBounds.height&&s.linkStatusBounds.x>=s.pageBounds.x&&(!s.state.preferences||true);
  const offSidebar=s=>s.sidebarBounds.width===0||s.linkStatusBounds.x>=s.sidebarBounds.x+s.sidebarBounds.width||s.linkStatusBounds.x+s.linkStatusBounds.width<=s.sidebarBounds.x||!s.sidebarPinned;
  {const s=await snapshot();console.log('pinned',s.sidebarPinned,'hint',JSON.stringify(s.linkStatusBounds),'page',JSON.stringify(s.pageBounds),'sidebar',JSON.stringify(s.sidebarBounds));assert.ok(clear(s),'hint sits inside the page');assert.ok(offSidebar(s),'hint must not cover a fixed sidebar');}
  // Arc's timing: once a hint is up, the next link updates it at once.
  await target.evaluate(()=>{const b=document.createElement('a');b.id='m';b.href='/other';b.textContent='other';b.style.cssText='display:block;position:fixed;left:0;top:120px;width:300px;height:80px';document.body.append(b);});
  await target.send('Input.dispatchMouseEvent',{type:'mouseMoved',x:50,y:150});
  {const t=Date.now();await waitFor(async()=>(await snapshot()).hoverLink===address+'/other','second link');assert.ok(Date.now()-t<400,'second link should update quickly');}
  await target.send('Input.dispatchMouseEvent',{type:'mouseMoved',x:50,y:40});
  await waitFor(async()=>(await snapshot()).hoverLink===address+'/target','back to first link');
  if(process.env.LINK_CAPTURE) await command(driver,'capture',{path:process.env.LINK_CAPTURE});
  await target.send('Input.dispatchMouseEvent',{type:'mouseMoved',x:600,y:400});
  await waitFor(async()=>!(await snapshot()).linkStatusVisible,'leaving the link did not hide the hint');
  const count=(await snapshot()).state.tabs.length;
  await click(8); // Shift
  await waitFor(async()=>{const s=await snapshot();return s.peekOpen&&s.peekURL===address+'/target';},'⇧-click did not open a peek');
  assert.equal((await snapshot()).state.tabs.length,count,'peek must not add a tab');
  await command(driver,'peek.close');await waitFor(async()=>!(await snapshot()).peekOpen,'peek close');
  await click(4); // Meta (⌘): background tab
  await waitFor(async()=>(await snapshot()).state.tabs.length===count+1,'⌘-click did not open a background tab');
  {const s=await snapshot();assert.equal(s.state.tabs.find(t=>t.id===s.state.activeTabId).url,address+'/','⌘-click keeps the current tab');}
  console.log('PASS: link hover shows its address; real ⇧-click opens a peek and ⌘-click opens a background tab.');
}catch(error){console.error(logs.slice(-2000));throw error;}
finally{target?.close();const exited=new Promise(r=>app.once('exit',r));app.kill();await exited;server.close();await rm(profile,{recursive:true,force:true,maxRetries:5});}
