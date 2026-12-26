// Remembered per-site permissions: saved choices answer without a prompt,
// can be changed later, stay separate per Space, and allow or block pop-ups.
import { spawn } from 'node:child_process';
import { createServer } from 'node:http';
import { mkdtemp, rm, realpath } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import { join, resolve } from 'node:path';
import assert from 'node:assert/strict';
import { NativeTarget } from './target.mjs';
import { command, waitFor } from './driver.mjs';

const server=createServer((req,res)=>{res.setHeader('content-type','text/html');
  // An embedded page from another site (localhost vs 127.0.0.1), like a course tool inside an LMS.
  // A call page opens its call window with window.open(url, name, features) and talks to it.
  if(req.url==='/caller')return res.end(`<!doctype html><title>Caller</title><button style="position:absolute;left:0;top:0;width:300px;height:100px" onclick="window.callWindow=window.open('/call','call','width=480,height=360')">Call</button><script>addEventListener('message',e=>{window.answer=e.data})</script>`);
  if(req.url==='/call')return res.end(`<!doctype html><title>Call</title><script>window.opener&&window.opener.postMessage('connected','*')</script>`);
  // A video page that asks for DRM (Widevine), like Crunchyroll's player.
  if(req.url==='/drm')return res.end(`<!doctype html><title>DRM video</title><script>/* Players ask once they've loaded. */setTimeout(()=>navigator.requestMediaKeySystemAccess&&navigator.requestMediaKeySystemAccess('com.widevine.alpha',[{videoCapabilities:[{contentType:'video/mp4; codecs="avc1.42E01E"'}]}]).catch(()=>{}),1000)</script><h1>video</h1>`);
  if(req.url==='/frame')return res.end(`<!doctype html><title>Frame</title><iframe src="http://localhost:${server.address().port}/inner" style="position:absolute;left:0;top:0;width:400px;height:200px;border:0"></iframe>`);
  if(req.url==='/inner')return res.end(`<!doctype html><button style="position:absolute;left:0;top:0;width:300px;height:100px" onclick="window.open('http://localhost:${server.address().port}/improve')">Improve score</button>`);
  res.end(`<!doctype html><title>Perm ${req.url}</title><h1>${req.url}</h1>`);});
// Both stacks, so the embedded page's localhost reaches it too.
await new Promise(r=>server.listen(0,r));
const address=`http://127.0.0.1:${server.address().port}`;
const profile=await mkdtemp(join(tmpdir(),'derivative-perms-'));
const driver=join(profile,'test-driver');
const executable=await realpath(resolve('native/build/Derivative.app/Contents/MacOS/Derivative'));
const ports=createServer();await new Promise(r=>ports.listen(0,'127.0.0.1',r));const port=ports.address().port;await new Promise(r=>ports.close(r));
const app=spawn(executable,['--use-mock-keychain',`--remote-debugging-port=${port}`],{env:{...process.env,DERIVATIVE_NATIVE_USER_DATA:profile,DERIVATIVE_NATIVE_TEST_DIRECTORY:driver,DERIVATIVE_NATIVE_AUTOMATED:'1'},stdio:['ignore','ignore','pipe']});
let logs='';app.stderr.on('data',c=>{logs+=c;});
const snapshot=()=>command(driver,'snapshot');
let target;
const ask=()=>target.evaluate(()=>Notification.requestPermission(),undefined,true);
try{
  await waitFor(async()=>{try{return (await fetch(`http://127.0.0.1:${port}/json/list`)).ok;}catch{return false;}},'Browser did not start');
  await command(driver,'submit',{input:address+'/a',newTab:true});
  let info;await waitFor(async()=>{const list=await fetch(`http://127.0.0.1:${port}/json/list`).then(r=>r.json());info=list.find(p=>p.url===address+'/a');return !!info;},'page');
  target=new NativeTarget(info.webSocketDebuggerUrl);await target.ready;
  await waitFor(async()=>(await snapshot()).state.tabs.some(t=>t.url===address+'/a'&&!t.loading),'loaded');
  await command(driver,'site.permission',{kind:'notifications',value:'allow'});
  assert.equal(await ask(),'granted','a saved Allow answers without a prompt');
  await command(driver,'site.permission',{kind:'notifications',value:'block'});
  assert.equal(await ask(),'denied','changing it to Block takes effect');
  let s=await snapshot();const space=s.state.activeSpaceId;
  assert.equal(s.state.sitePermissions[`${space}|${address}|notifications`],'block','saved per Space and site');
  // Pop-ups: blocked by default and counted, opened once allowed.
  const count=s.state.tabs.length;
  // The notification request above used a click's activation; wait it out so the pop-up has none.
  await new Promise(r=>setTimeout(r,5500));
  await target.evaluate(()=>{window.open('/popup1');});
  await new Promise(r=>setTimeout(r,800));
  assert.equal((await snapshot()).state.tabs.length,count,'pop-up stays blocked');
  await command(driver,'site.permission',{kind:'popups',value:'allow'});
  await target.evaluate(()=>{window.open('/popup2');});
  await waitFor(async()=>(await snapshot()).state.tabs.some(t=>t.url===address+'/popup2'),'allowed pop-up did not open');
  await command(driver,'site.permissions.reset',{});
  // A click on a button inside an embedded page from another site opens its tab.
  await new Promise(r=>setTimeout(r,5500));
  await target.send('Page.navigate',{url:address+'/frame'});
  await waitFor(async()=>(await snapshot()).state.tabs.some(t=>t.url===address+'/frame'&&!t.loading),'frame page');
  // The embedded page runs in its own process: click its button there (a real user gesture).
  let inner;await waitFor(async()=>{const list=await fetch(`http://127.0.0.1:${port}/json/list`).then(r=>r.json());inner=list.find(p=>p.url.endsWith('/inner'));return !!inner;},'embedded page');
  const frame=new NativeTarget(inner.webSocketDebuggerUrl);await frame.ready;
  try{await frame.evaluate(()=>{document.querySelector('button').click();},undefined,true);}finally{frame.close();}
  await waitFor(async()=>(await snapshot()).state.tabs.some(t=>t.url.endsWith('/improve')),'a click inside an embedded page from another site must open its tab');
  assert.equal(Object.keys((await snapshot()).state.sitePermissions??{}).length,0,'reset clears the site');
  // The call window opens as a tab that stays linked to its page.
  await new Promise(r=>setTimeout(r,5500));
  await target.send('Page.navigate',{url:address+'/caller'});
  await waitFor(async()=>(await snapshot()).state.tabs.some(t=>t.url===address+'/caller'&&!t.loading),'caller page');
  await target.evaluate(()=>{document.querySelector('button').click();},undefined,true);
  await waitFor(async()=>(await snapshot()).state.tabs.some(t=>t.url===address+'/call'),'the call window must open as a tab');
  await waitFor(async()=>(await target.evaluate(()=>window.answer))==='connected','the call window must be able to talk to the page that opened it');
  assert.equal(await target.evaluate(()=>!!window.callWindow&&!window.callWindow.closed),true,'window.open must return the call window');
  await target.evaluate(()=>window.callWindow.close());
  await waitFor(async()=>!(await snapshot()).state.tabs.some(t=>t.url===address+'/call'),'closing the call window closes its tab');
  // A page that asks for DRM moves to WebKit, keeps its tab, and its site is remembered.
  await command(driver,'submit',{input:address+'/drm',newTab:true});
  await waitFor(async()=>{const s=await snapshot();const tab=s.state.tabs.find(t=>t.url===address+'/drm');return tab&&s.webkitTabs.includes(tab.id);},'a page that asks for DRM must move to WebKit');
  await waitFor(async()=>(await snapshot()).state.tabs.some(t=>t.url===address+'/drm'&&t.title==='DRM video'),'the WebKit tab reports its title');
  assert.ok(((await snapshot()).state.webkitSites??[]).includes('127.0.0.1'),'the site is remembered for next time');
  { const id=(await snapshot()).state.activeTabId; await command(driver,'closeTab',{id}); await waitFor(async()=>!(await snapshot()).webkitTabs.includes(id),'closing a WebKit tab closes its page'); }
  console.log('PASS: per-site permissions are remembered, changeable, saved per Space, control pop-ups, keep call windows linked, and reset.');
}catch(error){console.error(logs.slice(-2000));throw error;}
finally{target?.close();const exited=new Promise(r=>app.once('exit',r));app.kill();await exited;server.close();await rm(profile,{recursive:true,force:true,maxRetries:5});}
