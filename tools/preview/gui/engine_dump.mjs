#!/usr/bin/env node
// Run a UI-building Luau script in the real engine (Open Cloud Luau Execution) and
// save the GuiDump JSON. The place does not need to contain GuiDump: the module
// source is inlined ahead of the script.
//
//   node tools/preview/gui/engine_dump.mjs <script.luau> <out.json> [--fixture f.luau ...]
//        [--universe ID --place ID] [--timeout 60s]
//
// The script sees `GuiDump` (and anything defined by --fixture files) as locals and
// must `return` a JSON-safe value. Requests go through curl so the container proxy
// (which injects credentials for apis.roblox.com) is honoured.
import { execFileSync } from 'node:child_process';
import { readFileSync, writeFileSync, mkdirSync } from 'node:fs';
import { dirname, resolve } from 'node:path';
import { fileURLToPath } from 'node:url';

const here = dirname(fileURLToPath(import.meta.url));
const args = process.argv.slice(2);
const positional = [];
const opts = { universe: '10781547546', place: '133822529285162', timeout: '60s', fixture: [] };
for (let i = 0; i < args.length; i++) {
  const a = args[i];
  if (a === '--fixture') opts.fixture.push(args[++i]);
  else if (a.startsWith('--')) opts[a.slice(2)] = args[++i];
  else positional.push(a);
}
if (positional.length < 2) {
  console.error('usage: engine_dump.mjs <script.luau> <out.json> [--fixture f.luau]');
  process.exit(2);
}

export function inlineModule(source, name) {
  // Turn a ModuleScript body into top-level code that leaves `name` as a local.
  return source
    .replace(/^--!strict\s*$/m, '')
    .replace(/^export type /gm, 'type ')
    .replace(new RegExp(`^return ${name}\\s*$`, 'm'), '');
}

const guiDump = inlineModule(
  readFileSync(resolve(here, '../../../src/dev/GuiDump.luau'), 'utf8'),
  'GuiDump',
);
const fixtures = opts.fixture.map((f) => readFileSync(f, 'utf8')).join('\n');
const script = [guiDump, fixtures, readFileSync(positional[0], 'utf8')].join('\n');

function curl(method, url, body) {
  const cmd = ['-sS', '-m', '60', '-X', method, url];
  if (body !== undefined) cmd.push('-H', 'Content-Type: application/json', '--data-binary', '@-');
  const out = execFileSync('curl', cmd, { input: body, maxBuffer: 64 * 1024 * 1024 });
  return JSON.parse(out.toString('utf8'));
}

const base = 'https://apis.roblox.com/cloud/v2';
const task = curl(
  'POST',
  `${base}/universes/${opts.universe}/places/${opts.place}/luau-execution-session-tasks`,
  JSON.stringify({ script, timeout: opts.timeout }),
);
if (!task.path) {
  console.error('create failed:', JSON.stringify(task));
  process.exit(1);
}
let state = task;
const sleep = (ms) => new Promise((r) => setTimeout(r, ms));
for (let i = 0; i < 90 && !['COMPLETE', 'FAILED', 'CANCELLED'].includes(state.state); i++) {
  await sleep(2000);
  state = curl('GET', `${base}/${task.path}`);
}
if (state.state !== 'COMPLETE') {
  console.error('task', state.state, JSON.stringify(state.error ?? state, null, 2));
  try {
    const logs = curl('GET', `${base}/${task.path}/logs`);
    console.error(JSON.stringify(logs, null, 2).slice(0, 4000));
  } catch {}
  process.exit(1);
}
const result = state.output?.results?.[0];
mkdirSync(dirname(resolve(positional[1])), { recursive: true });
writeFileSync(positional[1], JSON.stringify(result));
console.log(`wrote ${positional[1]} (${JSON.stringify(result).length} bytes)`);
