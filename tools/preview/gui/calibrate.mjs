#!/usr/bin/env node
// Fit Roblox TextSize -> local font em size from engine TextBounds.
//
//   node tools/preview/gui/calibrate.mjs            (reads fixtures/font_probe_engine.json,
//                                                    writes fixtures/font_calibration.json)
//
// Model per Roblox family+weight:  boundsX ~= em * TextSize * W100/100 + k * glyphs
// where W100 is the width of the string at 100px in the local stand-in font.
// Re-measure the engine side (TextService:GetTextBoundsAsync, real fonts) with:
//   node tools/preview/gui/engine_dump.mjs tools/preview/gui/fixtures/font_probe.luau \
//        tools/preview/gui/fixtures/font_probe_engine.json
import { createRequire } from 'node:module';
import { readFileSync, writeFileSync, readdirSync, existsSync } from 'node:fs';
import { dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';
import { FONTS, DEFAULT_ROBLOX_FAMILY } from './fonts.mjs';

const here = dirname(fileURLToPath(import.meta.url));
const { chromium } = createRequire('/opt/node-tools/node_modules/')('playwright');
const PACKAGES = {};
for (const f of Object.values(FONTS)) PACKAGES[f.css] = f.pkg;

const probe = JSON.parse(readFileSync(join(here, 'fixtures/font_probe_engine.json'), 'utf8'));
const faces = [];
for (const [family, pkg] of Object.entries(PACKAGES)) {
  const dir = join(here, 'node_modules/@fontsource', pkg, 'files');
  if (!existsSync(dir)) continue;
  for (const file of readdirSync(dir)) {
    const m = file.match(new RegExp(`^${pkg}-latin-(\\d+)-normal\\.woff2$`));
    if (m) faces.push({ family, weight: Number(m[1]), b64: readFileSync(join(dir, file)).toString('base64') });
  }
}

const variants = [...new Set(probe.rows.map((r) => `${r[0]}|${r[1]}`))].map((key) => {
  const [roblox, weight] = key.split('|');
  return { key, roblox, weight: Number(weight), family: (FONTS[roblox] || FONTS[DEFAULT_ROBLOX_FAMILY]).css };
});

const browser = await chromium.launch();
const page = await browser.newPage();
const measured = await page.evaluate(
  async ({ faces, variants, strings }) => {
    for (const f of faces) {
      const face = new FontFace(f.family, `url(data:font/woff2;base64,${f.b64})`, { weight: String(f.weight) });
      await face.load();
      document.fonts.add(face);
    }
    const c = document.createElement('canvas').getContext('2d');
    const out = {};
    for (const v of variants) {
      c.font = `${v.weight} 100px "${v.family}"`;
      const m = c.measureText('Hg');
      out[v.key] = {
        natural: 100 / (m.fontBoundingBoxAscent + m.fontBoundingBoxDescent),
        widths: strings.map((s) => c.measureText(s).width),
      };
    }
    return out;
  },
  { faces, variants, strings: probe.strings },
);
await browser.close();

const table = {};
console.log('family|weight'.padEnd(22), 'em'.padStart(7), 'k'.padStart(6), 'natural'.padStart(8), 'rms px'.padStart(7), 'max px'.padStart(7), 'lineH/size');
for (const v of variants) {
  const rows = probe.rows.filter((r) => r[0] === v.roblox && r[1] === v.weight);
  // least squares for y = em*a + k*b
  let saa = 0, sab = 0, sbb = 0, say = 0, sby = 0;
  const pts = rows.map((r) => {
    const a = (r[2] * measured[v.key].widths[r[3] - 1]) / 100;
    const b = [...probe.strings[r[3] - 1]].length;
    const y = r[4] - 0.5; // TextBounds are rounded up to whole pixels
    return { a, b, y, size: r[2] };
  });
  for (const p of pts) {
    // weight small sizes equally with large ones (relative error)
    const w = 1 / (p.y * p.y);
    saa += w * p.a * p.a; sab += w * p.a * p.b; sbb += w * p.b * p.b; say += w * p.a * p.y; sby += w * p.b * p.y;
  }
  const det = saa * sbb - sab * sab;
  let em = (say * sbb - sby * sab) / det;
  let k = (saa * sby - sab * say) / det;
  if (!(k >= 0 && k < 1.5)) {
    k = 0.3;
    em = pts.reduce((s, p) => s + (p.y - k * p.b) / p.a, 0) / pts.length;
  }
  let se = 0, mx = 0;
  for (const p of pts) {
    const e = em * p.a + k * p.b - p.y;
    se += e * e;
    mx = Math.max(mx, Math.abs(e));
  }
  const lineRatio = rows.reduce((s, r) => s + r[5] / r[2], 0) / rows.length;
  table[v.key] = { em: Number(em.toFixed(4)), k: Number(k.toFixed(3)), lineHeight: Number(lineRatio.toFixed(3)), standIn: v.family };
  console.log(v.key.padEnd(22), em.toFixed(4).padStart(7), k.toFixed(3).padStart(6), measured[v.key].natural.toFixed(4).padStart(8), Math.sqrt(se / pts.length).toFixed(2).padStart(7), mx.toFixed(2).padStart(7), lineRatio.toFixed(3));
}
writeFileSync(join(here, 'fixtures/font_calibration.json'), JSON.stringify(table, null, 1));
console.log('wrote fixtures/font_calibration.json');
