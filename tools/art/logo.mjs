// Wordmark logo (1024x512, transparent) and experience icon (512x512, opaque).
// Letters are laid out in-page (after the webfont loads) so each glyph can get
// its own bounce/tilt, then drawn in layers so the outlines merge sticker-style.
import fs from "fs";
import path from "path";
import { ICONS } from "./icons.mjs";
import { INK } from "./lib.mjs";

function fontFace(here) {
	const file = path.join(here, "node_modules/@fontsource/titan-one/files/titan-one-latin-400-normal.woff2");
	const b64 = fs.readFileSync(file).toString("base64");
	return `@font-face{font-family:"Logo";src:url(data:font/woff2;base64,${b64}) format("woff2");font-weight:400;font-style:normal;}`;
}

const LAYOUT_SCRIPT = `
function layoutWord(svg, cfg) {
	const NS = "http://www.w3.org/2000/svg";
	const canvas = document.createElement("canvas");
	const ctx = canvas.getContext("2d");
	ctx.font = cfg.size + "px Logo";
	const widths = [...cfg.text].map((ch) => ctx.measureText(ch).width + cfg.track);
	const total = widths.reduce((a, b) => a + b, 0) - cfg.track;
	let x = cfg.cx - total / 2;
	const letters = [...cfg.text].map((ch, i) => {
		const w = widths[i];
		const t = cfg.text.length > 1 ? i / (cfg.text.length - 1) : 0.5;
		const arc = -cfg.arc * Math.sin(Math.PI * t);
		const out = { ch, x: x + (w - cfg.track) / 2, y: cfg.y + arc + (i % 2 ? cfg.bounce : -cfg.bounce), rot: (t - 0.5) * cfg.fan + (i % 2 ? cfg.wobble : -cfg.wobble) };
		x += w;
		return out;
	});
	const mk = (l, attrs, dx = 0, dy = 0) => {
		const el = document.createElementNS(NS, "text");
		el.textContent = l.ch;
		el.setAttribute("x", l.x + dx);
		el.setAttribute("y", l.y + dy);
		el.setAttribute("text-anchor", "middle");
		el.setAttribute("font-family", "Logo");
		el.setAttribute("font-size", cfg.size);
		el.setAttribute("transform", "rotate(" + l.rot + " " + l.x + " " + (l.y - cfg.size * 0.35) + ")");
		for (const k in attrs) el.setAttribute(k, attrs[k]);
		return el;
	};
	return { letters, mk };
}
function drawWords(svg, words, ink) {
	const laid = words.map((cfg) => ({ cfg, ...layoutWord(svg, cfg) }));
	const layer = (fn) => laid.forEach((w) => w.letters.forEach((l, i) => svg.appendChild(fn(w, l, i))));
	const ow = (w) => w.cfg.outline;
	// 1 drop shadow, 2 outline, 3 depth lip, 4 face, 5 highlight
	layer((w, l) => w.mk(l, { fill: ink, stroke: ink, "stroke-width": ow(w), "stroke-linejoin": "round", opacity: 0.28 }, 0, w.cfg.depth + ow(w) * 0.45));
	layer((w, l) => w.mk(l, { fill: ink, stroke: ink, "stroke-width": ow(w), "stroke-linejoin": "round" }, 0, w.cfg.depth));
	layer((w, l) => w.mk(l, { fill: ink, stroke: ink, "stroke-width": ow(w), "stroke-linejoin": "round" }));
	layer((w, l) => w.mk(l, { fill: w.cfg.shade, stroke: w.cfg.shade, "stroke-width": 3, "stroke-linejoin": "round" }, 0, w.cfg.depth));
	layer((w, l) => w.mk(l, { fill: w.cfg.fill }));
	layer((w, l, i) => {
		const id = "hl" + w.cfg.text.replace(/[^A-Z]/g, "x") + i;
		const NS = "http://www.w3.org/2000/svg";
		const cp = document.createElementNS(NS, "clipPath");
		cp.setAttribute("id", id);
		cp.appendChild(w.mk(l, {}));
		const g = document.createElementNS(NS, "g");
		g.appendChild(cp);
		const r = document.createElementNS(NS, "rect");
		r.setAttribute("x", l.x - w.cfg.size);
		r.setAttribute("y", l.y - w.cfg.size * 0.95);
		r.setAttribute("width", w.cfg.size * 2);
		r.setAttribute("height", w.cfg.size * 0.5);
		r.setAttribute("fill", w.cfg.light);
		r.setAttribute("clip-path", "url(#" + id + ")");
		r.setAttribute("transform", "rotate(" + l.rot + " " + l.x + " " + (l.y - w.cfg.size * 0.35) + ")");
		g.appendChild(r);
		return g;
	});
}
`;

const ding = (x, y, rot, len, color = "#FFE566") =>
	`<g transform="translate(${x} ${y}) rotate(${rot})"><path d="M0,0H${len}" stroke="${INK}" stroke-width="22" stroke-linecap="round"/><path d="M0,0H${len}" stroke="${color}" stroke-width="10" stroke-linecap="round"/></g>`;

export function logoHtml(here) {
	const bell = ICONS.bell();
	const sparkle = ICONS.sparkle();
	return `<!doctype html><html><head><meta charset="utf-8"><style>${fontFace(here)}html,body{margin:0;background:transparent}</style></head><body>
<svg id="s" xmlns="http://www.w3.org/2000/svg" width="1024" height="512" viewBox="0 0 1024 512">
<g id="back"></g>
<g transform="translate(512 262) scale(0.9) translate(-512 -256) rotate(-5 512 256)"><g id="words"></g>
<g transform="translate(762 34) rotate(14) scale(1.5)">${bell}</g>
${ding(742, 80, -160, 32)}${ding(768, 30, -115, 30)}${ding(982, 108, -2, 30)}${ding(962, 52, -38, 32)}
<g transform="translate(78 300) scale(0.8)">${sparkle}</g>
<g transform="translate(872 372) scale(0.62) rotate(12 64 64)">${sparkle}</g>
</g></svg>
<script>${LAYOUT_SCRIPT}
document.fonts.load("200px Logo").then(() => {
	drawWords(document.getElementById("words"), [
		{ text: "ORDER", size: 206, cx: 436, y: 232, track: 2, arc: 16, bounce: 5, fan: 9, wobble: 2.2, outline: 38, depth: 15, fill: "#FFC93B", shade: "#E88A12", light: "#FFE27A" },
		{ text: "UP!", size: 262, cx: 520, y: 462, track: 6, arc: 8, bounce: 6, fan: 7, wobble: 2.5, outline: 42, depth: 18, fill: "#F5503F", shade: "#B8262A", light: "#FF8266" },
	], "${INK}");
	document.body.setAttribute("data-ready", "1");
});
</script></body></html>`;
}

export function iconHtml(here) {
	const bell = ICONS.bell();
	let rays = "";
	const n = 16;
	for (let i = 0; i < n; i++) {
		const a0 = ((i - 0.25) / n) * Math.PI * 2;
		const a1 = ((i + 0.25) / n) * Math.PI * 2;
		const R = 600;
		rays += `<path d="M256,226L${256 + Math.cos(a0) * R},${226 + Math.sin(a0) * R}L${256 + Math.cos(a1) * R},${226 + Math.sin(a1) * R}Z" fill="#FFD75E"/>`;
	}
	return `<!doctype html><html><head><meta charset="utf-8"><style>${fontFace(here)}html,body{margin:0;background:#FFB627}</style></head><body>
<svg id="s" xmlns="http://www.w3.org/2000/svg" width="512" height="512" viewBox="0 0 512 512">
<defs><radialGradient id="glow" cx="50%" cy="42%" r="60%"><stop offset="0" stop-color="#FFF6C8" stop-opacity="0.95"/><stop offset="0.45" stop-color="#FFE98A" stop-opacity="0.35"/><stop offset="1" stop-color="#FF9A1F" stop-opacity="0.0"/></radialGradient>
<radialGradient id="vig" cx="50%" cy="45%" r="75%"><stop offset="0.6" stop-color="#F0730E" stop-opacity="0"/><stop offset="1" stop-color="#E0540A" stop-opacity="0.55"/></radialGradient></defs>
<rect width="512" height="512" fill="#FFB627"/>${rays}<rect width="512" height="512" fill="url(#glow)"/><rect width="512" height="512" fill="url(#vig)"/>
${ding(118, 128, -160, 40, "#FFFFFF")}${ding(140, 66, -128, 36, "#FFFFFF")}${ding(394, 128, -20, 40, "#FFFFFF")}${ding(372, 66, -52, 36, "#FFFFFF")}
<g transform="translate(140 2) scale(1.82)">${bell}</g>
<g transform="rotate(-4 256 380)"><g id="words"></g></g>
</svg>
<script>${LAYOUT_SCRIPT}
document.fonts.load("200px Logo").then(() => {
	drawWords(document.getElementById("words"), [
		{ text: "ORDER", size: 128, cx: 256, y: 326, track: 1, arc: 8, bounce: 3, fan: 8, wobble: 2, outline: 26, depth: 10, fill: "#FFF4E2", shade: "#D9C7A6", light: "#FFFFFF" },
		{ text: "UP!", size: 160, cx: 262, y: 466, track: 4, arc: 5, bounce: 4, fan: 6, wobble: 2.4, outline: 28, depth: 12, fill: "#F5503F", shade: "#B8262A", light: "#FF8266" },
	], "${INK}");
	document.body.setAttribute("data-ready", "1");
});
</script></body></html>`;
}
