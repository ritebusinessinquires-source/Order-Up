// Text shaping for the previewer: Roblox font -> local font mapping, RichText
// parsing, word wrapping, TextScaled fitting. DOM-free: the caller supplies
// `measure(text, cssFont) -> width` and `metrics(cssFontAt100px) -> {asc, desc}`.

import { FONTS, DEFAULT_ROBLOX_FAMILY, robloxFamilyName, headlessFont } from './fonts.mjs';

// Calibration against the engine (TextService:GetTextBoundsAsync, see README):
// rendered em size = TextSize * em, and each glyph is ~`k` px wider than the
// unhinted advance (the engine snaps advances to pixels, which matters at small
// sizes). Keys are "<RobloxFamily>|<weight>"; loaded from
// fixtures/font_calibration.json; a weight that was not measured uses the nearest
// measured weight of that family. Families without any entry use
// em = 1 / (ascent + descent) of the stand-in font and k = 0.33.
export const CALIBRATION = {};

export function setCalibration(table) {
  for (const [key, value] of Object.entries(table)) CALIBRATION[key] = value;
}

// Entry for the family at the measured weight closest to `weight`.
function calibrationFor(family, weight) {
  let best = null;
  let bestGap = Infinity;
  for (const key of Object.keys(CALIBRATION)) {
    const [name, w] = key.split('|');
    if (name !== family) continue;
    const gap = Math.abs(Number(w) - weight);
    if (gap < bestGap) {
      best = CALIBRATION[key];
      bestGap = gap;
    }
  }
  return best;
}

// mode 'real': the font a Roblox client would use (mapped to a local stand-in).
// mode 'headless': the font the headless engine actually measures with.
export function fontOf(node, mode = 'real') {
  const face = node.props.FontFace || {};
  const roblox = robloxFamilyName(face.family);
  const weight = Number(face.weightValue) || 400;
  const italic = face.style === 'Italic';
  if (mode === 'headless') return { ...headlessFont(roblox, weight), mapped: true, italic };
  const entry = FONTS[roblox];
  return {
    roblox,
    family: (entry || FONTS[DEFAULT_ROBLOX_FAMILY]).css,
    mapped: !!entry,
    weight,
    italic,
  };
}

export function cssFont(font, emPx) {
  return `${font.italic ? 'italic ' : ''}${font.weight} ${emPx}px "${font.family}"`;
}

const ENTITIES = { lt: '<', gt: '>', amp: '&', quot: '"', apos: "'" };
const decode = (s) => s.replace(/&(lt|gt|amp|quot|apos);/g, (_, e) => ENTITIES[e]);

function parseColor(value) {
  if (!value) return null;
  const v = value.trim();
  if (v.startsWith('#')) return v;
  const m = v.match(/rgb\(\s*(\d+)\s*,\s*(\d+)\s*,\s*(\d+)\s*\)/i);
  if (m) return `rgb(${m[1]},${m[2]},${m[3]})`;
  return null;
}

// -> [{ text, bold, italic, underline, strike, color, size, upper, br }]
export function parseRich(text, rich) {
  if (!rich) return [{ text }];
  const runs = [];
  const stack = [{}];
  const re = /<(\/?)([a-zA-Z]+)([^>]*?)(\/?)>/g;
  let last = 0;
  let m;
  const push = (raw) => {
    if (!raw) return;
    const style = stack[stack.length - 1];
    let t = decode(raw);
    if (style.upper) t = t.toUpperCase();
    runs.push({ ...style, text: t });
  };
  while ((m = re.exec(text))) {
    push(text.slice(last, m.index));
    last = re.lastIndex;
    const closing = m[1] === '/';
    const tag = m[2].toLowerCase();
    const attrs = {};
    for (const a of m[3].matchAll(/([a-zA-Z]+)\s*=\s*"([^"]*)"/g)) attrs[a[1].toLowerCase()] = a[2];
    if (tag === 'br') {
      runs.push({ ...stack[stack.length - 1], text: '\n' });
      continue;
    }
    if (closing) {
      if (stack.length > 1) stack.pop();
      continue;
    }
    const style = { ...stack[stack.length - 1] };
    if (tag === 'b') style.bold = true;
    else if (tag === 'i') style.italic = true;
    else if (tag === 'u') style.underline = true;
    else if (tag === 's') style.strike = true;
    else if (tag === 'uc' || tag === 'uppercase') style.upper = true;
    else if (tag === 'font') {
      const color = parseColor(attrs.color);
      if (color) style.color = color;
      if (attrs.size) style.size = Number(attrs.size);
      if (attrs.weight) style.weight = /^\d+$/.test(attrs.weight) ? Number(attrs.weight) : weightByName(attrs.weight);
      if (attrs.transparency) style.alpha = 1 - Number(attrs.transparency);
    }
    if (m[4] !== '/') stack.push(style);
  }
  push(text.slice(last));
  return runs;
}

function weightByName(name) {
  const table = { thin: 100, extralight: 200, light: 300, regular: 400, medium: 500, semibold: 600, bold: 700, extrabold: 800, heavy: 900 };
  return table[String(name).toLowerCase()] || 400;
}

export function makeTextEngine({ measure, metrics, mode = 'real' }) {
  const metricCache = new Map();
  const widthCache = new Map();

  function fontMetrics(font) {
    const key = `${font.family}|${font.weight}|${font.italic}`;
    if (!metricCache.has(key)) {
      const m = metrics(cssFont(font, 100));
      const cal = calibrationFor(font.roblox, font.weight);
      const natural = 100 / (m.asc + m.desc);
      metricCache.set(key, {
        asc: m.asc / 100,
        desc: m.desc / 100,
        em: cal?.em ?? natural,
        k: cal?.k ?? 0.33,
        // rendered line box / TextSize (1 for everything except the Legacy font)
        line: cal?.lineHeight ?? 1,
      });
    }
    return metricCache.get(key);
  }

  function width(text, font, size) {
    if (!text) return 0;
    const fm = fontMetrics(font);
    const key = `${font.family}|${font.weight}|${font.italic}|${text}`;
    let w100 = widthCache.get(key);
    if (w100 === undefined) {
      w100 = measure(text, cssFont(font, 100));
      widthCache.set(key, w100);
    }
    return (w100 * fm.em * size) / 100 + fm.k * [...text].length;
  }

  // Break runs into lines. Returns { lines: [{ segs, w, h, advance }], w, h, overflow }.
  //  - a line box is `size` tall; consecutive lines are `size * LineHeight` apart,
  //    so TextBounds.Y = size * (1 + (n - 1) * LineHeight) [engine]
  //  - a word wider than the box is broken between characters [engine]; with
  //    breakWords = false (TextScaled fitting) it is reported as overflow instead.
  function flow(runs, baseFont, size, maxW, wrap, lineHeight, cs = 1, breakWords = true) {
    const lines = [];
    let segs = [];
    let lineW = 0;
    let lineSize = size;
    let overflow = false;
    const lineBox = fontMetrics(baseFont).line;
    const newLine = () => {
      // trailing spaces do not count towards the line width
      while (segs.length && /^\s+$/.test(segs[segs.length - 1].text)) lineW -= segs.pop().w;
      lines.push({ segs, w: Math.max(0, lineW), h: lineSize * lineBox, advance: lineSize * lineBox * lineHeight, size: lineSize });
      segs = [];
      lineW = 0;
      lineSize = size;
    };
    const put = (text, w, font, runSize, run) => {
      segs.push({ text, w, font, size: runSize, run });
      lineW += w;
      lineSize = Math.max(lineSize, runSize);
    };
    for (const run of runs) {
      const font = {
        ...baseFont,
        weight: run.weight || (run.bold ? Math.max(700, baseFont.weight) : baseFont.weight),
        italic: baseFont.italic || !!run.italic,
      };
      const runSize = run.size ? run.size * cs : size;
      const tokens = run.text.split(/(\n|[ \t]+)/).filter((t) => t !== '');
      for (const token of tokens) {
        if (token === '\n') {
          newLine();
          continue;
        }
        const isSpace = /^[ \t]+$/.test(token);
        const w = width(token, font, runSize);
        if (wrap && !isSpace && segs.length && lineW + w > maxW + 0.01) newLine();
        if (isSpace && wrap && segs.length === 0 && lines.length > 0) continue;
        if (wrap && !isSpace && w > maxW + 0.01) {
          overflow = true;
          if (breakWords) {
            let rest = [...token];
            while (rest.length) {
              let n = rest.length;
              while (n > 1 && lineW + width(rest.slice(0, n).join(''), font, runSize) > maxW + 0.01) n--;
              const piece = rest.slice(0, n).join('');
              put(piece, width(piece, font, runSize), font, runSize, run);
              rest = rest.slice(n);
              if (rest.length) newLine();
            }
            continue;
          }
        }
        put(token, w, font, runSize, run);
      }
    }
    newLine();
    const w = lines.reduce((m, l) => Math.max(m, l.w), 0);
    let h = 0;
    lines.forEach((l, i) => {
      h += i === lines.length - 1 ? l.h : l.advance;
    });
    return { lines, w, h, overflow, size };
  }

  // TextTruncate AtEnd / SplitWord [docs]: drop the lines that do not fit the box
  // and end the last visible one with an ellipsis.
  function truncate(res, boxW, boxH) {
    const lines = res.lines;
    let keep = 0;
    let used = 0;
    for (const line of lines) {
      if (keep > 0 && used + line.h > boxH + 0.01) break;
      used += line.advance;
      keep++;
    }
    const cut = keep < lines.length;
    if (cut) lines.length = keep;
    lines.forEach((line, i) => {
      if (!(cut && i === keep - 1) && line.w <= boxW + 0.01) return;
      const ref = line.segs[line.segs.length - 1];
      if (!ref) return;
      const dots = { text: '\u2026', font: ref.font, size: ref.size, run: ref.run };
      dots.w = width(dots.text, dots.font, dots.size);
      while (line.segs.length && (line.w + dots.w > boxW + 0.01 || /^\s*$/.test(line.segs[line.segs.length - 1].text))) {
        const seg = line.segs[line.segs.length - 1];
        const chars = [...seg.text];
        chars.pop();
        line.w -= seg.w;
        if (!chars.length) {
          line.segs.pop();
          continue;
        }
        seg.text = chars.join('');
        seg.w = width(seg.text, seg.font, seg.size);
        line.w += seg.w;
      }
      line.segs.push(dots);
      line.w += dots.w;
    });
    res.w = lines.reduce((m, l) => Math.max(m, l.w), 0);
    res.h = lines.reduce((sum, l, i) => sum + (i === lines.length - 1 ? l.h : l.advance), 0);
  }

  // Full text layout for a text node inside a box (already padded).
  //  opts.text: draw this instead of node.props.Text (TextBox placeholder).
  function layout(node, boxW, boxH, cs, opts = {}) {
    const p = node.props;
    const font = fontOf(node, mode);
    const raw = opts.text ?? p.Text ?? '';
    const runs = parseRich(String(raw), !!p.RichText);
    const lineHeight = p.LineHeight ?? 1;
    const wrap = !!p.TextWrapped || !!p.TextScaled;
    let result;
    if (p.TextScaled) {
      const tc = node.mods.textSizeC?.props;
      const lo = Math.max(1, Math.round((tc?.MinTextSize ?? 1) * cs));
      const hi = Math.max(lo, Math.min(100, Math.round((tc?.MaxTextSize ?? 100) * cs))); // 100px cap is in final pixels [engine]
      const fits = (sz) => {
        const f = flow(runs, font, sz, boxW, true, lineHeight, cs, false);
        return !f.overflow && f.h <= boxH + 0.01 && f.w <= boxW + 0.01;
      };
      let a = lo;
      let b = hi;
      if (fits(a)) {
        while (a < b) {
          const mid = Math.ceil((a + b) / 2);
          if (fits(mid)) a = mid;
          else b = mid - 1;
        }
      }
      result = flow(runs, font, a, boxW, true, lineHeight, cs);
    } else {
      const size = (p.TextSize ?? 14) * cs;
      result = flow(runs, font, size, boxW, wrap, lineHeight, cs);
      const trunc = p.TextTruncate;
      if ((trunc === 'AtEnd' || trunc === 'SplitWord') && Number.isFinite(boxW) && Number.isFinite(boxH)) {
        truncate(result, boxW, boxH);
      }
    }
    result.font = font;
    result.metrics = fontMetrics(font);
    return result;
  }

  return { layout, width, fontMetrics, flow };
}
