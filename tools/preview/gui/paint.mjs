// Canvas 2D painter for laid-out GuiDump trees. Browser only.
import { isText, isImage, isGuiObject, contentBox } from './layout.mjs';
import { cssFont } from './text.mjs';

const rgba = (c, a = 1) =>
  `rgba(${Math.round(c[0] * 255)},${Math.round(c[1] * 255)},${Math.round(c[2] * 255)},${Math.max(0, Math.min(1, a))})`;
const visible = (n) => n.props.Visible !== false;
const lerp = (a, b, t) => a + (b - a) * t;

function sampleSeq(seq, t, width) {
  // seq: [[t, v...]] sorted by t. Returns interpolated value array.
  if (!seq || !seq.length) return null;
  if (t <= seq[0][0]) return seq[0].slice(1, 1 + width);
  for (let i = 1; i < seq.length; i++) {
    if (t <= seq[i][0]) {
      const a = seq[i - 1];
      const b = seq[i];
      const span = b[0] - a[0];
      const f = span > 0 ? (t - a[0]) / span : 1;
      const out = [];
      for (let k = 1; k <= width; k++) out.push(lerp(a[k], b[k], f));
      return out;
    }
  }
  return seq[seq.length - 1].slice(1, 1 + width);
}

function roundRectPath(g, x, y, w, h, r) {
  g.beginPath();
  if (r <= 0) {
    g.rect(x, y, w, h);
    return;
  }
  const rr = Math.min(r, w / 2, h / 2);
  g.moveTo(x + rr, y);
  g.lineTo(x + w - rr, y);
  g.arcTo(x + w, y, x + w, y + rr, rr);
  g.lineTo(x + w, y + h - rr);
  g.arcTo(x + w, y + h, x + w - rr, y + h, rr);
  g.lineTo(x + rr, y + h);
  g.arcTo(x, y + h, x, y + h - rr, rr);
  g.lineTo(x, y + rr);
  g.arcTo(x, y, x + rr, y, rr);
  g.closePath();
}

// "rbxassetid://123", "http://www.roblox.com/asset/?id=123" and "123" all name
// asset 123; anything else is matched verbatim.
export function imageKey(src) {
  const m = String(src).match(/^(?:rbxassetid:\/\/|https?:\/\/www\.roblox\.com\/asset\/?\?id=)?(\d+)$/i);
  return m ? `rbxassetid://${m[1]}` : String(src);
}

export function createPainter({ images, textEngine, dpr, warn }) {
  const tintCache = new Map();

  function cornerRadius(node, r, cs) {
    const c = node.mods.corner?.props?.CornerRadius;
    if (!c) return 0;
    const raw = c[0] * Math.min(r.w, r.h) + c[1] * cs;
    return Math.max(0, Math.min(raw, Math.min(r.w, r.h) / 2));
  }

  // Solid colour, or a canvas gradient when the node has a UIGradient. The
  // gradient colour multiplies the base colour; its transparency multiplies alpha.
  function fillStyle(g, rect, base, alpha, gradNode) {
    if (!gradNode) return rgba(base, alpha);
    const gp = gradNode.props;
    const rot = ((gp.Rotation || 0) * Math.PI) / 180;
    const dx = Math.cos(rot);
    const dy = Math.sin(rot);
    const half = (Math.abs(rect.w * dx) + Math.abs(rect.h * dy)) / 2;
    const off = gp.Offset || [0, 0];
    const cx = rect.x + rect.w / 2 + off[0] * rect.w;
    const cy = rect.y + rect.h / 2 + off[1] * rect.h;
    const lg = g.createLinearGradient(cx - dx * half, cy - dy * half, cx + dx * half, cy + dy * half);
    const colors = gp.Color && gp.Color.length ? gp.Color : [[0, 1, 1, 1], [1, 1, 1, 1]];
    const alphas = gp.Transparency && gp.Transparency.length ? gp.Transparency : [[0, 0], [1, 0]];
    const stops = [];
    for (const kp of colors) stops.push(kp[0]);
    for (const kp of alphas) stops.push(kp[0]);
    stops.sort((a, b) => a - b);
    let prev = -1;
    for (const t of stops) {
      if (Math.abs(t - prev) < 1e-6 && stops.length > 2) {
        // keep hard stops: nudge forward
      }
      prev = t;
      const c = sampleSeq(colors, t, 3);
      const tr = sampleSeq(alphas, t, 1)[0];
      lg.addColorStop(
        Math.max(0, Math.min(1, t)),
        rgba([c[0] * base[0], c[1] * base[1], c[2] * base[2]], alpha * (1 - tr)),
      );
    }
    return lg;
  }

  // Rects are engine-style (see layout.finalizeRects): each node is drawn rotated
  // by its absolute rotation about its own centre. Clipping ancestors clip to
  // their own (rotated) rect.
  function rotateAbout(g, node) {
    const rot = node.absRot || 0;
    if (!rot || !node.rect) return;
    const cx = node.rect.x + node.rect.w / 2;
    const cy = node.rect.y + node.rect.h / 2;
    g.translate(cx, cy);
    g.rotate((rot * Math.PI) / 180);
    g.translate(-cx, -cy);
  }

  function applyContext(g, node) {
    const chain = [];
    for (let n = node.parent; n; n = n.parent) chain.unshift(n);
    for (const a of chain) {
      if (!a.rect) continue;
      // ClipsDescendants is ignored when the clipping object is rotated [docs]
      if (a.absRot) continue;
      if (a.props.ClipsDescendants === true || a.class === 'ScrollingFrame') {
        g.setTransform(dpr, 0, 0, dpr, 0, 0);
        g.beginPath();
        g.rect(a.rect.x, a.rect.y, a.rect.w, a.rect.h);
        g.clip();
      }
    }
    g.setTransform(dpr, 0, 0, dpr, 0, 0);
    rotateAbout(g, node);
  }

  function drawOrder(container, mode) {
    const out = [];
    if (mode === 'Global') {
      const walk = (n) => {
        for (const c of n.gui) {
          if (!visible(c)) continue;
          out.push(c);
          if (c.class !== 'CanvasGroup') walk(c);
        }
      };
      walk(container);
      return out
        .map((n, i) => ({ n, i }))
        .sort((a, b) => (a.n.props.ZIndex ?? 1) - (b.n.props.ZIndex ?? 1) || a.i - b.i)
        .map((e) => e.n);
    }
    const emit = (n) => {
      const kids = n.gui
        .filter(visible)
        .map((k, i) => ({ k, i }))
        .sort((a, b) => (a.k.props.ZIndex ?? 1) - (b.k.props.ZIndex ?? 1) || a.i - b.i);
      for (const { k } of kids) {
        out.push(k);
        if (k.class !== 'CanvasGroup') emit(k);
      }
    };
    emit(container);
    return out;
  }

  function paintBackground(g, node, r, cs, radius) {
    const p = node.props;
    const bt = p.BackgroundTransparency ?? 0;
    if (bt < 1 && p.BackgroundColor3) {
      g.fillStyle = fillStyle(g, r, p.BackgroundColor3, 1 - bt, node.mods.gradient);
      roundRectPath(g, r.x, r.y, r.w, r.h, radius);
      g.fill();
    }
    // Legacy border (BorderSizePixel defaults to 1 on Instance.new frames!).
    const border = p.BorderSizePixel || 0;
    const hasBorderStroke = node.mods.strokes.some((s) => strokeTarget(node, s) === 'border');
    if (border > 0 && bt < 1 && !hasBorderStroke && radius === 0) {
      const mode = p.BorderMode || 'Outline';
      const off = mode === 'Inset' ? -border / 2 : mode === 'Middle' ? 0 : border / 2;
      g.strokeStyle = rgba(p.BorderColor3 || [0.106, 0.165, 0.208], 1 - bt);
      g.lineWidth = border;
      g.lineJoin = 'miter';
      g.strokeRect(r.x - off, r.y - off, r.w + 2 * off, r.h + 2 * off);
    }
  }

  function strokeTarget(node, stroke) {
    const mode = stroke.props.ApplyStrokeMode || 'Contextual';
    if (mode === 'Border') return 'border';
    return isText(node) ? 'text' : 'border';
  }

  function strokeThickness(stroke, r) {
    const sp = stroke.props;
    const t = sp.Thickness ?? 1;
    if (sp.StrokeSizingMode === 'ScaledSize') return t * Math.min(r.w, r.h);
    return t;
  }

  function paintBorderStroke(g, node, stroke, r, radius) {
    const sp = stroke.props;
    const t = strokeThickness(stroke, r);
    if (t <= 0) return;
    const alpha = 1 - (sp.Transparency ?? 0);
    if (alpha <= 0) return;
    const pos = sp.BorderStrokePosition || 'Outer';
    const off = pos === 'Inner' ? -t / 2 : pos === 'Center' ? 0 : t / 2;
    const x = r.x - off;
    const y = r.y - off;
    const w = r.w + 2 * off;
    const h = r.h + 2 * off;
    const join = sp.LineJoinMode || 'Round';
    g.lineJoin = join === 'Miter' ? 'miter' : join === 'Bevel' ? 'bevel' : 'round';
    g.lineWidth = t;
    g.strokeStyle = fillStyle(
      g,
      { x: x - t / 2, y: y - t / 2, w: w + t, h: h + t },
      sp.Color || [0, 0, 0],
      alpha,
      stroke.mods.gradient,
    );
    roundRectPath(g, x, y, w, h, radius > 0 ? Math.max(0, radius + off) : 0);
    g.stroke();
  }

  function hatch(g, r, label) {
    g.save();
    roundRectPath(g, r.x, r.y, r.w, r.h, 0);
    g.clip();
    g.fillStyle = 'rgba(190,190,200,0.55)';
    g.fillRect(r.x, r.y, r.w, r.h);
    g.strokeStyle = 'rgba(90,90,110,0.7)';
    g.lineWidth = 1;
    g.beginPath();
    for (let d = -r.h; d < r.w; d += 8) {
      g.moveTo(r.x + d, r.y + r.h);
      g.lineTo(r.x + d + r.h, r.y);
    }
    g.stroke();
    g.strokeRect(r.x + 0.5, r.y + 0.5, r.w - 1, r.h - 1);
    if (label && r.w > 30 && r.h > 10) {
      const size = Math.max(7, Math.min(12, r.h / 3, r.w / (label.length * 0.55)));
      g.font = `600 ${size}px sans-serif`;
      g.textAlign = 'center';
      g.textBaseline = 'middle';
      g.fillStyle = 'rgba(30,30,50,0.9)';
      g.fillText(label, r.x + r.w / 2, r.y + r.h / 2);
    }
    g.restore();
  }

  function tinted(entry, sx, sy, sw, sh, color) {
    const key = `${entry.key}|${sx},${sy},${sw},${sh}|${color.join(',')}`;
    if (tintCache.has(key)) return tintCache.get(key);
    const c = document.createElement('canvas');
    c.width = Math.max(1, Math.round(sw));
    c.height = Math.max(1, Math.round(sh));
    const cg = c.getContext('2d');
    cg.drawImage(entry.img, sx, sy, sw, sh, 0, 0, c.width, c.height);
    cg.globalCompositeOperation = 'multiply';
    cg.fillStyle = rgba(color, 1);
    cg.fillRect(0, 0, c.width, c.height);
    cg.globalCompositeOperation = 'destination-in';
    cg.drawImage(entry.img, sx, sy, sw, sh, 0, 0, c.width, c.height);
    tintCache.set(key, c);
    return c;
  }

  function paintImage(g, node, r, cs, radius) {
    const p = node.props;
    const src = p.Image;
    if (!src) return;
    const alpha = 1 - (p.ImageTransparency ?? 0);
    if (alpha <= 0) return;
    const entry = images.get(src) || images.get(imageKey(src));
    if (!entry) {
      warn(`image not mapped: ${src}`);
      hatch(g, r, String(src).replace(/^rbxassetid:\/\//, 'id '));
      return;
    }
    const iw = entry.img.naturalWidth || entry.img.width;
    const ih = entry.img.naturalHeight || entry.img.height;
    const ro = p.ImageRectOffset || [0, 0];
    const rs = p.ImageRectSize || [0, 0];
    let sx = ro[0];
    let sy = ro[1];
    let sw = rs[0] > 0 ? rs[0] : iw - sx;
    let sh = rs[1] > 0 ? rs[1] : ih - sy;
    const tint = p.ImageColor3 || [1, 1, 1];
    const white = tint[0] > 0.999 && tint[1] > 0.999 && tint[2] > 0.999;
    let source = entry.img;
    if (!white) {
      source = tinted(entry, sx, sy, sw, sh, tint);
      sx = 0;
      sy = 0;
      sw = source.width;
      sh = source.height;
    }
    g.save();
    g.globalAlpha *= alpha;
    g.imageSmoothingEnabled = p.ResampleMode !== 'Pixelated';
    g.imageSmoothingQuality = 'high';
    roundRectPath(g, r.x, r.y, r.w, r.h, radius);
    g.clip();
    const type = p.ScaleType || 'Stretch';
    if (type === 'Fit') {
      const k = Math.min(r.w / sw, r.h / sh);
      const dw = sw * k;
      const dh = sh * k;
      g.drawImage(source, sx, sy, sw, sh, r.x + (r.w - dw) / 2, r.y + (r.h - dh) / 2, dw, dh);
    } else if (type === 'Crop') {
      const k = Math.max(r.w / sw, r.h / sh);
      const cw = r.w / k;
      const chh = r.h / k;
      g.drawImage(source, sx + (sw - cw) / 2, sy + (sh - chh) / 2, cw, chh, r.x, r.y, r.w, r.h);
    } else if (type === 'Slice') {
      const sc = p.SliceCenter || [0, 0, sw, sh];
      const k = (p.SliceScale ?? 1) * cs;
      const l = sc[0];
      const t = sc[1];
      const rr = sw - sc[2];
      const b = sh - sc[3];
      const xs = [0, l, sw - rr, sw];
      const ys = [0, t, sh - b, sh];
      const dx = [r.x, r.x + l * k, r.x + r.w - rr * k, r.x + r.w];
      const dy = [r.y, r.y + t * k, r.y + r.h - b * k, r.y + r.h];
      for (let i = 0; i < 3; i++) {
        for (let j = 0; j < 3; j++) {
          const w0 = xs[i + 1] - xs[i];
          const h0 = ys[j + 1] - ys[j];
          const w1 = dx[i + 1] - dx[i];
          const h1 = dy[j + 1] - dy[j];
          if (w0 > 0 && h0 > 0 && w1 > 0 && h1 > 0) {
            g.drawImage(source, sx + xs[i], sy + ys[j], w0, h0, dx[i], dy[j], w1, h1);
          }
        }
      }
    } else if (type === 'Tile') {
      const ts = p.TileSize || [1, 0, 1, 0];
      const tw = Math.max(1, ts[0] * r.w + ts[1] * cs);
      const th = Math.max(1, ts[2] * r.h + ts[3] * cs);
      for (let y = r.y; y < r.y + r.h; y += th) {
        for (let x = r.x; x < r.x + r.w; x += tw) g.drawImage(source, sx, sy, sw, sh, x, y, tw, th);
      }
    } else {
      g.drawImage(source, sx, sy, sw, sh, r.x, r.y, r.w, r.h);
    }
    g.restore();
  }

  function paintText(g, node, r, cs) {
    const p = node.props;
    let text = p.Text ?? '';
    let placeholder = false;
    if (text === '' && node.class === 'TextBox' && p.PlaceholderText) {
      text = p.PlaceholderText;
      placeholder = true;
    }
    if (text === '') return;
    const box = contentBox(node, r, cs);
    const res = textEngine.layout(node, box.w, box.h, cs, placeholder ? { text } : undefined);
    node.textLayout = { size: res.size, w: res.w, h: res.h, lines: res.lines.length };
    if (!res.font.mapped) warn(`font not bundled: ${res.font.roblox} (drawn with ${res.font.family})`);

    const ax = p.TextXAlignment === 'Left' ? 0 : p.TextXAlignment === 'Right' ? 1 : 0.5;
    const ay = p.TextYAlignment === 'Top' ? 0 : p.TextYAlignment === 'Bottom' ? 1 : 0.5;
    const baseAlpha = 1 - (p.TextTransparency ?? 0);
    const color = (placeholder && p.PlaceholderColor3) || p.TextColor3 || [0, 0, 0];
    const baseFill = fillStyle(g, r, color, baseAlpha, node.mods.gradient);

    const outlines = [];
    for (const stroke of node.mods.strokes) {
      if (strokeTarget(node, stroke) !== 'text') continue;
      const sp = stroke.props;
      const t = strokeThickness(stroke, r);
      const a = 1 - (sp.Transparency ?? 0);
      if (t > 0 && a > 0) {
        const join = sp.LineJoinMode || 'Round';
        outlines.push({
          width: t * 2,
          style: fillStyle(g, r, sp.Color || [0, 0, 0], a, stroke.mods.gradient),
          join: join === 'Miter' ? 'miter' : join === 'Bevel' ? 'bevel' : 'round',
        });
      }
    }
    const tst = p.TextStrokeTransparency ?? 1;
    if (tst < 1) {
      outlines.push({ width: 2, style: rgba(p.TextStrokeColor3 || [0, 0, 0], (1 - tst) * baseAlpha), join: 'round' });
    }

    g.save();
    g.textBaseline = 'alphabetic';
    g.textAlign = 'left';
    let y = box.y + (box.h - res.h) * ay;
    for (const line of res.lines) {
      let x = box.x + (box.w - line.w) * ax;
      for (const seg of line.segs) {
        const fm = textEngine.fontMetrics(seg.font);
        const em = fm.em * seg.size;
        const glyphH = (fm.asc + fm.desc) * em;
        const baseline = y + (line.h - glyphH) / 2 + fm.asc * em;
        g.font = cssFont(seg.font, em);
        // spread the per-glyph hinting allowance so drawn width matches measured width
        g.letterSpacing = '0px'; // measureText honours the current letterSpacing
        const natural = g.measureText(seg.text).width;
        const count = [...seg.text].length;
        g.letterSpacing = count > 0 ? `${(seg.w - natural) / count}px` : '0px';
        for (const o of outlines) {
          g.lineWidth = o.width;
          g.strokeStyle = o.style;
          g.lineJoin = o.join;
          g.miterLimit = 4;
          g.strokeText(seg.text, x, baseline);
        }
        g.fillStyle = seg.run.color
          ? seg.run.color
          : baseFill;
        if (seg.run.color) g.globalAlpha = baseAlpha * (seg.run.alpha ?? 1);
        g.fillText(seg.text, x, baseline);
        g.globalAlpha = 1;
        if (seg.run.underline || seg.run.strike) {
          g.fillRect(
            x,
            seg.run.underline ? baseline + em * 0.08 : baseline - em * 0.28,
            seg.w,
            Math.max(1, em * 0.06),
          );
        }
        x += seg.w;
      }
      y += line.advance;
    }
    g.restore();
  }

  function paintScrollbar(g, node, r, cs) {
    const p = node.props;
    const canvas = node.canvas;
    if (!canvas) return;
    const thick = (p.ScrollBarThickness ?? 12) * cs;
    if (thick <= 0) return;
    const alpha = 1 - (p.ScrollBarImageTransparency ?? 0);
    g.fillStyle = rgba(p.ScrollBarImageColor3 || [0, 0, 0], alpha * 0.8);
    const dir = p.ScrollingDirection || 'XY';
    const winW = canvas.winW ?? r.w;
    const winH = canvas.winH ?? r.h;
    if (dir !== 'X' && canvas.h > r.h + 0.5) {
      const len = Math.max(thick, (winH * winH) / canvas.h);
      const top = r.y + ((winH - len) * canvas.y) / Math.max(1, canvas.h - winH);
      const left = p.VerticalScrollBarPosition === 'Left' ? r.x : r.x + r.w - thick;
      roundRectPath(g, left, top, thick, len, thick / 2);
      g.fill();
    }
    if (dir !== 'Y' && canvas.w > r.w + 0.5) {
      const len = Math.max(thick, (winW * winW) / canvas.w);
      const left = r.x + ((winW - len) * canvas.x) / Math.max(1, canvas.w - winW);
      roundRectPath(g, left, r.y + r.h - thick, len, thick, thick / 2);
      g.fill();
    }
  }

  function paintOwn(g, node) {
    const r = node.rect;
    if (!r || r.w <= 0 || r.h <= 0) return;
    const cs = node.cs || 1;
    const radius = cornerRadius(node, r, cs);
    paintBackground(g, node, r, cs, radius);
    if (isImage(node)) paintImage(g, node, r, cs, radius);
    if (node.class === 'ViewportFrame') hatch(g, r, 'ViewportFrame');
    if (node.class === 'VideoFrame') hatch(g, r, 'VideoFrame');
    if (isText(node)) paintText(g, node, r, cs);
    for (const stroke of node.mods.strokes) {
      if (strokeTarget(node, stroke) === 'border') paintBorderStroke(g, node, stroke, r, radius);
    }
    if (node.class === 'ScrollingFrame') paintScrollbar(g, node, r, cs);
  }

  function paintGroup(g, node, mode) {
    const gt = node.props.GroupTransparency ?? 0;
    if (gt >= 1) return;
    const off = document.createElement('canvas');
    off.width = g.canvas.width;
    off.height = g.canvas.height;
    const og = off.getContext('2d');
    og.scale(dpr, dpr);
    // own background + descendants, in the shared coordinate system
    og.save();
    applyContext(og, node);
    // strokes are drawn after the mask so they are not clipped away
    const r = node.rect;
    const cs = node.cs || 1;
    const radius = cornerRadius(node, r, cs);
    paintBackground(og, node, r, cs, radius);
    og.restore();
    for (const child of drawOrder(node, 'Sibling')) paintNode(og, child, mode);
    // mask to the rounded rect
    og.save();
    applyContext(og, node);
    og.globalCompositeOperation = 'destination-in';
    og.fillStyle = '#000';
    roundRectPath(og, r.x, r.y, r.w, r.h, radius);
    og.fill();
    og.restore();

    let layer = off;
    const tint = node.props.GroupColor3;
    if (tint && (tint[0] < 0.999 || tint[1] < 0.999 || tint[2] < 0.999)) {
      const tc = document.createElement('canvas');
      tc.width = off.width;
      tc.height = off.height;
      const tg = tc.getContext('2d');
      tg.drawImage(off, 0, 0);
      tg.globalCompositeOperation = 'multiply';
      tg.fillStyle = rgba(tint, 1);
      tg.fillRect(0, 0, tc.width, tc.height);
      tg.globalCompositeOperation = 'destination-in';
      tg.drawImage(off, 0, 0);
      layer = tc;
    }

    g.save();
    applyContext(g, node); // ancestor clips
    g.setTransform(1, 0, 0, 1, 0, 0);
    g.globalAlpha = 1 - gt;
    g.drawImage(layer, 0, 0);
    g.restore();

    g.save();
    applyContext(g, node);
    g.globalAlpha = 1 - gt;
    for (const stroke of node.mods.strokes) paintBorderStroke(g, node, stroke, r, radius);
    g.restore();
  }

  function paintNode(g, node, mode) {
    if (!node.rect) return;
    if (node.class === 'CanvasGroup') {
      paintGroup(g, node, mode);
      return;
    }
    g.save();
    applyContext(g, node);
    paintOwn(g, node);
    g.restore();
  }

  // root: a prepared + laid-out LayerCollector or GuiObject.
  function paintRoot(g, root, zOverride) {
    if (root.props.Enabled === false) return;
    const mode = zOverride || (isGuiObject(root) ? 'Sibling' : root.props.ZIndexBehavior || 'Sibling');
    if (isGuiObject(root)) {
      if (!visible(root)) return;
      paintNode(g, root, mode);
      if (root.class === 'CanvasGroup') return;
    }
    for (const node of drawOrder(root, mode)) paintNode(g, node, mode);
  }

  return { paintRoot };
}
