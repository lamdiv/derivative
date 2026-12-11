// Find in page (⌘F) and idle tab sleep, on an isolated profile.
import { spawn } from 'node:child_process';
import { createServer } from 'node:http';
import { mkdtemp, rm, realpath, readFile } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import { join, resolve } from 'node:path';
import assert from 'node:assert/strict';
import { NativeTarget } from './target.mjs';
import { command, waitFor } from './driver.mjs';

const media=await readFile(resolve('native/Tests/Media/vp9-opus.webm'));
const server=createServer((req,res)=>{if(req.url==='/clip.webm'){res.setHeader('content-type','video/webm');res.end(media);return;}if(req.url==='/music'){res.setHeader('content-type','text/html');res.end('<!doctype html><title>music</title><h1>Native tab /music</h1><video src="/clip.webm" loop></video>');return;}res.setHeader('content-type','text/html');res.end(`<!doctype html><title>${req.url}</title><h1>Native tab ${req.url}</h1><p>apple banana apple cherry apple</p><textarea aria-label="Draft"></textarea>`);});
await new Promise(r=>server.listen(0,'127.0.0.1',r));
const address=`http://127.0.0.1:${server.address().port}`;
const profile=await mkdtemp(join(tmpdir(),'derivative-find-sleep-'));
const driver=join(profile,'test-driver');
const executable=await realpath(resolve('native/build/Derivative.app/Contents/MacOS/Derivative'));
const ports=createServer();await new Promise(r=>ports.listen(0,'127.0.0.1',r));const port=ports.address().port;await new Promise(r=>ports.close(r));
const app=spawn(executable,['--use-mock-keychain',`--remote-debugging-port=${port}`],{env:{...process.env,DERIVATIVE_NATIVE_USER_DATA:profile,DERIVATIVE_NATIVE_TEST_DIRECTORY:driver,DERIVATIVE_NATIVE_AUTOMATED:'1',DERIVATIVE_TAB_SLEEP_SECONDS:'2',DERIVATIVE_NATIVE_TRACE:'1'},stdio:['ignore','ignore','pipe']});
let logs='';app.stderr.on('data',c=>{logs+=c;});
const snapshot=()=>command(driver,'snapshot');
const targets=[];
async function page(path){
  let info;await waitFor(async()=>{try{const list=await fetch(`http://127.0.0.1:${port}/json/list`).then(r=>r.json());info=list.find(p=>p.url===address+path);return !!info;}catch{return false;}},'Missing page '+path);
  const target=new NativeTarget(info.webSocketDebuggerUrl);targets.push(target);await target.ready;
  await waitFor(async()=>await target.evaluate(()=>document.querySelector('h1')?.textContent)==='Native tab '+path,'Page did not render '+path);
  return target;
}
try{
  await waitFor(async()=>{try{return (await fetch(`http://127.0.0.1:${port}/json/list`)).ok;}catch{return false;}},'Browser did not start');
  await command(driver,'submit',{input:address+'/idle',newTab:true});await page('/idle');
  await command(driver,'submit',{input:address+'/edited',newTab:true});const edited=await page('/edited');
  await edited.evaluate(()=>{document.querySelector('textarea').value='unsaved';return true;});
  await command(driver,'submit',{input:address+'/front',newTab:true});await page('/front');

  // Find in page
  await command(driver,'find',{text:'apple'});
  // A background test window may not get an active match; a visible one shows "1 of 3".
  await waitFor(async()=>/^(1 of 3|3 found)$/.test((await snapshot()).findStatus),'Find did not report 3 matches');
  await command(driver,'findNext');
  await waitFor(async()=>/^([123] of 3|3 found)$/.test((await snapshot()).findStatus),'Find next did not keep the match count');
  await command(driver,'find',{text:'durian'});
  await waitFor(async()=>(await snapshot()).findStatus==='No results','Find did not report no results');
  await command(driver,'closeFind');assert.equal((await snapshot()).findOpen,false);

  // Tab sleep: the idle background tab sleeps, the edited one stays loaded.
  const tabs=(await snapshot()).state.tabs;const idle=tabs.find(t=>t.url.endsWith('/idle'));const kept=tabs.find(t=>t.url.endsWith('/edited'));
  await waitFor(async()=>(await snapshot()).sleepingIDs.includes(idle.id),'Idle background tab did not sleep');
  let s=await snapshot();
  assert.equal(s.state.tabs.length,3,'Sleeping must keep the tab in the sidebar');
  assert.ok(!s.sleepingIDs.includes(kept.id),'A tab with unsaved typing must not sleep');
  assert.equal(s.loadedPages,2);
  await command(driver,'selectTab',{id:idle.id});await page('/idle');
  s=await snapshot();assert.ok(!s.sleepingIDs.includes(idle.id),'Selecting a sleeping tab wakes it');
  // Audio indicator: a playing tab shows a speaker, and muting it sticks.
  await command(driver,'submit',{input:address+'/music',newTab:true});const music=await page('/music');
  await music.evaluate(()=>document.querySelector('video').play().then(()=>true),undefined,true);
  const musicTab=(await snapshot()).state.tabs.find(t=>t.url.endsWith('/music'));
  await waitFor(async()=>(await snapshot()).audibleIDs.includes(musicTab.id),'Playing tab did not show the audio indicator');
  await command(driver,'tabMute',{id:musicTab.id,muted:true});
  await waitFor(async()=>(await snapshot()).mutedIDs.includes(musicTab.id),'Muting the tab did not stick');
  await music.evaluate(()=>{document.querySelector('video').pause();return true;});
  await command(driver,'tabMute',{id:musicTab.id,muted:false});
  await waitFor(async()=>{const s=await snapshot();return !s.audibleIDs.includes(musicTab.id)&&!s.mutedIDs.includes(musicTab.id);},'Paused, unmuted tab kept its audio indicator');
  console.log('PASS: audio indicator follows playback and per-tab mute.');
  console.log('PASS: find in page counts and steps through matches; idle background tabs sleep, keep their place, skip unsaved edits, and wake on selection.');
}catch(error){console.error(logs.slice(-3000));throw error;}
finally{for(const t of targets)t.close();const exited=new Promise(r=>app.once('exit',r));app.kill();await exited;server.close();await rm(profile,{recursive:true,force:true,maxRetries:5});}
