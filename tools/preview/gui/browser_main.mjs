// Runs inside headless Chromium (served by harness.mjs). Exposes window.renderGui.
import {
  prepare,
  layoutTree,
  adoptEngineRects,
  adoptEngineChildren,
  hasEngineRects,
  rootsOf,
  isGuiObject,
  isLayer,
  isText,
} from './layout.mjs';
import { makeTextEngine, setCalibration } from './text.mjs';
import { createPainter, imageKey } from './paint.mjs';

function loadImage(url) {
  return new Promise((resolve) => {
    const img = new Image();
    img.onload = () => resolve(img);
    img.onerror = () => resolve(null);
    img.src = url;
  });
}

function nodePath(node) {
  const parts = [];
  for (let n = node; n; n = n.parent) parts.unshift(n.name);
  return parts.join('/');
}

window.renderGui = async function renderGui(dump, opts) {
  const warnings = new Set();
  const warn = (m) => warnings.add(m);

  for (const f of opts.fonts) {
    try {
      const face = new FontFace(f.family, `url(${f.url})`, { weight: String(f.weight), style: f.style });
      await face.load();
      document.fonts.add(face);
    } catch (e) {
      warn(`font failed to load: ${f.family} ${f.weight}`);
    }
  }
  if (opts.calibration) setCalibration(opts.calibration);

  const images = new Map();
  for (const [id, url] of Object.entries(opts.images || {})) {
    const img = await loadImage(url);
    if (img) images.set(imageKey(id), { img, key: id });
    else warn(`image failed to load: ${id}`);
  }

  const mctx = document.createElement('canvas').getContext('2d');
  const backend = {
    measure(text, font) {
      mctx.font = font;
      return mctx.measureText(text).width;
    },
    metrics(font) {
      mctx.font = font;
      const m = mctx.measureText('Hg');
      return { asc: m.fontBoundingBoxAscent, desc: m.fontBoundingBoxDescent };
    },
  };
  // "real": the fonts a Roblox client draws with. "headless": Source Sans for
  // everything, which is what the engine measures with in Luau Execution.
  const textEngine = makeTextEngine({ ...backend, mode: 'real' });
  const headlessText = makeTextEngine({ ...backend, mode: 'headless' });
  const measurer = (engine) => ({
    measureText(node, maxW, maxH, cs) {
      const res = engine.layout(node, maxW, maxH, cs);
      return { w: Math.ceil(res.w - 0.01), h: res.h };
    },
  });

  const UNSUPPORTED = {
    UITableLayout: 'UITableLayout is not implemented (children keep their own Position/Size)',
    UIPageLayout: 'UIPageLayout is not implemented (children keep their own Position/Size)',
    VideoFrame: 'VideoFrame is drawn as a placeholder',
  };
  const scanUnsupported = (node, trail) => {
    const here = `${trail}/${node.name}`;
    if (UNSUPPORTED[node.class]) warn(`${here}: ${UNSUPPORTED[node.class]}`);
    const p = node.props || {};
    if (node.class === 'ScrollingFrame') {
      for (const key of ['VerticalScrollBarInset', 'HorizontalScrollBarInset']) {
        if (p[key] && p[key] !== 'None') warn(`${here}: ${key} = ${p[key]} is not implemented (treated as None)`);
      }
    }
    if (typeof p.MaxVisibleGraphemes === 'number' && p.MaxVisibleGraphemes >= 0) {
      warn(`${here}: MaxVisibleGraphemes is ignored (all text is drawn)`);
    }
    for (const child of Array.isArray(node.children) ? node.children : Object.values(node.children || {})) {
      scanUnsupported(child, here);
    }
  };
  for (const r of rootsOf(dump)) scanUnsupported(r, '');

  const roots = rootsOf(dump).map((r) => prepare(r));
  roots.sort((a, b) => (a.props.DisplayOrder ?? 0) - (b.props.DisplayOrder ?? 0));

  const viewport = { w: opts.width, h: opts.height };
  const records = [];
  const rectOf = (node) => (node.rect ? [node.rect.x, node.rect.y, node.rect.w, node.rect.h] : null);
  const eachGui = (root, fn) => {
    const walk = (node) => {
      if (isGuiObject(node) || isLayer(node)) fn(node);
      for (const child of node.gui) walk(child);
    };
    walk(root);
  };
  const mismatchTolerance = (rec) => Math.max(2, 0.025 * Math.max(rec.abs[2], rec.abs[3]));

  let layoutUsed = 'js';
  let verified = null; // { nodes, max, mismatches: [...] } when engine rects were available
  for (const root of roots) {
    const engine = hasEngineRects(root);
    const matches =
      engine && Math.abs(root.abs[2] - viewport.w) < 0.5 && Math.abs(root.abs[3] - viewport.h) < 0.5;
    eachGui(root, (node) => {
      const rec = {
        path: nodePath(node),
        class: node.class,
        abs: Array.isArray(node.abs) ? node.abs.slice(0, 4) : null,
        visible: node.props.Visible !== false,
      };
      for (let n = node.parent; n; n = n.parent) if (n.props.Visible === false) rec.visible = false;
      if (isText(node)) rec.text = node.props.Text;
      node.record = rec;
      records.push(rec);
    });

    let mismatches = [];
    if (matches) {
      // Pass 1: emulate the headless engine (Source Sans text) and diff against
      // the engine rects. This validates the JS layout engine on this very tree.
      layoutTree(root, viewport, measurer(headlessText));
      eachGui(root, (node) => {
        node.record.emu = rectOf(node);
      });
      verified = verified || { nodes: 0, max: 0, mean: 0, mismatches: [] };
      eachGui(root, (node) => {
        const rec = node.record;
        if (!rec.emu || !rec.abs || !rec.visible) return;
        const err = Math.max(...rec.emu.map((v, i) => Math.abs(v - rec.abs[i])));
        rec.err = err;
        verified.nodes++;
        verified.mean += err;
        verified.max = Math.max(verified.max, err);
        if (err > mismatchTolerance(rec)) mismatches.push(node);
      });
      verified.mismatches.push(...mismatches.map((n) => n.record));
    } else if (engine && opts.layout === 'engine') {
      warn(
        `engine rects are for ${root.abs[2]}x${root.abs[3]} but the viewport is ${viewport.w}x${viewport.h}; using the JS layout`,
      );
    }

    // Pass 2: the layout that is painted (real fonts).
    layoutTree(root, viewport, measurer(textEngine));
    eachGui(root, (node) => {
      node.record.js = rectOf(node);
    });
    if (matches && opts.layout === 'engine') {
      adoptEngineRects(root);
      layoutUsed = 'engine';
    } else if (matches && opts.layout !== 'js' && mismatches.length > 0) {
      // The JS engine got these nodes wrong (an unsupported feature): take the
      // engine's word for the children of their containers, keep JS elsewhere.
      const containers = [...new Set(mismatches.map((n) => n.parent).filter(Boolean))];
      const depth = (n) => (n.parent ? depth(n.parent) + 1 : 0);
      containers.sort((x, y) => depth(x) - depth(y));
      for (const c of containers) adoptEngineChildren(c);
      layoutUsed = 'mixed';
      warn(
        `${mismatches.length} node(s) under ${root.name} are laid out differently by the JS engine and the real engine; ` +
          `engine rects are used inside: ${containers.map((c) => nodePath(c)).join(', ')}`,
      );
    }
    if (isLayer(root) && root.props.ZIndexBehavior === 'Global' && !opts.zindex) {
      warn(`${root.name}: ZIndexBehavior is Global (the Instance.new default) — set Sibling for predictable layering`);
    }
  }
  if (verified && verified.nodes) verified.mean /= verified.nodes;

  const canvas = document.getElementById('out');
  const dpr = opts.scale;
  canvas.width = Math.round(viewport.w * dpr);
  canvas.height = Math.round(viewport.h * dpr);
  canvas.style.width = `${viewport.w}px`;
  canvas.style.height = `${viewport.h}px`;
  const g = canvas.getContext('2d');
  g.scale(dpr, dpr);

  // backdrop
  if (opts.bgImage) {
    const img = await loadImage(opts.bgImage);
    if (img) {
      const k = Math.max(viewport.w / img.naturalWidth, viewport.h / img.naturalHeight);
      const w = img.naturalWidth * k;
      const h = img.naturalHeight * k;
      g.drawImage(img, (viewport.w - w) / 2, (viewport.h - h) / 2, w, h);
    }
  } else if (opts.bg) {
    g.fillStyle = opts.bg;
    g.fillRect(0, 0, viewport.w, viewport.h);
  } else {
    const lg = g.createLinearGradient(0, 0, viewport.w, viewport.h);
    lg.addColorStop(0, '#5b7a8c');
    lg.addColorStop(1, '#2f3f55');
    g.fillStyle = lg;
    g.fillRect(0, 0, viewport.w, viewport.h);
    g.fillStyle = 'rgba(255,255,255,0.04)';
    for (let y = 0; y < viewport.h; y += 40) {
      for (let x = (y / 40) % 2 ? 40 : 0; x < viewport.w; x += 80) g.fillRect(x, y, 40, 40);
    }
  }

  const painter = createPainter({ images, textEngine, dpr, warn });
  for (const root of roots) painter.paintRoot(g, root, opts.zindex);

  if (opts.outline) {
    g.save();
    g.lineWidth = 1;
    const walk = (node) => {
      if (node.rect && isGuiObject(node) && node.props.Visible !== false) {
        g.strokeStyle = 'rgba(255,0,255,0.6)';
        g.strokeRect(node.rect.x + 0.5, node.rect.y + 0.5, node.rect.w - 1, node.rect.h - 1);
      }
      for (const child of node.gui) if (child.props.Visible !== false) walk(child);
    };
    for (const root of roots) walk(root);
    g.restore();
  }

  for (const root of roots) {
    eachGui(root, (node) => {
      if (node.textLayout) node.record.textLayout = node.textLayout;
      const border = node.props.BorderSizePixel || 0;
      if (border > 0 && (node.props.BackgroundTransparency ?? 0) < 1 && node.record.visible) {
        warn(`BorderSizePixel = ${border} on ${node.record.path} (Instance.new default is 1) — set it to 0`);
      }
    });
  }
  if (verified) {
    verified.mismatches = verified.mismatches.map((r) => ({ path: r.path, err: r.err, emu: r.emu, abs: r.abs }));
  }
  return { records, warnings: [...warnings], layoutUsed, verified };
};
window.__ready = true;
