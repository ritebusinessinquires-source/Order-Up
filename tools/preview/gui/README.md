# Roblox UI previewer

Build a UI tree in Luau, dump it to JSON with `GuiDump`, render it to PNG here.
Nothing is rendered inside Open Cloud Luau Execution, so this is the only way to
*see* UI without opening Studio.

```
Luau (engine or anywhere)             node (this folder)
  GuiDump.dump(root)  ──► dump.json ──► render_gui.mjs ──► out.png
```

Dev tooling only — nothing here ships with the game.

## Quick start

```bash
cd tools/preview/gui && npm install        # once: fetches the stand-in fonts
```

```bash
# 1. run a UI-building script in the real engine and save the dump
node tools/preview/gui/engine_dump.mjs tools/preview/gui/fixtures/dump_sample.luau out/gui/sample.json \
  --fixture tools/preview/gui/fixtures/surface_host.luau \
  --fixture tools/preview/gui/fixtures/sample_ui.luau
```

```bash
# 2. render it
node tools/preview/gui/render_gui.mjs out/gui/sample.json out/gui/sample.png
```

Playwright/Chromium come from the preinstalled copy in `/opt/node-tools/node_modules`
(do not `playwright install`).

## render_gui.mjs

```
node tools/preview/gui/render_gui.mjs <dump.json> <out.png>
     [--width 1280 --height 720] [--scale 2]
     [--bg "#rrggbb" | --bg-image file.png] [--images map.json]
     [--layout auto|js|engine] [--use-abs | --no-abs]
     [--zindex Sibling|Global] [--root <name>] [--px-per-stud 50]
     [--outline] [--compare] [--layout-out rects.json]
```

| flag | meaning |
| --- | --- |
| `--width/--height` | viewport in px. Default: the root's engine size, else a SurfaceGui's `CanvasSize`, else a BillboardGui's `Size` (scale = studs × `--px-per-stud`), else 1280×720. Any size works — the JS layout re-flows the tree. |
| `--scale` | device pixel ratio of the PNG (default 2 → 2560×1440 for 1280×720). |
| `--bg`, `--bg-image` | backdrop behind the UI (image is drawn "cover"). Default: a neutral blue-grey checker so both light and dark UI read. |
| `--images map.json` | `{ "rbxassetid://123": "path.png", ... }`, paths relative to the map file. `rbxassetid://123`, `123` and `http://www.roblox.com/asset/?id=123` are the same key. Unmapped images are drawn as a hatched placeholder and listed as warnings. |
| `--layout auto` | default. JS layout + real fonts. If the dump has engine rects for this viewport, the JS engine is first run with the engine's (headless) font model and diffed against them; containers whose children disagree fall back to the engine rects and are listed. |
| `--layout js` / `--no-abs` | JS layout only. |
| `--layout engine` / `--use-abs` | paint from the engine rects stored in the dump. Text boxes are then sized for Source Sans (see "Headless engine facts"). |
| `--zindex` | override the root's `ZIndexBehavior`. |
| `--root name` | render one root of a multi-root dump. |
| `--outline` | draw every GuiObject's rect. |
| `--compare` | print JS-vs-engine rect error (count / mean / p95 / max, worst nodes). |
| `--layout-out f.json` | write per-node records `{path, class, abs, emu, js, err, text, textLayout}`. |

The summary line says what was painted and whether the layout was verified:

```
wrote out/gui/sample.png (1280x720 @2x, 53 gui nodes, painted from: JS layout;
  JS layout verified against engine rects (53 nodes, max 2.00px))
```

Warnings worth acting on: `BorderSizePixel` left at its default 1, `ZIndexBehavior`
left at Global (the `Instance.new` default), images that are not mapped, fonts that
are not bundled, unsupported classes.

Other scripts:

| script | purpose |
| --- | --- |
| `engine_dump.mjs <script.luau> <out.json> [--fixture f.luau ...] [--universe ID --place ID] [--timeout 60s]` | Runs the script in Luau Execution with `GuiDump` (and the fixtures) inlined as locals; writes the returned value. One execution task per call. |
| `compare_layout.mjs <dump.json> [--top 15] [--fail-over px]` | Browserless JS-vs-engine rect comparison (replays the engine's `TextBounds`). |
| `calibrate.mjs` | Refits `fixtures/font_calibration.json` from `fixtures/font_probe_engine.json`. |
| `npm test` (`node --test`) | Unit checks for `layout.mjs`/`text.mjs` + regression against the engine dumps in `fixtures/`. |

## Dump format (`src/dev/GuiDump.luau`)

`GuiDump.dump(root)` returns one node; `GuiDump.dumpAll({roots})` returns
`{ roots = { node, ... } }`. The renderer accepts either, an array of nodes, or
`{ root = node }`.

```
node = {
  class:    string,                 -- ClassName
  name:     string,
  props:    { [PropertyName]: value },   -- only the properties listed in GuiDump's SPEC
  children: { node },               -- every child instance, in :GetChildren() order
  abs:      { x, y, w, h, rotation }?    -- GuiBase2d only: AbsolutePosition/Size/Rotation
}
```

Value encodings:

| Roblox type | JSON |
| --- | --- |
| `UDim2` | `[xScale, xOffset, yScale, yOffset]` |
| `UDim` | `[scale, offset]` |
| `Vector2` / `Vector3` | `[x, y]` / `[x, y, z]` |
| `Color3` | `[r, g, b]` in 0–1 |
| `Rect` | `[minX, minY, maxX, maxY]` |
| `EnumItem` | its `Name` (`"Center"`, `"XY"`, ...) |
| `ColorSequence` | `[[time, r, g, b], ...]` |
| `NumberSequence` | `[[time, value], ...]` |
| `Font` | `{ family, weight, weightValue, style }` |
| `Content` | its URI string |
| numbers | ±inf → ±1e18, NaN → 0 |

Notes: an instance with no dumped properties (Folder, scripts, unknown classes) has
`props: []` (an empty Lua table serialises as an array) — treat empty `props` and
`children` as "empty", not as a type. Every property read is `pcall`-guarded, so
unknown classes and properties missing from an engine version are skipped silently.
The dump also carries read-only layout results (`TextBounds`, `TextFits`,
`AbsoluteContentSize`, `AbsoluteCanvasSize`, `AbsoluteWindowSize`).

## Getting engine rects headlessly

Verified in Luau Execution (engine 0.749):

| root | result |
| --- | --- |
| `SurfaceGui`, `SizingMode = FixedSize`, `CanvasSize = (W, H)`, `Adornee` + parent = an anchored `Part` in `workspace` | laid out at exactly W×H, any resolution. **Use this** (`fixtures/surface_host.luau`). |
| `ScreenGui` in `StarterGui` | laid out, but the viewport is fixed at 800×600. No top-bar inset is applied (`IgnoreGuiInset` makes no difference, `GuiService.TopbarInset` is 0). |
| `BillboardGui` | all rects are 0 — render it with the JS layout (the canvas is its `Size`). |

Layout is **synchronous**: set properties, parent, read `AbsolutePosition` in the
same step — no `task.wait()` needed. The one ordering trap: `CanvasPosition` is
clamped to the scrollable range at assignment, so set it *after* the content is
parented.

## Headless engine facts that matter

- **Fonts never load for GuiObjects.** Every `TextLabel` is measured with Source
  Sans Pro whatever its `FontFace` (Regular below weight 600, Bold from 600), even
  after waiting 8 s. So `TextBounds`, `AutomaticSize` text boxes and `TextScaled`
  sizes in a headless dump are for the wrong font. `TextService:GetTextBoundsAsync`
  *does* load the real fonts — the calibration below comes from it.
- That is why `--layout auto` does not simply paint the engine rects: it uses them
  to *verify* the JS layout engine (run with the same Source Sans model), then
  paints the JS layout with the real fonts, which is what a client would show.

## Measured accuracy

JS layout vs engine rects (`abs`), visible GuiObjects:

| fixture | nodes | layout only (`compare_layout.mjs`) | with the previewer's font model (`--compare`) |
| --- | --- | --- | --- |
| `sample` (HUD-like) | 53 | max 0.00 px | mean 0.04, max 2 px |
| `edge` (17 cells of edge cases) | 151 | max 0.00 px | mean 0.01, max 1 px |
| `edge2` (scrolling, nested auto-size, UIScale + lists) | 65 | max 0.00 px | mean 0.15, max 3 px |
| `paint` | 88 | 4 nodes off (UITableLayout, UIPageLayout — unsupported) | same 4 |

The remaining 1–3 px are widths of auto-sized text (hinted glyph advances).

Real-font text widths, fitted against `GetTextBoundsAsync` (5 strings × 7 sizes
from 12 to 96 px per face): rms 2–3 px, worst case 5–8 px on a ~500 px wide string
for the fonts with exact stand-ins. Inter-for-BuilderSans is rms ~4 px, Comic Neue
~7 px, Press Start 2P ~5.5 px.

## What is supported

Layout, **verified against the engine** `[engine]`:

- `Size`/`Position`/`AnchorPoint`, `SizeConstraint` (RelativeXX/YY), `Visible`
- `UIPadding` (scale relative to the own size), `UIScale` (own size incl. scale part
  and all descendant offsets/padding/text size; not the own Position), nested UIScale
- `UISizeConstraint` then `UIAspectRatioConstraint` (both AspectTypes and
  DominantAxes), applied before the own UIScale
- `UIListLayout`: FillDirection, alignments, `Padding` (scale = content box on the
  fill axis), SortOrder Name / LayoutOrder with ties, `Wraps`, `ItemLineAlignment`
  (Center), `HorizontalFlex`/`VerticalFlex` (Fill, SpaceBetween/Around/Evenly),
  `UIFlexItem` (Fill and Custom `GrowRatio`; Grow/Shrink follow the docs),
  cross-axis Fill
- `UIGridLayout`: CellSize/CellPadding, StartCorner, FillDirection,
  FillDirectionMaxCells, alignments, children with their own constraints/UIScale
- `AutomaticSize` (X/Y/XY) for frames and text, with padding, lists, grids,
  `UISizeConstraint` max width for wrapped text; `Size` acts as the minimum
- `ScrollingFrame`: `CanvasSize` (scale is relative to the ScrollingFrame's
  *parent*), `CanvasPosition`, `AutomaticCanvasSize`, children relative to the canvas
- `Rotation` (AbsolutePosition of descendants = rotated centre), Folders are
  layout-transparent
- Text metrics: one line is `TextSize` px tall, `LineHeight`, wrapping (words, then
  characters for an over-long word), `TextScaled` (integer sizes, 100 px cap in final
  pixels, never breaks a word, honours `UITextSizeConstraint` and `UIPadding`),
  RichText `<font size>` line heights, `Enum.Font.Legacy` (renders 1.5×)

Painting, following the documentation `[docs]` — **not pixel-verified**, there is no
engine render to compare with:

- Backgrounds, `BackgroundTransparency`, `UICorner`, legacy `BorderSizePixel` border
- `UIStroke`: Border / Contextual (text) modes, thickness, transparency,
  `LineJoinMode`, `BorderStrokePosition` Outer/Center/Inner, gradient on a stroke,
  several strokes; thickness is not scaled by `UIScale`
- `UIGradient` (colour × base colour, transparency, rotation, offset) on frames, text
- Text: alignment, colour/transparency, `TextStrokeTransparency`, RichText
  (`b i u s uc br font color/size/weight/transparency`, entities), `TextTruncate`
  AtEnd/SplitWord, TextBox placeholder
- Images via `--images`: `ImageRectOffset/Size`, `ImageColor3`, `ImageTransparency`,
  `ScaleType` Stretch/Fit/Crop/Tile/Slice (`SliceCenter`, `SliceScale`), `ResampleMode`
- `ZIndex` with Sibling and Global behaviour, `DisplayOrder` between roots
- `ClipsDescendants` (rect only, ignored when rotated — as in Roblox),
  `CanvasGroup` (rounded clip, `GroupTransparency`, `GroupColor3`), scrollbars
- `ViewportFrame` / `VideoFrame` / unmapped images: hatched placeholder

## What is not supported

- `UITableLayout`, `UIPageLayout` (children keep their own Position/Size; with engine
  rects in the dump `--layout auto` falls back to them for that container)
- `MaxVisibleGraphemes`, scrollbar insets (`VerticalScrollBarInset` ≠ None), custom
  scrollbar images, `TextDirection`, RTL/complex shaping, emoji fonts
- ViewportFrame contents, 3D placement/perspective of SurfaceGui/BillboardGui
  (rendered flat), `LightInfluence`, `AlwaysOnTop`, `MaxDistance`
- The CoreGui top bar and safe-area insets of a real client (`ScreenInsets`), so a
  ScreenGui is previewed as if `IgnoreGuiInset = true`
- Hover/pressed states (`AutoButtonColor`), tweens, anything driven by scripts
- Fonts not in the table below (drawn with Source Sans, with a warning)

## Fonts

Roblox font files cannot be downloaded here, so each family maps to an open
stand-in from `@fontsource/*` (`fonts.mjs`):

| Roblox family | drawn with | notes |
| --- | --- | --- |
| FredokaOne, Nunito, Montserrat, LuckiestGuy, Bangers, Roboto, Ubuntu, TitilliumWeb, Oswald, PermanentMarker, PatrickHand, PressStart2P | the same font | |
| SourceSansPro (default) | Source Sans 3 | |
| GothamSSm, BuilderExtended | Montserrat | Roblox's GothamSSm measures identically to Montserrat |
| BuilderSans | Inter | approximation |
| Arial, Arimo, LegacyArial (`Enum.Font.Legacy`) | Arimo | Legacy renders at 1.5× |
| ComicNeueAngular | Comic Neue | approximation (rounded, not angular) |

Roblox draws a font at `TextSize / (ascent + descent)` em, plus ~0.2–0.5 px per
glyph from pixel-snapped advances. `fixtures/font_calibration.json` stores the
fitted `em` and `k` per `Family|weight` (nearest measured weight is used
otherwise). To add a family: add it to `fonts.mjs` and `fixtures/font_probe.luau`,
`npm install @fontsource/<pkg>`, re-run the probe with `engine_dump.mjs` into
`fixtures/font_probe_engine.json`, then `node calibrate.mjs`.

## Files

| file | role |
| --- | --- |
| `layout.mjs` | Roblox layout semantics, DOM-free (`prepare`, `layoutTree`, `adoptEngineRects`) |
| `text.mjs`, `fonts.mjs` | font mapping, RichText parsing, wrapping, TextScaled, truncation |
| `paint.mjs` | canvas painter |
| `browser_main.mjs` | page entry: fonts/images, layout passes, verification, paint |
| `harness.mjs` | launches Chromium, serves modules/fonts/images, returns PNG + records |
| `render_gui.mjs`, `compare_layout.mjs`, `engine_dump.mjs`, `calibrate.mjs` | CLIs |
| `layout.test.mjs` | `node --test` |
| `fixtures/*_ui.luau` | UI builders used for validation (`sample`, `edge`, `edge2`, `paint`) |
| `fixtures/dump_*.luau`, `surface_host.luau` | entry scripts for `engine_dump.mjs` |
| `fixtures/*_engine_dump.json` | dumps produced by the real engine (test data) |
| `fixtures/font_probe*.{luau,json}`, `font_calibration.json` | font metric calibration |
| `fixtures/img`, `paint_images.json` | test images for the `paint` fixture |
