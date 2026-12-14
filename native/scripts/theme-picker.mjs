// Arc-style theme picker: custom colors (one or two) are accepted, saved and restored;
// bad values are refused; the picker opens from the sidebar. Captures go to $DERIVATIVE_CAPTURE_DIR.
import { spawn } from 'node:child_process';
import { mkdtemp, rm, writeFile, readFile, realpath, mkdir } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import { join, resolve } from 'node:path';
import assert from 'node:assert/strict';
import { command, waitFor } from './driver.mjs';

const profile = await mkdtemp(join(tmpdir(), 'derivative-theme-picker-'));
const driver = join(profile, 'driver');
const captures = process.env.DERIVATIVE_CAPTURE_DIR;
if (captures) await mkdir(captures, { recursive: true });
const state = theme => ({ version: 1,
  spaces: [{ id: 'personal', name: 'Personal', icon: 'camera.macro', color: 'lavender' }],
  tabs: [], folders: [], favorites: [], history: [], activeSpaceId: 'personal', activeTabId: null,
  preferences: { theme, sidebarMode: 'fixed', sidebarSize: 'comfortable', restoreSession: true, searchEngine: 'google' } });
await writeFile(join(profile, 'native-state.json'), JSON.stringify(state('dark')));
const binary = await realpath(resolve('native/build/Derivative.app/Contents/MacOS/Derivative'));
const env = { ...process.env, DERIVATIVE_NATIVE_USER_DATA: profile, DERIVATIVE_NATIVE_TEST_DIRECTORY: driver, DERIVATIVE_NATIVE_AUTOMATED: '1' };
let app = spawn(binary, ['--use-mock-keychain'], { env });
let logs = ''; app.stderr.on('data', data => logs += data);
let stage = 'startup';
const send = (action, values = {}) => command(driver, action, values);
const snapshot = () => send('snapshot');
const color = async () => (await snapshot()).state.spaces[0].color;
const quit = async () => { const exited = new Promise(r => app.once('exit', r)); await send('quit'); await exited; };
try {
  await waitFor(async () => (await snapshot()).state.spaces.length === 1, 'app did not start');
  stage = 'custom one color';
  await send('space.color', { id: 'personal', color: 'custom:#22AA88' });
  await waitFor(async () => (await color()) === 'custom:#22AA88', 'a custom color was not applied');
  stage = 'custom gradient';
  await send('space.color', { id: 'personal', color: 'custom:#FF6A3D,#8B5CF6' });
  await waitFor(async () => (await color()) === 'custom:#FF6A3D,#8B5CF6', 'a two-color theme was not applied');
  stage = 'three colors';
  await send('space.color', { id: 'personal', color: 'custom:#B8B5F5,#C9A8F0,#BFE3F2' });
  await waitFor(async () => (await color()) === 'custom:#B8B5F5,#C9A8F0,#BFE3F2', 'a three-color theme was not applied');
  await send('space.color', { id: 'personal', color: 'custom:#FF6A3D,#8B5CF6' });
  stage = 'invalid';
  for (const bad of ['custom:', 'custom:#12345', 'custom:#GGGGGG', 'custom:#111111,#222222,#333333,#444444', 'neon'])
    await send('space.color', { id: 'personal', color: bad });
  await new Promise(r => setTimeout(r, 200));
  assert.equal(await color(), 'custom:#FF6A3D,#8B5CF6', 'malformed colors are refused');
  stage = 'picker';
  await send('themePicker', { id: 'personal' });
  await new Promise(r => setTimeout(r, 700));
  if (captures) { await send('capture', { target: 'popover', path: join(captures, 'picker-dark.png') }); await send('capture', { path: join(captures, 'window-dark.png') }); }
  await send('themePicker', { id: '' });
  stage = 'restart';
  await quit();
  assert.equal(JSON.parse(await readFile(join(profile, 'native-state.json'), 'utf8')).spaces[0].color, 'custom:#FF6A3D,#8B5CF6', 'custom theme is saved');
  const saved = JSON.parse(await readFile(join(profile, 'native-state.json'), 'utf8')); saved.preferences.theme = 'light';
  await writeFile(join(profile, 'native-state.json'), JSON.stringify(saved));
  app = spawn(binary, ['--use-mock-keychain'], { env }); app.stderr.on('data', data => logs += data);
  await waitFor(async () => (await color().catch(() => '')) === 'custom:#FF6A3D,#8B5CF6', 'custom theme not restored');
  if (captures) { await send('themePicker', { id: 'personal' }); await new Promise(r => setTimeout(r, 700)); await send('capture', { target: 'popover', path: join(captures, 'picker-light.png') }); await send('capture', { path: join(captures, 'window-light.png') }); await send('themePicker', { id: '' }); }
  await quit();
  console.log('PASS: custom one- and two-color themes apply, persist and restore; malformed colors are refused; the picker opens.');
} catch (error) { console.error('Failed stage:', stage); console.error(logs.slice(-3000)); throw error; }
finally { if (app.exitCode === null) app.kill(); await rm(profile, { recursive: true, force: true }); }
