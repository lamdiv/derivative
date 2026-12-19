// Removing a past page from ⌘T / address bar suggestions: the × on a history row and ⇧⌫.
import { spawn } from 'node:child_process';
import { createServer } from 'node:http';
import { mkdtemp, rm, writeFile, realpath } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import { join, resolve } from 'node:path';
import assert from 'node:assert/strict';
import { command, waitFor } from './driver.mjs';

const server = createServer((req, res) => { res.setHeader('content-type', 'text/html'); res.end('<!doctype html><title>Page</title><h1>Page</h1>'); });
await new Promise(resolve => server.listen(0, '127.0.0.1', resolve));
const address = `http://127.0.0.1:${server.address().port}`;
const profile = await mkdtemp(join(tmpdir(), 'derivative-search-history-'));
const driver = join(profile, 'driver');
const visit = (url, title, at) => ({ url, title, visitedAt: at });
const history = [
  visit('https://example.com/forget-alpha', 'Forget alpha', 3),
  visit('https://example.com/forget-beta', 'Forget beta', 2),
  visit('https://example.com/forget-alpha', 'Forget alpha', 1),
  visit('https://example.com/keep-gamma', 'Keep gamma', 1),
  // One Google search whose address Google rewrote while loading (and its AI Overview), plus a tracked link.
  visit('https://www.google.com/search?q=derivative+browser&sca_esv=1&ei=abc', 'derivative browser - Google Search', 5),
  visit('https://www.google.com/search?q=derivative+browser&sca_esv=2&ved=xyz&mstk=1#fpstate=ive', 'derivative browser - Google Search', 4),
  visit('https://google.com/search?q=derivative+browser&oq=deriv&gs_lp=e', 'derivative browser - Google Search', 3),
  visit('https://news.example.org/story?utm_source=x', 'Story', 2),
  visit('https://news.example.org/story#comments', 'Story', 1),
];
await writeFile(join(profile, 'native-state.json'), JSON.stringify({ version: 1,
  spaces: [{ id: 'personal', name: 'Personal', icon: 'camera.macro', color: 'lavender' }],
  tabs: [{ id: 'one', spaceId: 'personal', url: address+'/page', title: 'Page', pinned: false, lastActive: 1 }],
  folders: [], favorites: [], history, activeSpaceId: 'personal', activeTabId: 'one',
  preferences: { theme: 'dark', sidebarMode: 'fixed', sidebarSize: 'comfortable', restoreSession: true, searchEngine: 'google' } }));
const app = spawn(await realpath(resolve('native/build/Derivative.app/Contents/MacOS/Derivative')), ['--use-mock-keychain'],
  { env: { ...process.env, DERIVATIVE_NATIVE_USER_DATA: profile, DERIVATIVE_NATIVE_TEST_DIRECTORY: driver, DERIVATIVE_NATIVE_AUTOMATED: '1' } });
let logs = ''; app.stderr.on('data', data => logs += data);
let stage = 'startup';
const send = (action, values = {}) => command(driver, action, values);
const snapshot = (query) => send('snapshot', query ? { query } : {});
const historyRows = s => s.searchResults.filter(r => r.kind === 'history').map(r => r.url);
try {
  await waitFor(async () => (await snapshot()).state.tabs.length === 1 && !(await snapshot()).homeVisible, 'app did not start');
  stage = 'suggestions';
  await send('search'); await send('searchQuery', { query: 'forget' });
  await waitFor(async () => historyRows(await snapshot()).length === 2, 'history suggestions did not appear');
  {
    const urls = (await snapshot()).state.history.map(h => h.url);
    assert.equal(urls.filter(u => u.includes('google.com/search')).length, 1, 'one Google search must be one history entry, whatever its address');
    assert.equal(urls.filter(u => u.includes('news.example.org/story')).length, 1, 'tracking parameters and #fragments must not make extra history entries');
  }
  assert.equal((await snapshot()).searchResults[0].kind, 'search', 'Enter searches for typed words first');
  {const site=await snapshot('exam');assert.equal(site.suggestions[0].url.includes('example.com'),true,'a site that starts with the text comes first');assert.equal(site.suggestions[1].kind,'search');}
  for (const typed of ['https://example.com/keep-gamma', 'example.com/keep-gamma']) {const known=await snapshot(typed);assert.equal(known.suggestions[0].url,'https://example.com/keep-gamma','a typed address already in history opens it, not a search: '+typed);assert.equal(known.suggestions[1].kind,'search');}
  {const fresh=await snapshot('https://edgeframe.live/offer');assert.equal(fresh.suggestions[0].kind,'url','a new address with any domain ending opens it');}
  {const words=await snapshot('forget alpha');assert.equal(words.suggestions[0].kind,'search','words with spaces search first');}

  stage = 'shift-delete without picking a row';
  await waitFor(async () => (await snapshot()).searchFocused, 'search field never took focus');
  await send('searchKey', { shift: true });
  let s = await snapshot();
  assert.equal(historyRows(s).length, 2, '⇧⌫ while typing must edit the text, not remove a suggestion');
  assert.equal(s.searchText, 'forge', '⇧⌫ while typing deletes a character');
  await send('searchQuery', { query: 'forget' });
  await waitFor(async () => historyRows(await snapshot()).length === 2, 'suggestions after retyping');

  stage = 'shift-delete on a picked row';
  s = await snapshot();
  const target = s.searchResults.findIndex(r => r.url === 'https://example.com/forget-alpha');
  await send('searchMove', { step: target - s.searchSelected });  // ↑/↓ to the row
  assert.equal((await snapshot()).searchSelected, target);
  await send('searchKey', { shift: true });
  await waitFor(async () => !historyRows(await snapshot()).includes('https://example.com/forget-alpha'), '⇧⌫ did not remove the picked suggestion');
  s = await snapshot();
  assert.equal(s.searchText, 'forget', 'removing a suggestion leaves the typed text alone');
  assert.deepEqual(s.state.history.map(h => h.url).filter(u => u.includes('example.com')).sort(), ['https://example.com/forget-beta', 'https://example.com/keep-gamma'], 'every visit of that page leaves history, others stay');

  stage = 'forward delete';
  await send('searchMove', { step: 0 });
  s = await snapshot();
  if (s.searchResults[s.searchSelected]?.kind !== 'history') {
    const beta = s.searchResults.findIndex(r => r.url === 'https://example.com/forget-beta');
    await send('searchMove', { step: beta - s.searchSelected });
  }
  await send('searchKey', { shift: true, forward: true });
  await waitFor(async () => historyRows(await snapshot()).length === 0, '⇧⌦ did not remove the suggestion');

  stage = 'restart';
  const exited = new Promise((resolve, reject) => { const timer = setTimeout(() => reject(new Error('Quit failed')), 10000); app.once('exit', () => { clearTimeout(timer); resolve(); }); });
  await send('quit'); await exited; assert.equal(app.exitCode, 0, logs);
  const saved = JSON.parse(await (await import('node:fs/promises')).readFile(join(profile, 'native-state.json'), 'utf8'));
  assert.deepEqual(saved.history.map(h => h.url).filter(u => u.includes('example.com')), ['https://example.com/keep-gamma'], 'removals are saved');
  console.log('PASS: ⇧⌫ and ⇧⌦ remove a picked history suggestion (every visit of that page) and keep the rest; typing ⇧⌫ still edits text; removals persist.');
} catch (error) { console.error('Failed stage:', stage); console.error(logs.slice(-3000)); console.error(await snapshot().catch(() => null)); throw error; }
finally {
  if (app.exitCode === null && app.signalCode === null) { const done = new Promise(resolve => app.once('exit', resolve)); app.kill(); await done; }
  server.closeAllConnections(); await new Promise(resolve => server.close(resolve));
  await rm(profile, { recursive: true, force: true, maxRetries: 5, retryDelay: 100 });
}
