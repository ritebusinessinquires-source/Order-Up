// node --test   (run from tools/preview/gui)
//
// Unit checks for the layout engine (no browser needed) plus a regression against
// rects computed by the real Roblox engine (fixtures/*_engine_dump.json).
import test from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';
import { prepare, layoutTree, isGuiObject, path } from './layout.mjs';
import { makeTextEngine, parseRich } from './text.mjs';

const here = dirname(fileURLToPath(import.meta.url));

const gui = (cls, name, props = {}, children = []) => ({
  class: cls,
  name,
  props: { Size: [0, 100, 0, 100], Position: [0, 0, 0, 0], AnchorPoint: [0, 0], ...props },
  children,
});
const frame = (name, props, children) => gui('Frame', name, props, children);
const mod = (cls, props = {}) => ({ class: cls, name: cls, props, children: [] });
const screen = (children, w = 800, h = 600) => {
  const root = prepare({ class: 'ScreenGui', name: 'Gui', props: {}, children });
  layoutTree(root, { w, h }, {});
  return root;
};
const find = (node, name) => {
  if (node.name === name) return node;
  for (const child of node.children) {
    const hit = find(child, name);
    if (hit) return hit;
  }
  return null;
};
const rect = (root, name) => {
  const r = find(root, name).rect;
  return [r.x, r.y, r.w, r.h];
};
const near = (actual, expected, eps = 0.01) => {
  assert.equal(actual.length, expected.length);
  actual.forEach((v, i) => assert.ok(Math.abs(v - expected[i]) <= eps, `[${actual}] != [${expected}]`));
};

test('UDim2 size/position and AnchorPoint', () => {
  const root = screen([
    frame('A', { Size: [0.5, -10, 0.25, 20], Position: [0.5, 0, 0.5, 0], AnchorPoint: [0.5, 0.5] }, [
      frame('B', { Size: [1, 0, 0, 10], Position: [0, 0, 1, 0], AnchorPoint: [0, 1] }),
    ]),
  ]);
  near(rect(root, 'A'), [205, 215, 390, 170]);
  near(rect(root, 'B'), [205, 375, 390, 10]);
});

test('UIPadding: scale is relative to the own size, children use the padded box', () => {
  const root = screen([
    frame('P', { Size: [0, 200, 0, 100] }, [
      mod('UIPadding', { PaddingLeft: [0.1, 0], PaddingRight: [0, 10], PaddingTop: [0, 5], PaddingBottom: [0.1, 0] }),
      frame('Fill', { Size: [1, 0, 1, 0] }),
    ]),
  ]);
  near(rect(root, 'Fill'), [20, 5, 170, 85]);
});

test('SizeConstraint RelativeXX / RelativeYY', () => {
  const root = screen([
    frame('P', { Size: [0, 200, 0, 100] }, [
      frame('XX', { Size: [0.25, 0, 0.25, 0], SizeConstraint: 'RelativeXX' }),
      frame('YY', { Size: [0.5, 0, 0.5, 0], SizeConstraint: 'RelativeYY' }),
    ]),
  ]);
  near(rect(root, 'XX'), [0, 0, 50, 50]);
  near(rect(root, 'YY'), [0, 0, 50, 50]);
});

test('UIListLayout: order, padding, alignment, hidden children', () => {
  const root = screen([
    frame('L', { Size: [0, 200, 0, 300] }, [
      mod('UIListLayout', { FillDirection: 'Vertical', SortOrder: 'LayoutOrder', Padding: [0, 10], HorizontalAlignment: 'Center', VerticalAlignment: 'Top' }),
      frame('c', { Size: [0, 50, 0, 30], LayoutOrder: 3 }),
      frame('a', { Size: [0, 100, 0, 20], LayoutOrder: 1, Position: [0, 999, 0, 999], AnchorPoint: [1, 1] }),
      frame('hidden', { Size: [0, 100, 0, 500], LayoutOrder: 2, Visible: false }),
      frame('b', { Size: [1, 0, 0, 40], LayoutOrder: 2 }),
    ]),
  ]);
  near(rect(root, 'a'), [50, 0, 100, 20]); // Position/AnchorPoint ignored
  near(rect(root, 'b'), [0, 30, 200, 40]);
  near(rect(root, 'c'), [75, 80, 50, 30]);
});

test('UIListLayout: SortOrder Name and bottom/right alignment', () => {
  const root = screen([
    frame('L', { Size: [0, 300, 0, 100] }, [
      mod('UIListLayout', { FillDirection: 'Horizontal', SortOrder: 'Name', Padding: [0, 5], HorizontalAlignment: 'Right', VerticalAlignment: 'Bottom' }),
      frame('b', { Size: [0, 40, 0, 40] }),
      frame('a', { Size: [0, 60, 0, 20] }),
    ]),
  ]);
  near(rect(root, 'a'), [195, 80, 60, 20]);
  near(rect(root, 'b'), [260, 60, 40, 40]);
});

test('UIListLayout: flex fill and UIFlexItem', () => {
  const root = screen([
    frame('Fill', { Size: [0, 300, 0, 40] }, [
      mod('UIListLayout', { FillDirection: 'Horizontal', SortOrder: 'LayoutOrder', Padding: [0, 10], HorizontalFlex: 'Fill' }),
      frame('f1', { Size: [0, 50, 1, 0], LayoutOrder: 1 }),
      frame('f2', { Size: [0, 50, 1, 0], LayoutOrder: 2 }),
    ]),
    frame('Item', { Size: [0, 300, 0, 40], Position: [0, 0, 0, 100] }, [
      mod('UIListLayout', { FillDirection: 'Horizontal', SortOrder: 'LayoutOrder', Padding: [0, 10] }),
      frame('fixed', { Size: [0, 50, 1, 0], LayoutOrder: 1 }),
      frame('grow', { Size: [0, 10, 1, 0], LayoutOrder: 2 }, [mod('UIFlexItem', { FlexMode: 'Fill' })]),
      frame('tail', { Size: [0, 40, 1, 0], LayoutOrder: 3 }),
    ]),
    frame('Between', { Size: [0, 300, 0, 40], Position: [0, 0, 0, 200] }, [
      mod('UIListLayout', { FillDirection: 'Horizontal', SortOrder: 'LayoutOrder', Padding: [0, 10], HorizontalFlex: 'SpaceBetween' }),
      frame('s1', { Size: [0, 50, 1, 0], LayoutOrder: 1 }),
      frame('s2', { Size: [0, 50, 1, 0], LayoutOrder: 2 }),
      frame('s3', { Size: [0, 50, 1, 0], LayoutOrder: 3 }),
    ]),
  ]);
  near(rect(root, 'f1'), [0, 0, 145, 40]);
  near(rect(root, 'f2'), [155, 0, 145, 40]);
  near(rect(root, 'grow'), [60, 100, 190, 40]);
  near(rect(root, 'tail'), [260, 100, 40, 40]);
  near(rect(root, 's2'), [125, 200, 50, 40]); // all free space distributed, Padding ignored
  near(rect(root, 's3'), [250, 200, 50, 40]);
});

test('UIGridLayout: cells per row, padding, start corner', () => {
  const kids = (n) => Array.from({ length: n }, (_, i) => frame(`g${i + 1}`, { LayoutOrder: i + 1 }));
  const root = screen([
    frame('G', { Size: [0, 200, 0, 200] }, [
      mod('UIGridLayout', { CellSize: [0, 60, 0, 40], CellPadding: [0, 10, 0, 5], SortOrder: 'LayoutOrder', FillDirection: 'Horizontal' }),
      ...kids(4),
    ]),
  ]);
  near(rect(root, 'g1'), [0, 0, 60, 40]);
  near(rect(root, 'g2'), [70, 0, 60, 40]);
  near(rect(root, 'g3'), [140, 0, 60, 40]); // floor((200 + 10) / 70) = 3 per row
  near(rect(root, 'g4'), [0, 45, 60, 40]);
});

test('UIAspectRatioConstraint', () => {
  const root = screen([
    frame('Fit', { Size: [0, 200, 0, 100] }, [mod('UIAspectRatioConstraint', { AspectRatio: 1, AspectType: 'FitWithinMaxSize', DominantAxis: 'Width' })]),
    frame('Wide', { Size: [0, 100, 0, 100], Position: [0, 300, 0, 0] }, [mod('UIAspectRatioConstraint', { AspectRatio: 2 })]),
    frame('Dom', { Size: [0, 100, 0, 30], Position: [0, 0, 0, 300] }, [
      mod('UIAspectRatioConstraint', { AspectRatio: 2, AspectType: 'ScaleWithParentSize', DominantAxis: 'Width' }),
    ]),
    frame('Anchored', { Size: [0, 200, 0, 100], Position: [1, 0, 1, 0], AnchorPoint: [1, 1] }, [mod('UIAspectRatioConstraint', { AspectRatio: 1 })]),
  ]);
  near(rect(root, 'Fit'), [0, 0, 100, 100]);
  near(rect(root, 'Wide'), [300, 0, 100, 50]);
  near(rect(root, 'Dom'), [0, 300, 100, 50]); // width kept, height derived
  near(rect(root, 'Anchored'), [700, 500, 100, 100]); // anchor uses the constrained size
});

test('UISizeConstraint clamps, then UIScale multiplies', () => {
  const root = screen([
    frame('Clamped', { Size: [1, 0, 0, 10] }, [mod('UISizeConstraint', { MinSize: [0, 40], MaxSize: [300, 1e18] })]),
    frame('Scaled', { Size: [0, 100, 0, 50], Position: [0, 10, 0, 100] }, [
      mod('UIScale', { Scale: 2 }),
      mod('UIPadding', { PaddingLeft: [0, 5], PaddingTop: [0, 5], PaddingRight: [0, 0], PaddingBottom: [0, 0] }),
      frame('Kid', { Size: [0.5, 10, 0, 10], Position: [0, 10, 0, 0] }),
    ]),
  ]);
  near(rect(root, 'Clamped'), [0, 0, 300, 40]);
  near(rect(root, 'Scaled'), [10, 100, 200, 100]); // own position is not scaled
  near(rect(root, 'Kid'), [40, 110, 115, 20]); // offsets and padding are
});

test('AutomaticSize hugs children plus padding; Size is the minimum', () => {
  const root = screen([
    frame('Hug', { Size: [0, 0, 0, 0], AutomaticSize: 'XY', Position: [0, 100, 0, 100], AnchorPoint: [1, 0] }, [
      mod('UIPadding', { PaddingLeft: [0, 6], PaddingRight: [0, 6], PaddingTop: [0, 4], PaddingBottom: [0, 4] }),
      mod('UIListLayout', { FillDirection: 'Horizontal', SortOrder: 'LayoutOrder', Padding: [0, 5] }),
      frame('k1', { Size: [0, 30, 0, 20], LayoutOrder: 1 }),
      frame('k2', { Size: [0, 40, 0, 30], LayoutOrder: 2 }),
    ]),
    frame('Min', { Size: [0, 70, 0, 40], AutomaticSize: 'XY', Position: [0, 0, 0, 300] }, [frame('tiny', { Size: [0, 10, 0, 10] })]),
  ]);
  near(rect(root, 'Hug'), [13, 100, 87, 38]); // anchored with the grown size
  near(rect(root, 'k2'), [54, 104, 40, 30]);
  near(rect(root, 'Min'), [0, 300, 70, 40]);
});

test('AutomaticSize text uses the text measurer', () => {
  const root = prepare({
    class: 'ScreenGui',
    name: 'Gui',
    props: {},
    children: [
      gui('TextLabel', 'Chip', { Size: [0, 0, 0, 24], AutomaticSize: 'X', Text: 'hello', TextSize: 16 }, [
        mod('UIPadding', { PaddingLeft: [0, 8], PaddingRight: [0, 8], PaddingTop: [0, 0], PaddingBottom: [0, 0] }),
      ]),
    ],
  });
  layoutTree(root, { w: 800, h: 600 }, { measureText: () => ({ w: 41, h: 16 }) });
  near(rect(root, 'Chip'), [0, 0, 57, 24]);
});

test('ScrollingFrame: canvas, CanvasPosition, AutomaticCanvasSize', () => {
  const rows = Array.from({ length: 6 }, (_, i) => frame(`row${i + 1}`, { Size: [1, 0, 0, 30], LayoutOrder: i + 1 }));
  const root = screen([
    frame('Holder', { Size: [0, 400, 0, 200] }, [
      gui('ScrollingFrame', 'Explicit', { Size: [0, 140, 0, 100], CanvasSize: [0, 300, 0, 260], CanvasPosition: [50, 80], ScrollBarThickness: 6 }, [
        frame('Half', { Size: [0.5, 0, 0.25, 0], Position: [0.5, 0, 0.5, 0] }),
      ]),
      gui('ScrollingFrame', 'ByParent', { Size: [0, 100, 0, 100], Position: [0, 150, 0, 0], CanvasSize: [0, 0, 2, 0] }, [
        frame('Full', { Size: [1, 0, 1, 0] }),
      ]),
      gui('ScrollingFrame', 'Auto', { Size: [0, 140, 0, 100], Position: [0, 260, 0, 0], CanvasSize: [0, 0, 0, 0], AutomaticCanvasSize: 'Y', CanvasPosition: [0, 40], ScrollBarThickness: 8 }, [
        mod('UIPadding', { PaddingLeft: [0, 6], PaddingRight: [0, 6], PaddingTop: [0, 6], PaddingBottom: [0, 6] }),
        mod('UIListLayout', { SortOrder: 'LayoutOrder', Padding: [0, 4] }),
        ...rows,
      ]),
    ]),
  ]);
  near(rect(root, 'Half'), [100, 50, 150, 65]); // scale relative to the canvas, shifted by CanvasPosition
  near(rect(root, 'Full'), [150, 0, 100, 400]); // CanvasSize scale is relative to the PARENT of the ScrollingFrame
  near(rect(root, 'row1'), [266, -34, 128, 30]);
  const auto = find(root, 'Auto').canvas;
  near([auto.w, auto.h, auto.winW, auto.winH], [140, 212, 132, 100]);
});

test('Rotation: descendants report their rotated centre (AbsolutePosition semantics)', () => {
  const root = screen([frame('R', { Rotation: 90 }, [frame('Kid', { Size: [0, 20, 0, 10] })])]);
  near(rect(root, 'R'), [0, 0, 100, 100]);
  near(rect(root, 'Kid'), [85, 5, 20, 10]);
  assert.equal(find(root, 'Kid').absRot, 90);
});

test('Folders are transparent to layout', () => {
  const root = screen([
    frame('P', { Size: [0, 200, 0, 100], Position: [0, 10, 0, 10] }, [
      { class: 'Folder', name: 'Folder', props: [], children: [frame('In', { Size: [0.5, 0, 0.5, 0] })] },
    ]),
  ]);
  near(rect(root, 'In'), [10, 10, 100, 50]);
});

// ---- text engine (fake metrics: every glyph is half an em wide) -------------

const fakeText = () =>
  makeTextEngine({
    measure: (text, font) => {
      const px = Number(font.match(/(\d+(?:\.\d+)?)px/)[1]);
      return [...text].length * px * 0.5;
    },
    metrics: () => ({ asc: 80, desc: 20 }), // em = TextSize, no calibration entry
  });
const label = (props) => prepare(gui('TextLabel', 'T', { FontFace: { family: 'rbxasset://fonts/families/Nope.json', weightValue: 400, style: 'Normal' }, ...props }));
const K = 0.33; // default per-glyph hinting allowance

test('text: single line bounds', () => {
  const res = fakeText().layout(label({ Text: 'abcd', TextSize: 20 }), 1000, 1000, 1);
  near([res.w, res.h], [4 * 10 + 4 * K, 20]);
});

test('text: wrapping and LineHeight', () => {
  const engine = fakeText();
  const res = engine.layout(label({ Text: 'aaaa bbbb cccc', TextSize: 20, TextWrapped: true, LineHeight: 1.5 }), 100, 1000, 1);
  assert.deepEqual(res.lines.map((l) => l.segs.map((s) => s.text).join('')), ['aaaa bbbb', 'cccc']);
  near([res.h], [20 * (1 + 1 * 1.5)]); // TextBounds.Y = size * (1 + (n - 1) * LineHeight)
});

test('text: TextScaled picks the largest integer size that fits, capped at 100', () => {
  const engine = fakeText();
  assert.equal(engine.layout(label({ Text: 'abcd', TextScaled: true }), 100, 60, 1).size, 49); // 4 * (0.5 * 49 + K) <= 100 < 4 * (0.5 * 50 + K)
  assert.equal(engine.layout(label({ Text: 'a', TextScaled: true }), 1000, 1000, 1).size, 100);
  const two = engine.layout(label({ Text: 'aaaa bbbb', TextScaled: true }), 100, 100, 1);
  assert.equal(two.lines.length, 2); // wraps on words rather than shrinking further
  assert.equal(two.size, 49);
});

test('text: UITextSizeConstraint limits TextScaled', () => {
  const node = prepare(
    gui('TextLabel', 'T', { Text: 'a', TextScaled: true, FontFace: { family: 'x', weightValue: 400, style: 'Normal' } }, [
      mod('UITextSizeConstraint', { MinTextSize: 1, MaxTextSize: 24 }),
    ]),
  );
  assert.equal(fakeText().layout(node, 1000, 1000, 1).size, 24);
});

test('text: TextTruncate AtEnd', () => {
  const res = fakeText().layout(label({ Text: 'abcdefghijkl', TextSize: 20, TextTruncate: 'AtEnd' }), 60, 20, 1);
  const text = res.lines[0].segs.map((s) => s.text).join('');
  assert.ok(text.endsWith('…') && text.length < 12, text);
  assert.ok(res.w <= 60.01);
});

test('rich text parsing', () => {
  const runs = parseRich('a<b>b</b><font size="30" color="#ff0000">c</font><br/>&lt;d&gt;', true);
  assert.deepEqual(
    runs.map((r) => [r.text, !!r.bold, r.size ?? null, r.color ?? null]),
    [
      ['a', false, null, null],
      ['b', true, null, null],
      ['c', false, 30, '#ff0000'],
      ['\n', false, null, null],
      ['<d>', false, null, null],
    ],
  );
});

// ---- regression against the real engine --------------------------------------
//
// The dumps carry AbsolutePosition/AbsoluteSize computed by the engine. Text is
// measured by replaying the engine's own TextBounds, so this checks the layout
// engine alone (fonts are checked in the browser: render_gui.mjs --compare).

for (const name of ['sample', 'edge', 'edge2']) {
  test(`matches engine rects: fixtures/${name}_engine_dump.json`, () => {
    const dump = JSON.parse(readFileSync(join(here, `fixtures/${name}_engine_dump.json`), 'utf8'));
    const root = prepare(dump);
    layoutTree(root, { w: dump.abs[2], h: dump.abs[3] }, {
      measureText: (node) => ({ w: node.props.TextBounds[0], h: node.props.TextBounds[1] }),
    });
    let count = 0;
    let worst = { err: 0, path: '' };
    const walk = (node, hidden) => {
      const off = hidden || node.props.Visible === false;
      if (isGuiObject(node) && Array.isArray(node.abs) && !off) {
        const r = [node.rect.x, node.rect.y, node.rect.w, node.rect.h];
        const err = Math.max(...r.map((v, i) => Math.abs(v - node.abs[i])));
        count++;
        if (err > worst.err) worst = { err, path: path(node), js: r, engine: node.abs.slice(0, 4) };
      }
      for (const child of node.gui) walk(child, off);
    };
    walk(root, false);
    assert.ok(count > 40, `only ${count} nodes compared`);
    assert.ok(worst.err <= 1.01, `worst node off by ${worst.err}px: ${JSON.stringify(worst)}`);
  });
}
