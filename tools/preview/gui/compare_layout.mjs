#!/usr/bin/env node
// Browserless check of the JS layout engine against the rects the real engine
// computed (the `abs` fields of a dump made by GuiDump inside the engine).
//
//   node tools/preview/gui/compare_layout.mjs <dump.json> [--top 15] [--fail-over 1.5]
//
// Text is measured by replaying the TextBounds the engine reported, so this
// isolates layout semantics from font metrics. `render_gui.mjs --compare` does the
// same comparison with the previewer's own font model instead.
import { readFileSync } from 'node:fs';
import { prepare, layoutTree, rootsOf, isGuiObject, hasEngineRects, path } from './layout.mjs';

const args = process.argv.slice(2);
const file = args.find((a) => !a.startsWith('--'));
const opt = (name, fallback) => {
  const i = args.indexOf(`--${name}`);
  return i >= 0 ? Number(args[i + 1]) : fallback;
};
if (!file) {
  console.error('usage: compare_layout.mjs <dump.json> [--top 15] [--fail-over px]');
  process.exit(2);
}

const rows = [];
for (const raw of rootsOf(JSON.parse(readFileSync(file, 'utf8')))) {
  const root = prepare(raw);
  if (!hasEngineRects(root)) {
    console.log(`${root.name}: no engine rects (${root.class} reported a zero size), skipped`);
    continue;
  }
  layoutTree(root, { w: root.abs[2], h: root.abs[3] }, {
    measureText: (node) => {
      const tb = node.props.TextBounds || [0, 0];
      return { w: tb[0], h: tb[1] };
    },
  });
  const walk = (node, hidden) => {
    const off = hidden || node.props.Visible === false;
    if (isGuiObject(node) && Array.isArray(node.abs) && !off) {
      const js = [node.rect.x, node.rect.y, node.rect.w, node.rect.h];
      rows.push({ path: path(node), js, engine: node.abs.slice(0, 4), err: Math.max(...js.map((v, i) => Math.abs(v - node.abs[i]))) });
    }
    for (const child of node.gui) walk(child, off);
  };
  walk(root, false);
}

rows.sort((a, b) => b.err - a.err);
const errs = rows.map((r) => r.err);
const mean = errs.reduce((s, v) => s + v, 0) / Math.max(1, errs.length);
const p95 = errs.length ? errs[Math.floor(errs.length * 0.05)] : 0;
const max = errs[0] ?? 0;
console.log(`${rows.length} nodes  mean ${mean.toFixed(3)}px  p95 ${p95.toFixed(2)}px  max ${max.toFixed(2)}px`);
for (const row of rows.slice(0, opt('top', 15))) {
  if (row.err < 0.5) break;
  console.log(`  ${row.err.toFixed(1).padStart(6)}  ${row.path}  js=[${row.js.map((v) => v.toFixed(1))}] engine=[${row.engine.map((v) => v.toFixed(1))}]`);
}
const limit = opt('fail-over', Infinity);
if (max > limit) process.exit(1);
