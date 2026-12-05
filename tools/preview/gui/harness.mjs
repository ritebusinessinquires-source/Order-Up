// Shared node-side harness: serves the renderer + fonts + images to a headless
// Chromium page and returns the PNG and layout records.
import { createRequire } from 'node:module';
import { readFileSync, existsSync, readdirSync } from 'node:fs';
import { dirname, resolve, join, extname } from 'node:path';
import { fileURLToPath } from 'node:url';
import { rootsOf, toArray } from './layout.mjs';
import { FONTS, DEFAULT_ROBLOX_FAMILY, robloxFamilyName } from './fonts.mjs';

const here = dirname(fileURLToPath(import.meta.url));

function loadPlaywright() {
  const bases = [join(here, 'package.json'), '/opt/node-tools/node_modules/'];
  if (process.env.NODE_PATH) for (const p of process.env.NODE_PATH.split(':')) bases.push(join(p, '/'));
  for (const base of bases) {
    try {
      return createRequire(base)('playwright');
    } catch {}
  }
  throw new Error('playwright not found (expected the preinstalled copy in /opt/node-tools/node_modules)');
}

function usedFamilies(dump) {
  // always include Source Sans: default font and the headless-emulation font
  const families = new Set([DEFAULT_ROBLOX_FAMILY]);
  const walk = (node) => {
    const face = node.props?.FontFace;
    if (face?.family) {
      const name = robloxFamilyName(face.family);
      families.add(FONTS[name] ? name : DEFAULT_ROBLOX_FAMILY);
    }
    for (const child of toArray(node.children)) walk(child);
  };
  for (const root of rootsOf(dump)) walk(root);
  return families;
}

function fontList(families) {
  const fonts = [];
  const seen = new Set();
  for (const name of families) {
    const { css, pkg } = FONTS[name];
    if (seen.has(pkg)) continue;
    seen.add(pkg);
    const dir = join(here, 'node_modules/@fontsource', pkg, 'files');
    if (!existsSync(dir)) continue;
    for (const file of readdirSync(dir)) {
      const m = file.match(new RegExp(`^${pkg}-latin-(\\d+)-(normal|italic)\\.woff2$`));
      if (m) fonts.push({ family: css, weight: Number(m[1]), style: m[2], url: `http://gui.local/font/${pkg}/${file}` });
    }
  }
  return fonts;
}

const MIME = {
  '.mjs': 'text/javascript',
  '.js': 'text/javascript',
  '.json': 'application/json',
  '.html': 'text/html',
  '.png': 'image/png',
  '.jpg': 'image/jpeg',
  '.jpeg': 'image/jpeg',
  '.webp': 'image/webp',
  '.svg': 'image/svg+xml',
  '.woff2': 'font/woff2',
};

// options: { width, height, scale, bg, bgImage, images: {robloxId: localPath},
//            layout: 'auto'|'js'|'engine', zindex, outline, pxPerStud }
export async function render(dump, options = {}) {
  const roots = rootsOf(dump);
  let width = options.width;
  let height = options.height;
  if (!width || !height) {
    const abs = roots[0]?.abs;
    const canvas = roots[0]?.props?.CanvasSize;
    if (Array.isArray(abs) && abs[2] > 0 && abs[3] > 0) [width, height] = [abs[2], abs[3]];
    else if (roots[0]?.class === 'SurfaceGui' && Array.isArray(canvas)) [width, height] = canvas;
    else if (roots[0]?.class === 'BillboardGui' && Array.isArray(roots[0].props?.Size)) {
      // offset = pixels; scale = studs, previewed at `pxPerStud` pixels each
      const [xs, xo, ys, yo] = roots[0].props.Size;
      const pps = options.pxPerStud || 50;
      [width, height] = [Math.max(1, xs * pps + xo), Math.max(1, ys * pps + yo)];
    }
    else [width, height] = [1280, 720];
  }
  const scale = options.scale || 2;

  const imageFiles = [];
  const imageUrls = {};
  for (const [id, file] of Object.entries(options.images || {})) {
    imageUrls[id] = `http://gui.local/img/${imageFiles.length}${extname(file) || '.png'}`;
    imageFiles.push(file);
  }
  let bgImageUrl = null;
  if (options.bgImage) {
    bgImageUrl = `http://gui.local/img/${imageFiles.length}${extname(options.bgImage) || '.png'}`;
    imageFiles.push(options.bgImage);
  }
  const calibrationFile = join(here, 'fixtures/font_calibration.json');
  const calibration = existsSync(calibrationFile) ? JSON.parse(readFileSync(calibrationFile, 'utf8')) : null;

  const { chromium } = loadPlaywright();
  const browser = await chromium.launch();
  try {
    const page = await browser.newPage({
      viewport: { width: Math.ceil(width), height: Math.ceil(height) },
      deviceScaleFactor: scale,
    });
    const errors = [];
    page.on('pageerror', (e) => errors.push(String(e.stack || e)));
    page.on('console', (m) => {
      if (m.type() === 'error') errors.push(m.text());
    });
    await page.route('http://gui.local/**', async (route) => {
      const url = new URL(route.request().url());
      const parts = url.pathname.split('/').filter(Boolean);
      try {
        if (parts[0] === 'index.html') {
          return route.fulfill({
            contentType: 'text/html',
            body: '<!doctype html><html><body style="margin:0;background:#000"><canvas id="out"></canvas><script type="module" src="/app/browser_main.mjs"></script></body></html>',
          });
        }
        if (parts[0] === 'app' && parts.length === 2 && /^[\w.-]+\.mjs$/.test(parts[1])) {
          return route.fulfill({ contentType: MIME['.mjs'], body: readFileSync(join(here, parts[1])) });
        }
        if (parts[0] === 'font' && parts.length === 3 && /^[\w.-]+$/.test(parts[1]) && /^[\w.-]+\.woff2$/.test(parts[2])) {
          return route.fulfill({
            contentType: MIME['.woff2'],
            body: readFileSync(join(here, 'node_modules/@fontsource', parts[1], 'files', parts[2])),
          });
        }
        if (parts[0] === 'img') {
          const index = parseInt(parts[1], 10);
          const file = imageFiles[index];
          return route.fulfill({
            contentType: MIME[extname(file).toLowerCase()] || 'image/png',
            body: readFileSync(file),
          });
        }
      } catch (e) {
        return route.fulfill({ status: 404, body: String(e) });
      }
      return route.fulfill({ status: 404, body: 'not found' });
    });
    await page.goto('http://gui.local/index.html');
    await page.waitForFunction(() => window.__ready === true, null, { timeout: 15000 });
    const info = await page.evaluate(([d, o]) => window.renderGui(d, o), [
      dump,
      {
        width,
        height,
        scale,
        bg: options.bg || null,
        bgImage: bgImageUrl,
        images: imageUrls,
        fonts: fontList(usedFamilies(dump)),
        calibration,
        layout: options.layout || 'auto',
        zindex: options.zindex || null,
        outline: !!options.outline,
      },
    ]);
    if (errors.length) throw new Error(`page errors:\n${errors.join('\n')}`);
    const png = await page.locator('#out').screenshot({ type: 'png' });
    return { png, width, height, scale, ...info };
  } finally {
    await browser.close();
  }
}

// Error statistics between the JS layout (run with the headless engine's font
// model) and the engine rects stored in the dump, over visible nodes.
export function compareRecords(records) {
  const rows = [];
  for (const rec of records) {
    if (!rec.emu || !rec.abs || !rec.visible) continue;
    const d = rec.emu.map((v, i) => Math.abs(v - rec.abs[i]));
    rows.push({ path: rec.path, class: rec.class, err: Math.max(...d), js: rec.emu, abs: rec.abs });
  }
  rows.sort((a, b) => b.err - a.err);
  const errs = rows.map((r) => r.err).sort((a, b) => a - b);
  const mean = errs.reduce((s, v) => s + v, 0) / Math.max(1, errs.length);
  const pct = (q) => (errs.length ? errs[Math.min(errs.length - 1, Math.floor(q * errs.length))] : 0);
  return { count: rows.length, mean, p95: pct(0.95), max: errs[errs.length - 1] ?? 0, rows };
}

export function parseArgs(argv, flags = []) {
  const positional = [];
  const opts = {};
  for (let i = 0; i < argv.length; i++) {
    const a = argv[i];
    if (a.startsWith('--')) {
      const key = a.slice(2);
      if (flags.includes(key)) opts[key] = true;
      else opts[key] = argv[++i];
    } else positional.push(a);
  }
  return { positional, opts };
}

export function loadImageMap(file) {
  if (!file) return {};
  const base = dirname(resolve(file));
  const map = JSON.parse(readFileSync(file, 'utf8'));
  const out = {};
  for (const [id, p] of Object.entries(map)) out[id] = resolve(base, p);
  return out;
}
