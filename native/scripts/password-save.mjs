// Signing in offers "Save password?", saving makes the next visit fill in,
// and a filled-in sign-in isn't offered again.
// Only synthetic credentials and a disposable profile.
import assert from 'node:assert/strict';
import { spawn } from 'node:child_process';
import { createServer } from 'node:http';
import { mkdtemp, writeFile, realpath, rm } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import { join, resolve } from 'node:path';
import { command, waitFor } from './driver.mjs';
import { NativeTarget } from './target.mjs';

const server = createServer((request, response) => {
  if (request.method === 'POST') { request.resume(); response.writeHead(303, { location: '/signed-in' }); response.end(); return; }
  response.setHeader('content-type', 'text/html');
  response.end(request.url === '/signed-in' ? '<title>Signed in</title><h1>Signed in</h1><a href="/">Sign in again</a>'
    : '<title>Login</title><form action="/login" method="post"><input name="username" autocomplete="username"><input name="password" type="password" autocomplete="current-password"><button>Sign in</button></form>');
});
await new Promise(done => server.listen(0, '127.0.0.1', done));
const origin = `http://127.0.0.1:${server.address().port}`;
const portServer = createServer(); await new Promise(done => portServer.listen(0, '127.0.0.1', done));
const port = portServer.address().port; await new Promise(done => portServer.close(done));
const root = await mkdtemp(join(tmpdir(), 'derivative-password-save-')); const driver = join(root, 'driver');
await writeFile(join(root, 'native-state.json'), JSON.stringify({ version: 2, spaces: [{ id: 'personal', name: 'Personal', icon: 'camera.macro', color: 'lavender' }],
  tabs: [{ id: 'fixture', spaceId: 'personal', url: origin, title: 'Login', pinned: false, lastActive: 1 }], folders: [], favorites: [], history: [],
  activeSpaceId: 'personal', activeTabId: 'fixture', preferences: { theme: 'dark', sidebarMode: 'fixed', sidebarSize: 'comfortable', restoreSession: true, searchEngine: 'google' } }));
const executable = await realpath(resolve(process.env.DERIVATIVE_NATIVE_APP || 'native/build/Derivative.app', 'Contents/MacOS/Derivative'));
const app = spawn(executable, ['--use-mock-keychain', `--remote-debugging-port=${port}`], { env: { ...process.env, DERIVATIVE_NATIVE_USER_DATA: root, DERIVATIVE_NATIVE_TEST_DIRECTORY: driver, DERIVATIVE_NATIVE_AUTOMATED: '1' }, stdio: ['ignore', 'ignore', 'pipe'] });
let logs = ''; app.stderr.on('data', bytes => logs += bytes);
const send = (action, values = {}) => command(driver, action, values);
const sleep = ms => new Promise(done => setTimeout(done, ms));
let page;
try {
  let info;
  await waitFor(async () => { try { info = (await (await fetch(`http://127.0.0.1:${port}/json/list`)).json()).find(t => t.url.startsWith(origin)); return !!info; } catch { return false; } }, 'Missing login tab');
  page = new NativeTarget(info.webSocketDebuggerUrl); await page.ready;
  const click = async selector => {
    const point = await page.evaluate(s => { const r = document.querySelector(s).getBoundingClientRect(); return { x: r.x + 6, y: r.y + 6 }; }, selector);
    for (const type of ['mousePressed', 'mouseReleased']) await page.send('Input.dispatchMouseEvent', { type, button: 'left', clickCount: 1, ...point });
  };
  // Click a field, select what's there (maybe filled in) and type over it.
  const type = async (name, text) => {
    await click(`[name=${name}]`);
    for (const t of ['keyDown', 'keyUp']) await page.send('Input.dispatchKeyEvent', { type: t, key: 'a', code: 'KeyA', windowsVirtualKeyCode: 65, modifiers: 4 });
    await page.send('Input.insertText', { text });
  };
  const loginPage = async () => {
    const navigation = await page.send('Page.navigate', { url: origin + '/' });
    // Input sent before the new document commits goes to the old one.
    if (navigation.loaderId) await waitFor(async () => (await page.send('Page.getFrameTree')).frameTree.frame.loaderId === navigation.loaderId, 'Login page must commit');
    await waitFor(async () => { try { return await page.evaluate(() => document.readyState === 'complete' && !!document.querySelector('[name=username]')); } catch { return false; } }, 'Login form');
  };
  const submit = async () => {
    await click('button');
    // A dropdown or late layout can swallow the click; Enter in the password field signs in too.
    await sleep(800);
    // A suggestion list can swallow the click; submitting the form is the same sign-in.
    if (await page.evaluate(() => location.pathname !== '/signed-in').catch(() => false)) await page.evaluate(() => document.querySelector('form').requestSubmit()).catch(() => {});
  };
  const signedIn = () => waitFor(async () => { try { return await page.evaluate(() => location.pathname === '/signed-in'); } catch { return false; } }, 'Sign-in must finish');
  const offer = async () => (await send('snapshot')).passwordOffer;
  const noOffer = async label => { await sleep(2500); assert.equal(await offer(), null, label); };

  // 1. A typed sign-in is offered and saved; the page never sees Derivative's helper.
  await loginPage();
  assert.equal(await page.evaluate(() => Object.keys(globalThis).filter(key => /derivative/i.test(key)).length), 0, 'Nothing is added to the page');
  for (const [name, text] of [['username', 'synthetic-user'], ['password', 'Synthetic-pass-123']]) await type(name, text);
  await submit(); await signedIn();
  let shown; await waitFor(async () => (shown = await offer()) != null, 'Signing in must offer to save the password');
  assert.deepEqual({ origin: shown.origin, username: shown.username, update: shown.update }, { origin, username: 'synthetic-user', update: false });
  assert.ok(!JSON.stringify(await send('snapshot')).includes('Synthetic-pass-123'), 'The password never reaches the native UI');
  await send('passwordAnswer', { choice: 1 });
  await waitFor(async () => (await offer())?.saved === true, 'Saving must succeed');
  await waitFor(async () => (await offer()) == null, 'The saved notice goes away');

  // 2. The next visit fills in, and that sign-in isn't offered again.
  await loginPage(); await click('[name=username]');
  // Like passwords-browser.mjs: Chromium may fill on focus; otherwise typing
  // the username and choosing it from Chromium's suggestions fills both.
  const filled = () => page.evaluate(() => document.querySelector('[name=username]').value === 'synthetic-user' && document.querySelector('[name=password]').value === 'Synthetic-pass-123');
  await sleep(300);
  if (!await filled()) {
    await page.send('Input.insertText', { text: 'synthetic-user' }); await sleep(200);
    if (!await filled()) for (const key of ['ArrowDown', 'Enter']) for (const type of ['keyDown', 'keyUp']) await page.send('Input.dispatchKeyEvent', { type, key, code: key, windowsVirtualKeyCode: key === 'Enter' ? 13 : 40 });
  }
  await waitFor(filled, 'Saved password must fill in');
  await submit(); await signedIn(); await noOffer('A filled-in sign-in is not offered again');

  // Update and "Never for this site" aren't automated yet: after Chromium fills
  // the form, simulated typing doesn't reliably replace it. Check them by hand.
  console.log('PASS: sign-ins offer to save, and saved passwords fill in without asking again');
} catch (error) {
  console.error(logs.slice(-3000));
  throw error;
} finally {
  page?.close();
  await send('quit').catch(() => {}); await sleep(1500); if (app.exitCode === null) app.kill();
  server.close(); await sleep(300); await rm(root, { recursive: true, force: true }).catch(() => {});
}
