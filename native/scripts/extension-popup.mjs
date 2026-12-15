// An extension's toolbar popup runs with the extension APIs (Chrome-style browser in its own
// window) and chrome.tabs.query({active, currentWindow}) returns the Derivative tab being viewed.
import { spawn } from 'node:child_process';
import { createServer } from 'node:http';
import { createHash } from 'node:crypto';
import { mkdtemp, rm, writeFile, realpath } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import { join, resolve } from 'node:path';
import assert from 'node:assert/strict';
import { command, waitFor } from './driver.mjs';

const server = createServer((req, res) => { res.setHeader('content-type', 'text/html'); res.end('<!doctype html><title>Shop page</title><h1>Shop</h1>'); });
await new Promise(r => server.listen(0, '127.0.0.1', r));
const site = `http://127.0.0.1:${server.address().port}/shop`;
const extension = await realpath(resolve('native/scripts/fixtures/popup-extension'));
// Chromium names an unpacked extension after its folder path.
const id = [...createHash('sha256').update(extension).digest('hex').slice(0, 32)].map(c => String.fromCharCode(97 + parseInt(c, 16))).join('');
const profile = await mkdtemp(join(tmpdir(), 'derivative-extension-popup-'));
const driver = join(profile, 'driver');
await writeFile(join(profile, 'native-state.json'), JSON.stringify({ version: 1,
  spaces: [{ id: 'personal', name: 'Personal', icon: 'camera.macro', color: 'lavender' }],
  tabs: [{ id: 'one', spaceId: 'personal', url: site, title: 'Shop page', pinned: false, lastActive: 1 }],
  folders: [], favorites: [], history: [], activeSpaceId: 'personal', activeTabId: 'one',
  preferences: { theme: 'dark', sidebarMode: 'fixed', sidebarSize: 'comfortable', restoreSession: true, searchEngine: 'google' } }));
const app = spawn(await realpath(resolve('native/build/Derivative.app/Contents/MacOS/Derivative')),
  ['--use-mock-keychain', `--load-extension=${extension}`, '--disable-features=DisableLoadExtensionCommandLineSwitch'],
  { env: { ...process.env, DERIVATIVE_NATIVE_USER_DATA: profile, DERIVATIVE_NATIVE_TEST_DIRECTORY: driver, DERIVATIVE_NATIVE_AUTOMATED: '1' } });
let logs = ''; app.stderr.on('data', d => logs += d);
const send = (a, v = {}) => command(driver, a, v);
const snapshot = () => send('snapshot');
let stage = 'startup';
try {
  await waitFor(async () => (await snapshot()).state.tabs.length === 1, 'app did not start');
  await waitFor(async () => (await snapshot()).tabs?.some?.(t => t.url === site) ?? true, 'page did not load');
  await new Promise(r => setTimeout(r, 2500));
  stage = 'popup';
  let title = '';
  await waitFor(async () => {
    const s = await snapshot();
    if (!s.extensionPopupOpen) await send('extensionPopupURL', { url: `chrome-extension://${id}/popup.html` });
    title = s.extensionPopupTitle; return title.startsWith('OK') || title.startsWith('ERR');
  }, 'popup did not report');
  assert.ok(title.startsWith('OK'), title);
  const seen = JSON.parse(title.slice(3));
  assert.equal(seen.url, site, 'the popup sees the page being viewed');
  assert.equal(seen.title, 'Shop page');
  assert.equal(seen.stored, site, 'extension storage works in the popup');
  assert.ok(seen.runtime, 'chrome.runtime is available');
  console.log('PASS: extension popups get the extension APIs and see the current Derivative tab.');
} catch (error) { console.error('Failed stage:', stage); console.error(logs.slice(-2500)); throw error; }
finally { app.kill(); server.close(); await new Promise(r => setTimeout(r, 1000)); await rm(profile, { recursive: true, force: true }).catch(() => {}); }
