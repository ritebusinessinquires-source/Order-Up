// Roblox UI layout semantics in plain JS (no DOM). Works in node (unit tests, with a
// stub text measurer) and in the browser (real text metrics).
//
// Input: a GuiDump tree (see src/dev/GuiDump.luau). `prepare()` classifies
// children, `layoutTree()` writes `node.rect = {x, y, w, h}` (unrotated, absolute px)
// and `node.cs` (cumulative UIScale) on every GuiObject.
//
// Semantics verified against the engine (Luau Execution, engine 0.749) are marked
// [engine]; the rest follow the documentation and are marked [docs].

export const HUGE = 1e17;
const EPS = 0.01;

const MODIFIER_SLOT = {
  UICorner: 'corner',
  UIPadding: 'padding',
  UIListLayout: 'list',
  UIGridLayout: 'grid',
  UIAspectRatioConstraint: 'aspect',
  UISizeConstraint: 'sizeC',
  UITextSizeConstraint: 'textSizeC',
  UIScale: 'scale',
  UIGradient: 'gradient',
  UIFlexItem: 'flexItem',
};

const TEXT_CLASSES = new Set(['TextLabel', 'TextButton', 'TextBox']);
const IMAGE_CLASSES = new Set(['ImageLabel', 'ImageButton']);
const LAYER_CLASSES = new Set(['ScreenGui', 'SurfaceGui', 'BillboardGui']);

export function toArray(x) {
  if (Array.isArray(x)) return x;
  if (x && typeof x === 'object') return Object.values(x);
  return [];
}

export function isGuiObject(node) {
  const p = node.props;
  return !!p && Array.isArray(p.Size) && p.Size.length === 4 && Array.isArray(p.AnchorPoint);
}
export const isText = (node) => TEXT_CLASSES.has(node.class);
export const isImage = (node) => IMAGE_CLASSES.has(node.class);
export const isLayer = (node) => LAYER_CLASSES.has(node.class);

// Accepts a node, {root: node}, {roots: [nodes]} or an array of nodes.
export function rootsOf(dump) {
  if (Array.isArray(dump)) return dump;
  if (dump && Array.isArray(dump.roots)) return dump.roots;
  if (dump && dump.root) return [dump.root];
  return [dump];
}

// Classify children into `gui` (GuiObjects, in child order) and `mods` (first
// modifier of each kind wins, as in the engine). Containers that are neither
// (Folders, scripts) are transparent: their GuiObjects are hoisted.
export function prepare(node, parent = null) {
  node.children = toArray(node.children);
  node.props = node.props || {};
  node.parent = parent;
  node.gui = [];
  node.mods = { strokes: [] };
  for (const child of node.children) {
    prepare(child, node);
    if (child.class === 'UIStroke') {
      if (child.props.Enabled !== false) node.mods.strokes.push(child);
    } else if (MODIFIER_SLOT[child.class]) {
      const slot = MODIFIER_SLOT[child.class];
      if (child.class === 'UIGradient' && child.props.Enabled === false) continue;
      if (!node.mods[slot]) node.mods[slot] = child;
    } else if (isGuiObject(child)) {
      node.gui.push(child);
    } else {
      for (const hoisted of child.gui) {
        hoisted.parent = node;
        node.gui.push(hoisted);
      }
    }
  }
  return node;
}

export function path(node) {
  const parts = [];
  for (let n = node; n; n = n.parent) parts.unshift(n.name);
  return parts.join('/');
}

const ownScale = (node) => (node.mods.scale ? Number(node.mods.scale.props.Scale ?? 1) : 1);
const visible = (node) => node.props.Visible !== false;
const udim = (u, ref, cs) => (u ? u[0] * ref + u[1] * cs : 0);

// Content box of `node` after UIPadding. Padding scale is relative to the node's
// own size on that axis [engine]; offsets follow UIScale [engine].
export function contentBox(node, rect, cs) {
  const pad = node.mods.padding?.props;
  if (!pad) return { x: rect.x, y: rect.y, w: rect.w, h: rect.h };
  const l = udim(pad.PaddingLeft, rect.w, cs);
  const r = udim(pad.PaddingRight, rect.w, cs);
  const t = udim(pad.PaddingTop, rect.h, cs);
  const b = udim(pad.PaddingBottom, rect.h, cs);
  return {
    x: rect.x + l,
    y: rect.y + t,
    w: Math.max(0, rect.w - l - r),
    h: Math.max(0, rect.h - t - b),
  };
}

function paddingTotal(node, rect, cs) {
  const pad = node.mods.padding?.props;
  if (!pad) return { w: 0, h: 0 };
  return {
    w: udim(pad.PaddingLeft, rect.w, cs) + udim(pad.PaddingRight, rect.w, cs),
    h: udim(pad.PaddingTop, rect.h, cs) + udim(pad.PaddingBottom, rect.h, cs),
  };
}

// UISizeConstraint then UIAspectRatioConstraint, both applied BEFORE the object's
// own UIScale [engine]. `s` is the ancestors' cumulative UIScale (limits are in
// offset units, so they scale with it [engine]).
//  - FitWithinMaxSize: largest size of the ratio inside the computed size [engine]
//  - ScaleWithParentSize: the dominant axis keeps its computed size, the other is
//    derived (it may exceed its own computed size), then the result is clamped to
//    the parent box [engine].
export function applyConstraints(node, w, h, pbox, s) {
  const sc = node.mods.sizeC?.props;
  if (sc) {
    const min = sc.MinSize || [0, 0];
    const max = sc.MaxSize || [HUGE, HUGE];
    const lim = (v, lo, hi) => Math.max(lo * s, Math.min(hi >= HUGE ? Infinity : hi * s, v));
    w = lim(w, min[0], max[0]);
    h = lim(h, min[1], max[1]);
  }
  const ar = node.mods.aspect?.props;
  if (ar && ar.AspectRatio > 0) {
    const r = ar.AspectRatio;
    if (ar.AspectType === 'ScaleWithParentSize') {
      if (ar.DominantAxis === 'Height') w = h * r;
      else h = w / r;
      if (pbox && w > pbox.w + EPS) {
        w = pbox.w;
        h = w / r;
      }
      if (pbox && h > pbox.h + EPS) {
        h = pbox.h;
        w = h * r;
      }
    } else if (h > 0 && w / h > r) {
      w = h * r;
    } else {
      h = w / r;
    }
  }
  return { w, h };
}

// Size from the Size UDim2 + SizeConstraint, constraints, then the object's own
// UIScale [engine: a UIScale multiplies the object's own final size, including
// the Scale part, and every descendant offset].
export function naturalSize(node, pbox, s) {
  const [xs, xo, ys, yo] = node.props.Size;
  const sc = node.props.SizeConstraint;
  const refW = sc === 'RelativeYY' ? pbox.h : pbox.w;
  const refH = sc === 'RelativeXX' ? pbox.w : pbox.h;
  const own = ownScale(node);
  const c = applyConstraints(node, xs * refW + xo * s, ys * refH + yo * s, pbox, s);
  return { w: c.w * own, h: c.h * own };
}

// Size of a child whose slot (grid cell) is dictated by the parent layout.
function slotSize(node, slotW, slotH, pbox, s) {
  const own = ownScale(node);
  const c = applyConstraints(node, slotW, slotH, pbox, s);
  return { w: c.w * own, h: c.h * own };
}

function sortKids(kids, sortOrder) {
  const indexed = kids.map((k, i) => ({ k, i }));
  if (sortOrder === 'LayoutOrder') {
    indexed.sort((a, b) => (a.k.props.LayoutOrder ?? 0) - (b.k.props.LayoutOrder ?? 0) || a.i - b.i);
  } else if (sortOrder === 'Name') {
    indexed.sort((a, b) => (a.k.name < b.k.name ? -1 : a.k.name > b.k.name ? 1 : a.i - b.i));
  }
  return indexed.map((e) => e.k);
}

const alignFactor = (name) =>
  name === 'Center' ? 0.5 : name === 'Right' || name === 'Bottom' ? 1 : 0;

// ctx: { measureText(node, maxWidth, maxHeight, cs) -> {w, h} }
export function layoutTree(root, viewport, ctx) {
  const box = { x: 0, y: 0, w: viewport.w, h: viewport.h };
  if (isGuiObject(root)) {
    layoutGui(root, box, 1, null, ctx);
  } else {
    root.rect = box;
    root.cs = 1;
    for (const child of root.gui) layoutGui(child, box, 1, null, ctx);
  }
  return finalizeRects(root);
}

// forced: placement decided by a parent layout: {x, y, w?, h?}.
function layoutGui(node, pbox, s, forced, ctx) {
  const p = node.props;
  const own = ownScale(node);
  const cs = s * own;
  node.cs = cs;
  node.pbox = pbox;

  let { w, h } = naturalSize(node, pbox, s);
  if (forced && forced.w !== undefined) w = forced.w;
  if (forced && forced.h !== undefined) h = forced.h;

  const auto = p.AutomaticSize;
  const autoX = (auto === 'X' || auto === 'XY') && !(forced && forced.w !== undefined);
  const autoY = (auto === 'Y' || auto === 'XY') && !(forced && forced.h !== undefined);
  if (autoX || autoY) {
    // The Size-derived value is the minimum; content can only grow it [engine].
    const probe = { x: 0, y: 0, w, h };
    const pad = paddingTotal(node, probe, cs);
    const maxSize = node.mods.sizeC?.props?.MaxSize;
    const capW = maxSize && maxSize[0] < HUGE ? maxSize[0] * s * own : Infinity;
    let needW = 0;
    let needH = 0;
    if (isText(node) && ctx?.measureText) {
      const maxW = autoX ? capW - pad.w : Math.max(0, w - pad.w);
      const tb = ctx.measureText(node, maxW, Infinity, cs);
      needW = tb.w;
      needH = tb.h;
    }
    const extent = layoutChildren(node, probe, cs, ctx);
    needW = Math.max(needW, extent.w) + pad.w;
    needH = Math.max(needH, extent.h) + pad.h;
    if (autoX) w = Math.max(w, needW);
    if (autoY) h = Math.max(h, needH);
    const c = applyConstraints(node, w / own, h / own, pbox, s);
    w = c.w * own;
    h = c.h * own;
  }

  let x;
  let y;
  if (forced) {
    x = forced.x;
    y = forced.y;
  } else {
    const [pxs, pxo, pys, pyo] = p.Position || [0, 0, 0, 0];
    const [ax, ay] = p.AnchorPoint || [0, 0];
    x = pbox.x + pxs * pbox.w + pxo * s - ax * w;
    y = pbox.y + pys * pbox.h + pyo * s - ay * h;
  }
  node.rect = { x, y, w, h };
  node.extent = layoutChildren(node, node.rect, cs, ctx);
  return node.rect;
}

// Lays out the GuiObject children of `node`; returns the extent of the content
// relative to the content box origin (used by AutomaticSize).
function layoutChildren(node, rect, cs, ctx) {
  if (node.class === 'ScrollingFrame') return layoutScrolling(node, rect, cs, ctx);
  return layoutContent(node, contentBox(node, rect, cs), cs, ctx);
}

function layoutContent(node, content, cs, ctx) {
  node.content = content;
  if (node.mods.list) return layoutList(node, content, cs, ctx);
  if (node.mods.grid) return layoutGrid(node, content, cs, ctx);
  let w = 0;
  let h = 0;
  for (const child of node.gui) {
    const r = layoutGui(child, content, cs, null, ctx);
    if (!visible(child)) continue;
    w = Math.max(w, r.x + r.w - content.x);
    h = Math.max(h, r.y + r.h - content.y);
  }
  return { w, h };
}

// Canvas geometry of a ScrollingFrame: { w, h, x, y, winW, winH } where (x, y)
// is the clamped CanvasPosition and win* the window left over by the scrollbars.
function canvasState(node, rect, cs, canvasW, canvasH) {
  const p = node.props;
  const thick = Math.max(0, (p.ScrollBarThickness ?? 12) * cs);
  const dir = p.ScrollingDirection || 'XY';
  const barY = dir !== 'X' && canvasH > rect.h + EPS;
  const barX = dir !== 'Y' && canvasW > rect.w + EPS;
  const winW = rect.w - (barY ? thick : 0);
  const winH = rect.h - (barX ? thick : 0);
  const pos = p.CanvasPosition || [0, 0];
  return {
    w: canvasW,
    h: canvasH,
    x: Math.max(0, Math.min(pos[0], canvasW - winW)),
    y: Math.max(0, Math.min(pos[1], canvasH - winH)),
    winW,
    winH,
  };
}

// ScrollingFrame [engine]: children are laid out against the canvas (minus
// UIPadding) and shifted by the CanvasPosition. CanvasSize scale is relative to
// the ScrollingFrame's PARENT size, not its own. Scrollbars do not shrink the
// canvas. AutomaticCanvasSize grows the canvas to content + padding; scale-sized
// children still resolve against the CanvasSize-derived canvas.
function layoutScrolling(node, rect, cs, ctx) {
  const p = node.props;
  const inner = contentBox(node, rect, cs);
  const padW = rect.w - inner.w;
  const padH = rect.h - inner.h;
  const ref = node.pbox || rect;
  const cv = p.CanvasSize || [0, 0, 0, 0];
  const cw = Math.max(rect.w, cv[0] * ref.w + cv[1] * cs);
  const ch = Math.max(rect.h, cv[2] * ref.h + cv[3] * cs);
  const place = (canvasW, canvasH) => {
    node.canvas = canvasState(node, rect, cs, canvasW, canvasH);
    return layoutContent(
      node,
      { x: inner.x - node.canvas.x, y: inner.y - node.canvas.y, w: Math.max(0, cw - padW), h: Math.max(0, ch - padH) },
      cs,
      ctx,
    );
  };
  let extent = place(cw, ch);
  const auto = p.AutomaticCanvasSize;
  if (auto === 'X' || auto === 'Y' || auto === 'XY') {
    const needW = auto !== 'Y' ? Math.max(cw, extent.w + padW) : cw;
    const needH = auto !== 'X' ? Math.max(ch, extent.h + padH) : ch;
    if (needW > cw + EPS || needH > ch + EPS) extent = place(needW, needH);
  }
  return extent;
}

function flexOf(kid, layoutFlex) {
  const fi = kid.mods.flexItem?.props;
  if (fi) {
    switch (fi.FlexMode) {
      case 'Grow':
        return { grow: 1, shrink: 0 };
      case 'Shrink':
        return { grow: 0, shrink: 1 };
      case 'Fill':
        return { grow: 1, shrink: 1 };
      case 'Custom':
        return { grow: fi.GrowRatio ?? 0, shrink: fi.ShrinkRatio ?? 0 };
      default:
        return { grow: 0, shrink: 0 };
    }
  }
  return layoutFlex === 'Fill' ? { grow: 1, shrink: 1 } : { grow: 0, shrink: 0 };
}

// UIListLayout [engine: padding scale relative to the content box on the fill
// axis; Position/AnchorPoint of children ignored; wrap lines are separated by the
// same Padding; UIFlexItem Fill takes the remaining main-axis space].
function layoutList(node, content, cs, ctx) {
  const L = node.mods.list.props;
  const horizontal = L.FillDirection === 'Horizontal';
  const kids = sortKids(node.gui.filter(visible), L.SortOrder);
  for (const hidden of node.gui) if (!visible(hidden)) layoutGui(hidden, content, cs, null, ctx);

  const mainAvail = horizontal ? content.w : content.h;
  const crossAvail = horizontal ? content.h : content.w;
  const pad = udim(L.Padding, mainAvail, cs);
  const mainFlex = (horizontal ? L.HorizontalFlex : L.VerticalFlex) || 'None';
  const crossFlex = (horizontal ? L.VerticalFlex : L.HorizontalFlex) || 'None';
  const mainAlign = alignFactor(horizontal ? L.HorizontalAlignment : L.VerticalAlignment);
  const crossAlign = alignFactor(horizontal ? L.VerticalAlignment : L.HorizontalAlignment);

  // Measure pass.
  const items = kids.map((kid) => {
    const r = layoutGui(kid, content, cs, { x: 0, y: 0 }, ctx);
    return {
      kid,
      main: horizontal ? r.w : r.h,
      cross: horizontal ? r.h : r.w,
      ...flexOf(kid, mainFlex),
    };
  });

  // Break into lines.
  const lines = [];
  let line = [];
  let used = 0;
  for (const item of items) {
    const next = line.length ? used + pad + item.main : item.main;
    if (L.Wraps && line.length && next > mainAvail + EPS) {
      lines.push(line);
      line = [item];
      used = item.main;
    } else {
      line.push(item);
      used = next;
    }
  }
  if (line.length) lines.push(line);

  // Resolve flex on the main axis per line.
  let contentMain = 0;
  for (const ln of lines) {
    let total = ln.reduce((sum, it) => sum + it.main, 0) + pad * (ln.length - 1);
    const free = mainAvail - total;
    const grow = ln.reduce((sum, it) => sum + it.grow, 0);
    const shrink = ln.reduce((sum, it) => sum + it.shrink * it.main, 0);
    if (free > EPS && grow > 0) {
      for (const it of ln) it.main += (free * it.grow) / grow;
      total = mainAvail;
    } else if (free < -EPS && shrink > 0) {
      for (const it of ln) it.main = Math.max(0, it.main + (free * it.shrink * it.main) / shrink);
      total = mainAvail;
    }
    ln.total = total;
    ln.cross = ln.reduce((m, it) => Math.max(m, it.cross), 0);
    contentMain = Math.max(contentMain, total);
  }
  const contentCross =
    lines.reduce((sum, ln) => sum + ln.cross, 0) + pad * Math.max(0, lines.length - 1);

  // Place.
  const single = lines.length <= 1;
  let crossCursor = single ? 0 : (crossAvail - contentCross) * crossAlign;
  for (const ln of lines) {
    const free = Math.max(0, mainAvail - ln.total);
    let gap = pad;
    let cursor = free * mainAlign;
    // Space* modes spread ALL the free space, Padding included [engine].
    const loose = mainAvail - ln.reduce((sum, it) => sum + it.main, 0);
    if (free > EPS && ln.length > 0) {
      if (mainFlex === 'SpaceBetween' && ln.length > 1) {
        gap = loose / (ln.length - 1);
        cursor = 0;
      } else if (mainFlex === 'SpaceAround') {
        gap = loose / ln.length;
        cursor = gap / 2;
      } else if (mainFlex === 'SpaceEvenly') {
        gap = loose / (ln.length + 1);
        cursor = gap;
      }
    }
    const lineCross = single ? crossAvail : ln.cross;
    for (const it of ln) {
      const itemAlign = it.kid.mods.flexItem?.props?.ItemLineAlignment;
      const listAlign = L.ItemLineAlignment;
      let align = crossAlign;
      let stretch = crossFlex === 'Fill';
      const pick = itemAlign && itemAlign !== 'Automatic' ? itemAlign : listAlign;
      if (pick === 'Start') align = 0;
      else if (pick === 'Center') align = 0.5;
      else if (pick === 'End') align = 1;
      else if (pick === 'Stretch') stretch = true;
      const cross = stretch ? lineCross : it.cross;
      const crossPos = crossCursor + (lineCross - cross) * align;
      const forced = horizontal
        ? { x: content.x + cursor, y: content.y + crossPos, w: it.main, h: cross }
        : { x: content.x + crossPos, y: content.y + cursor, w: cross, h: it.main };
      layoutGui(it.kid, content, cs, forced, ctx);
      cursor += it.main + gap;
    }
    crossCursor += ln.cross + pad;
  }

  const size = horizontal ? { w: contentMain, h: contentCross } : { w: contentCross, h: contentMain };
  node.mods.list.contentSize = size;
  return size;
}

// UIGridLayout [engine: cell size/padding relative to the content box; cells per
// line = floor((avail + pad) / (cell + pad)) with a small tolerance].
function layoutGrid(node, content, cs, ctx) {
  const G = node.mods.grid.props;
  const kids = sortKids(node.gui.filter(visible), G.SortOrder);
  for (const hidden of node.gui) if (!visible(hidden)) layoutGui(hidden, content, cs, null, ctx);

  const cell = G.CellSize || [0, 100, 0, 100];
  const cpad = G.CellPadding || [0, 5, 0, 5];
  const cellW = cell[0] * content.w + cell[1] * cs;
  const cellH = cell[2] * content.h + cell[3] * cs;
  const padX = cpad[0] * content.w + cpad[1] * cs;
  const padY = cpad[2] * content.h + cpad[3] * cs;
  const horizontal = G.FillDirection !== 'Vertical';
  const n = kids.length;

  const fit = horizontal
    ? Math.floor((content.w + padX + EPS) / Math.max(EPS, cellW + padX))
    : Math.floor((content.h + padY + EPS) / Math.max(EPS, cellH + padY));
  let perLine = Math.max(1, fit);
  const maxCells = G.FillDirectionMaxCells || 0;
  if (maxCells > 0) perLine = Math.min(perLine, maxCells);
  const lineCount = Math.ceil(n / perLine);
  const cols = horizontal ? Math.min(n, perLine) : lineCount;
  const rows = horizontal ? lineCount : Math.min(n, perLine);
  const blockW = cols > 0 ? cols * cellW + (cols - 1) * padX : 0;
  const blockH = rows > 0 ? rows * cellH + (rows - 1) * padY : 0;
  const ox = content.x + (content.w - blockW) * alignFactor(G.HorizontalAlignment);
  const oy = content.y + (content.h - blockH) * alignFactor(G.VerticalAlignment);
  const corner = G.StartCorner || 'TopLeft';
  const fromRight = corner.endsWith('Right');
  const fromBottom = corner.startsWith('Bottom');

  kids.forEach((kid, i) => {
    const lineIndex = Math.floor(i / perLine);
    const inLine = i % perLine;
    let col = horizontal ? inLine : lineIndex;
    let row = horizontal ? lineIndex : inLine;
    if (fromRight) col = cols - 1 - col;
    if (fromBottom) row = rows - 1 - row;
    // Constraints and the child's own UIScale apply inside the cell; the result
    // is centred in the cell [engine].
    const fit = slotSize(kid, cellW, cellH, content, cs);
    layoutGui(
      kid,
      content,
      cs,
      {
        x: ox + col * (cellW + padX) + (cellW - fit.w) / 2,
        y: oy + row * (cellH + padY) + (cellH - fit.h) / 2,
        w: fit.w,
        h: fit.h,
      },
      ctx,
    );
  });

  const size = { w: blockW, h: blockH };
  node.mods.grid.contentSize = size;
  return size;
}

// Convert the unrotated layout rects into what the engine reports as
// AbsolutePosition: a descendant of a rotated object keeps its size but its
// CENTRE is rotated about the ancestor's centre, and AbsoluteRotation accumulates
// [engine]. Painting then only needs "rotate by absRot about the own centre".
export function finalizeRects(root) {
  const walk = (node, info) => {
    let next = info;
    const r = node.rect;
    if (r && isGuiObject(node)) {
      const cx = r.x + r.w / 2;
      const cy = r.y + r.h / 2;
      const a = (info.rot * Math.PI) / 180;
      const dx = cx - info.cx;
      const dy = cy - info.cy;
      const tcx = info.tcx + dx * Math.cos(a) - dy * Math.sin(a);
      const tcy = info.tcy + dx * Math.sin(a) + dy * Math.cos(a);
      node.layoutRect = r;
      node.rect = { x: tcx - r.w / 2, y: tcy - r.h / 2, w: r.w, h: r.h };
      node.absRot = info.rot + (node.props.Rotation || 0);
      next = { cx, cy, tcx, tcy, rot: node.absRot };
    } else {
      node.absRot = 0;
    }
    for (const child of node.gui) walk(child, next);
  };
  walk(root, { cx: 0, cy: 0, tcx: 0, tcy: 0, rot: 0 });
  return root;
}

// Use the engine-computed rects stored in the dump instead of the JS layout, for
// `start` and everything below it. `offset` shifts them (used when only a
// subtree is adopted and its container sits somewhere else in the JS layout).
export function adoptEngineRects(start, offset = { x: 0, y: 0 }) {
  const walk = (node, s) => {
    const cs = s * (node.mods ? ownScale(node) : 1);
    node.cs = cs;
    if (Array.isArray(node.abs)) {
      node.rect = { x: node.abs[0] + offset.x, y: node.abs[1] + offset.y, w: node.abs[2], h: node.abs[3] };
      node.absRot = node.abs[4] || 0;
    } else if (node.parent?.rect) {
      node.rect = { ...node.parent.rect };
      node.absRot = node.parent.absRot || 0;
    }
    if (node.class === 'ScrollingFrame' && node.rect) {
      // Canvas size: prefer what the engine reported, else derive it.
      const acs = node.props.AbsoluteCanvasSize;
      const cv = node.props.CanvasSize || [0, 0, 0, 0];
      const ref = node.parent?.rect || node.rect;
      const cw = acs ? acs[0] : Math.max(node.rect.w, cv[0] * ref.w + cv[1] * cs);
      const ch = acs ? acs[1] : Math.max(node.rect.h, cv[2] * ref.h + cv[3] * cs);
      node.canvas = canvasState(node, node.rect, cs, cw, ch);
    }
    for (const child of node.gui) walk(child, cs);
  };
  walk(start, start.parent?.cs ?? 1);
  return start;
}

// Replace the JS layout of the children of `container` with the engine's,
// keeping the container where the JS layout put it.
export function adoptEngineChildren(container) {
  const offset =
    Array.isArray(container.abs) && container.rect
      ? { x: container.rect.x - container.abs[0], y: container.rect.y - container.abs[1] }
      : { x: 0, y: 0 };
  for (const child of container.gui) adoptEngineRects(child, offset);
}

export function hasEngineRects(root) {
  return Array.isArray(root.abs) && root.abs[2] > 0 && root.abs[3] > 0;
}

// Flatten to {path: [x, y, w, h]} for comparisons and debugging.
export function collectRects(root, key = 'rect') {
  const out = {};
  const walk = (node, prefix) => {
    const here = prefix ? `${prefix}/${node.name}` : node.name;
    const value = key === 'abs' ? node.abs : node.rect && [node.rect.x, node.rect.y, node.rect.w, node.rect.h];
    if (value && (isGuiObject(node) || isLayer(node))) {
      let id = here;
      for (let i = 2; out[id]; i++) id = `${here}#${i}`;
      out[id] = value.slice(0, 4);
    }
    for (const child of node.gui) walk(child, here);
  };
  walk(root, '');
  return out;
}
