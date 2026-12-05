#!/usr/bin/env node
// Render a GuiDump JSON to PNG.
//
//   node tools/preview/gui/render_gui.mjs <dump.json> <out.png>
//        [--width 1280 --height 720] [--scale 2]
//        [--bg "#rrggbb" | --bg-image file.png] [--images map.json]
//        [--layout auto|js|engine] [--zindex Sibling|Global] [--outline]
//        [--root <name>] [--layout-out rects.json] [--compare]
//
// --layout auto   : (default) lay out with the JS engine and real fonts. When the
//                   dump carries engine rects for this viewport size, the JS engine
//                   is first checked against them; where a node disagrees (an
//                   unsupported feature) the engine rects are used for that
//                   container's children and the nodes are listed.
// --layout js     : always use the JS layout engine (any viewport size).
// --layout engine : always paint from the engine rects stored in the dump. Note
//                   the headless engine measures ALL text with Source Sans, so
//                   AutomaticSize text boxes are sized for the wrong font.
// --use-abs / --no-abs : aliases for --layout engine / --layout js.
// --images map.json    : { "rbxassetid://123": "relative/or/absolute.png", ... }
// --root name          : when the dump holds several roots, render only this one
// --compare            : print JS-layout vs engine-rect error statistics
import { readFileSync, writeFileSync, mkdirSync } from 'node:fs';
import { dirname, resolve } from 'node:path';
import { render, compareRecords, parseArgs, loadImageMap } from './harness.mjs';
import { rootsOf } from './layout.mjs';

const { positional, opts } = parseArgs(process.argv.slice(2), ['outline', 'compare', 'use-abs', 'no-abs']);
if (opts['use-abs']) opts.layout = 'engine';
if (opts['no-abs']) opts.layout = 'js';
if (positional.length < 2) {
  console.error('usage: render_gui.mjs <dump.json> <out.png> [--width W --height H] [--scale 2] [--bg #hex | --bg-image f.png] [--images map.json] [--layout auto|js|engine] [--zindex Sibling|Global] [--outline] [--root name] [--layout-out f.json] [--compare]');
  process.exit(2);
}
let dump = JSON.parse(readFileSync(positional[0], 'utf8'));
if (opts.root) {
  const all = rootsOf(dump).concat(Object.values(dump).filter((v) => v && typeof v === 'object' && v.class));
  const pick = all.find((r) => r && r.name === opts.root) || dump[opts.root];
  if (!pick) {
    console.error(`root "${opts.root}" not found`);
    process.exit(2);
  }
  dump = pick;
}

const result = await render(dump, {
  width: opts.width ? Number(opts.width) : undefined,
  height: opts.height ? Number(opts.height) : undefined,
  scale: opts.scale ? Number(opts.scale) : 2,
  bg: opts.bg,
  bgImage: opts['bg-image'] ? resolve(opts['bg-image']) : undefined,
  images: loadImageMap(opts.images),
  layout: opts.layout,
  pxPerStud: opts['px-per-stud'] ? Number(opts['px-per-stud']) : undefined,
  zindex: opts.zindex,
  outline: opts.outline,
});

mkdirSync(dirname(resolve(positional[1])), { recursive: true });
writeFileSync(positional[1], result.png);
const v = result.verified;
const check = v
  ? v.mismatches.length
    ? `JS layout DISAGREES with engine on ${v.mismatches.length}/${v.nodes} nodes`
    : `JS layout verified against engine rects (${v.nodes} nodes, max ${v.max.toFixed(2)}px)`
  : 'no engine rects for this viewport, JS layout unverified';
console.log(
  `wrote ${positional[1]} (${result.width}x${result.height} @${result.scale}x, ${result.records.length} gui nodes, painted from: ${{ engine: 'engine rects', mixed: 'JS layout + engine rects where they disagree', js: 'JS layout' }[result.layoutUsed]}; ${check})`,
);
if (v) {
  for (const m of v.mismatches.slice(0, 15)) {
    console.log(`  mismatch ${m.err.toFixed(1).padStart(6)}px  ${m.path}  js=[${m.emu.map((x) => x.toFixed(1))}] engine=[${m.abs.map((x) => x.toFixed(1))}]`);
  }
}
for (const w of result.warnings) console.log(`  warning: ${w}`);
if (opts['layout-out']) {
  writeFileSync(opts['layout-out'], JSON.stringify(result.records, null, 1));
  console.log(`wrote ${opts['layout-out']}`);
}
if (opts.compare) {
  const cmp = compareRecords(result.records);
  if (!cmp.count) console.log('compare: the dump has no engine rects for this viewport');
  else {
    console.log(`compare (JS layout with headless font model vs engine): ${cmp.count} nodes  mean ${cmp.mean.toFixed(2)}px  p95 ${cmp.p95.toFixed(2)}px  max ${cmp.max.toFixed(2)}px`);
    for (const row of cmp.rows.slice(0, 15)) {
      if (row.err < 0.5) break;
      console.log(`  ${row.err.toFixed(1).padStart(6)}  ${row.path}  js=[${row.js.map((x) => x.toFixed(1))}] engine=[${row.abs.map((x) => x.toFixed(1))}]`);
    }
  }
}
