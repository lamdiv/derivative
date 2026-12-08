// Only synthetic credentials and disposable profiles. Never reads a real vault.
import assert from 'node:assert/strict';
import { randomUUID } from 'node:crypto';
import { spawn, execFileSync } from 'node:child_process';
import { createServer } from 'node:http';
import { mkdtemp, readFile, writeFile, realpath, rm } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import { join, resolve } from 'node:path';
import { command, waitFor } from './driver.mjs';
import { NativeTarget } from './target.mjs';
const realKeychain = process.argv.includes('--real-keychain');
const interactiveReplacement = process.argv.includes('--interactive-replacement');
let firstIdentity;
const root = await mkdtemp(join(tmpdir(), 'derivative-passwords-test-'));
const driver = join(root, 'driver');
const server = createServer((req, res) => {
  if (req.method === 'POST') { req.resume(); res.writeHead(303, { location: '/signed-in' }); res.end(); return; }
  res.setHeader('content-type', 'text/html');
  res.end(req.url === '/signed-in' ? '<title>Signed in</title><h1>Signed in</h1>' : '<title>Login fixture</title><form action="/login" method="post"><input name="username" autocomplete="username"><input name="password" type="password" autocomplete="current-password"><button>Sign in</button></form>');
});
await new Promise(resolve => server.listen(0, '127.0.0.1', resolve));
const origin = `http://127.0.0.1:${server.address().port}`;
const portServer = createServer(); await new Promise(resolve => portServer.listen(0, '127.0.0.1', resolve)); const port = portServer.address().port; await new Promise(resolve => portServer.close(resolve));
await writeFile(join(root, 'native-state.json'), JSON.stringify({ version: 2, spaces: [{ id: 'personal', name: 'Personal', icon: 'camera.macro', color: 'lavender' }, { id: 'work', name: 'Work', icon: 'diamond', color: 'mint' }], tabs: [{ id: 'fixture', spaceId: 'personal', url: origin, title: 'Login fixture', pinned: false, lastActive: 1 }], folders: [], favorites: [], history: [], activeSpaceId: 'personal', activeTabId: 'fixture', preferences: { theme: 'light', sidebarMode: 'fixed', sidebarSize: 'comfortable', restoreSession: true, searchEngine: 'google' } }));
const executable = await realpath(resolve(process.env.DERIVATIVE_NATIVE_APP || 'native/build/Derivative.app', 'Contents/MacOS/Derivative'));
let app, logs = '', targets = [];
const send = (action, values = {}) => command(driver, action, values);
const list = () => fetch(`http://127.0.0.1:${port}/json/list`).then(r => r.json());
async function connect(predicate) {
  let info;
  await waitFor(async () => { try { info = (await list()).find(predicate); return !!info; } catch { return false; } }, 'Missing fixture target');
  const target = new NativeTarget(info.webSocketDebuggerUrl); targets.push(target); await target.ready;
  await waitFor(async () => { try { return await target.evaluate(() => document.readyState === 'complete'); } catch { return false; } }, 'Target loading');
  return { target, id: info.id };
}
async function launch() {
  app = spawn(executable, [...(realKeychain ? [] : ['--use-mock-keychain']), `--remote-debugging-port=${port}`], { env: { ...process.env, DERIVATIVE_NATIVE_USER_DATA: root, DERIVATIVE_NATIVE_TEST_DIRECTORY: driver, DERIVATIVE_NATIVE_AUTOMATED: interactiveReplacement ? '0' : '1' }, stdio: ['ignore', 'ignore', 'pipe'] });
  app.stderr.on('data', bytes => logs += bytes);
  const page = (await connect(t => t.url.startsWith('http://'))).target;
  if (realKeychain) {
    const identity = JSON.parse(await readFile(join(root, 'keychain-identity.json'), 'utf8'));
    assert.match(identity.service, /^Derivative(?: Development)? Safe Storage$/);
    assert.match(identity.account, /^app\.derivative\.browser\.native\./);
    if (firstIdentity) assert.deepEqual(identity, firstIdentity);
    firstIdentity = identity;
    // Metadata only, never ask security to print the stored encryption secret.
    execFileSync('security', ['find-generic-password', '-s', identity.service, '-a', identity.account], { stdio: 'ignore' });
  }
  return page;
}
async function quit() {
  await send('quit'); await waitFor(async () => app.exitCode !== null, 'Native shutdown must close all password windows');
  for (const target of targets) target.close(); targets = [];
}
async function fill(login, expectedPassword) {
  await send('selectTab', {id:'fixture'});
  const navigation = await login.send('Page.navigate', { url: origin + '/' });
  if (navigation.loaderId) {
    await waitFor(async () => (await login.send('Page.getFrameTree')).frameTree.frame.loaderId === navigation.loaderId, 'Commit the new login document before sending input');
  }
  await waitFor(async () => { try { return await login.evaluate(() => document.readyState === 'complete' && !!document.querySelector('[name=username]')); } catch { return false; } }, 'Login form');
  const point = await login.evaluate(() => { const r = document.querySelector('[name=username]').getBoundingClientRect(); return { x: r.x + r.width / 2, y: r.y + r.height / 2 }; });
  await login.send('Input.dispatchMouseEvent', { type: 'mousePressed', button: 'left', clickCount: 1, ...point });
  await login.send('Input.dispatchMouseEvent', { type: 'mouseReleased', button: 'left', clickCount: 1, ...point });
  const filled = () => login.evaluate(password => document.querySelector('[name=username]')?.value === 'derivative-fixture' && document.querySelector('[name=password]')?.value === password, expectedPassword);
  // Let Chromium's asynchronous store lookup and autofill settle after focus.
  await new Promise(resolve => setTimeout(resolve, 150));
  if (await filled()) return;
  // Imports add multiple accounts for this origin. Filter by the fixture's
  // username instead of assuming Chromium puts that account in the first row.
  for (const type of ['keyDown', 'keyUp']) await login.send('Input.dispatchKeyEvent', { type, key: 'a', code: 'KeyA', windowsVirtualKeyCode: 65, modifiers: 4 });
  await login.send('Input.insertText', { text: 'derivative-fixture' });
  // Background integration windows don't receive animation frames.
  await new Promise(resolve => setTimeout(resolve, 100));
  if (await filled()) return;
  for (const key of ['ArrowDown', 'Enter']) {
    for (const type of ['keyDown', 'keyUp']) await login.send('Input.dispatchKeyEvent', { type, key, code: key, windowsVirtualKeyCode: key === 'Enter' ? 13 : 40 });
  }
  await waitFor(filled, 'Chromium autofill in an embedded tab');
}
const makeTestValue = tag => `Synthetic-${tag}-${randomUUID()}`;
const initialValue = makeTestValue('Only');
const changedValue = makeTestValue('Changed');
const importedValue = makeTestValue('Import');
const replacedValue = makeTestValue('Replaced');
const thirdValue = makeTestValue('Third');
const workValue = makeTestValue('Work');
try {
  let login = await launch();
  await send('passwords', { id: 'personal' });
  const first = await connect(t => t.url.startsWith('chrome://password-manager'));
  const manager = first.target;
  await waitFor(async () => (await send('snapshot')).passwordWindowCount === 1, 'Manager creation');
  await send('passwords', { id: 'personal' });
  assert.equal((await send('snapshot')).passwordWindowCount, 1, 'Repeated clicks reuse the Space window');
  assert.equal(await manager.evaluate(() => typeof chrome.passwordsPrivate), 'object');
  await manager.evaluate(async ({ url, value }) => {
    await chrome.passwordsPrivate.addPassword({ url, username: 'derivative-fixture', password: value, note: 'Disposable test', useAccountStore: false });
  }, { url: origin, value: initialValue });
  await waitFor(async () => await manager.evaluate(async () => (await chrome.passwordsPrivate.getSavedPasswordList()).length) === 1, 'Saving with Chromium');
  await fill(login, initialValue);
  await manager.evaluate(async value => {
    const credential = (await chrome.passwordsPrivate.getSavedPasswordList())[0];
    await chrome.passwordsPrivate.changeCredential({ ...credential, password: value });
  }, changedValue);
  await fill(login, changedValue);
  await writeFile(join(driver, 'passwords.csv'), `name,url,username,password\nFixture,${origin}/imported,import-fixture,${importedValue}\n`, { mode: 0o600 });
  await send('password.import', {id:'personal',path:join(driver,'passwords.csv')});
  await waitFor(async()=>!(await send('snapshot')).passwordImport.busy,'Native password import');
  let imported=(await send('snapshot')).passwordImport;
  assert.equal(imported.status,'SUCCESS'); assert.equal(imported.imported,1);
  assert.equal(JSON.stringify(imported).includes('Synthetic'),false,'Native results must never contain passwords');
  await waitFor(async () => await manager.evaluate(async () => (await chrome.passwordsPrivate.getSavedPasswordList()).length) === 2, 'CSV import');
  await writeFile(join(driver,'passwords.csv'),`name,url,username,password\nConflict,${origin}/,derivative-fixture,${replacedValue}\nNew,${origin}/new,third-fixture,${thirdValue}\n`,{mode:0o600});
  await send('password.import',{id:'personal',path:join(driver,'passwords.csv')});
  await waitFor(async()=>!(await send('snapshot')).passwordImport.busy,'Native conflict preview');
  let conflicts=(await send('snapshot')).passwordImport;
  assert.equal(conflicts.status,'CONFLICTS'); assert.equal(conflicts.conflicts.length,1);
  assert.equal(JSON.stringify(conflicts).includes('Synthetic'),false,'Conflict metadata must never contain passwords');
  await send('password.resolve',{replace:[]});
  await waitFor(async()=>!(await send('snapshot')).passwordImport.busy,'Keeping existing passwords');
  assert.equal((await send('snapshot')).passwordImport.status,'SUCCESS');
  await fill(login, changedValue);
  assert.equal(await manager.evaluate(async () => (await chrome.passwordsPrivate.getSavedPasswordList()).length),3);
  if (interactiveReplacement) {
    console.log('Protected replacement requests macOS authentication; complete that prompt manually.');
  await send('password.import',{id:'personal',path:join(driver,'passwords.csv')});
  await waitFor(async()=>!(await send('snapshot')).passwordImport.busy,'Second conflict preview');
  conflicts=(await send('snapshot')).passwordImport;
  await send('password.resolve',{replace:conflicts.conflicts.map(e=>e.id)});
  const authDeadline=Date.now()+120000;
  while((await send('snapshot')).passwordImport.busy && Date.now()<authDeadline) await new Promise(resolve=>setTimeout(resolve,100));
  assert.equal((await send('snapshot')).passwordImport.busy,false,'Complete the macOS authentication prompt manually');
  assert.equal((await send('snapshot')).passwordImport.status,'SUCCESS');
  await fill(login, replacedValue);
  }
  await login.send('Page.navigate', { url: `http://localhost:${server.address().port}/` });
  await waitFor(async () => await login.evaluate(() => location.hostname === 'localhost' && !!document.querySelector('[name=username]')), 'Different-origin login');
  assert.equal(await login.evaluate(() => document.querySelector('[name=password]').value), '', 'No cross-origin password autofill');
  assert.equal(await login.evaluate(() => typeof chrome.passwordsPrivate), 'undefined', 'Websites cannot access the privileged manager API');
  const blocked = await login.send('Page.navigate', { url: 'chrome://password-manager/passwords' });
  assert.equal(blocked.errorText, 'net::ERR_ABORTED', 'Ordinary web tabs cannot navigate into the privileged manager');
  await writeFile(join(driver,'work.csv'),`name,url,username,password\nWork,${origin}/work,work-fixture,${workValue}\n`,{mode:0o600});
  await send('password.import',{id:'work',path:join(driver,'work.csv')});
  await waitFor(async()=>!(await send('snapshot')).passwordImport.busy,'Cold native import creates its own hidden manager');
  assert.equal((await send('snapshot')).passwordImport.status,'SUCCESS');
  const work = (await connect(t => t.url.startsWith('chrome://password-manager') && t.id !== first.id)).target;
  assert.deepEqual(await work.evaluate(async () => (await chrome.passwordsPrivate.getSavedPasswordList()).map(e=>e.username)),['work-fixture'],'Spaces must have separate password stores');
  await quit();
  const database = join(root, 'Space-personal', 'Login Data');
  const encrypted = execFileSync('/usr/bin/sqlite3', ['-readonly', database, "SELECT count(*), sum(length(password_value)>0), sum(CAST(password_value AS TEXT) LIKE 'Synthetic%') FROM logins"], { encoding: 'utf8' }).trim();
  assert.equal(encrypted, '3|3|0', 'Passwords must be encrypted in the Chromium database');
  login = await launch();
  await send('passwords', { id: 'personal' });
  const restored = (await connect(t => t.url.startsWith('chrome://password-manager'))).target;
  assert.equal(await restored.evaluate(async () => (await chrome.passwordsPrivate.getSavedPasswordList()).length), 3, 'Saved and imported passwords survive restart');
  await fill(login, interactiveReplacement ? replacedValue : changedValue);
  await quit();
  if (!interactiveReplacement) console.log('Protected password replacement retains macOS authentication and requires a separate interactive check.');
  console.log('PASS: Chromium password save/edit, selected autofill in Alloy tabs, native CSV import and keep-existing conflicts, per-Space isolation, privileged-page boundaries, encrypted database values, restart persistence, and clean manager shutdown.');
} catch (error) { console.error(logs.slice(-3000)); throw error; }
finally {
  for (const target of targets) target.close();
  if (app?.exitCode === null) { app.kill('SIGTERM'); await new Promise(resolve => setTimeout(resolve, 500)); }
  if (realKeychain) {
    let identity = firstIdentity;
    if (!identity) { try { identity = JSON.parse(await readFile(join(root, 'keychain-identity.json'), 'utf8')); } catch {} }
    if (identity && /^Derivative(?: Development)? Safe Storage$/.test(identity.service) && /^app\.derivative\.browser\.native\./.test(identity.account)) {
      try { execFileSync('security', ['delete-generic-password', '-s', identity.service, '-a', identity.account], { stdio: 'ignore' }); } catch {}
    }
  }
  server.close(); await rm(root, { recursive: true, force: true, maxRetries: 10, retryDelay: 200 });
}
