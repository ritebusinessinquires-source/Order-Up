// Builds assets/images/atlas.png + atlas.json, logo.png and icon.png, plus review
// sheets in out/art/. Usage: node tools/art/build.mjs [atlas|atlas2|logo|icon|all]
// ("atlas" builds both icon sheets: atlas.png and atlas2.png; "atlas2" only the second)
import { createRequire } from "module";
import { fileURLToPath } from "url";
import path from "path";
import fs from "fs";
import { ICONS, GRID } from "./icons.mjs";
import { ICONS2, GRID2 } from "./icons2.mjs";
import { logoHtml, iconHtml } from "./logo.mjs";

const require = createRequire("/opt/node-tools/node_modules/");
const { chromium } = require("playwright");

const here = path.dirname(fileURLToPath(import.meta.url));
const root = path.resolve(here, "../..");
const outImages = path.join(root, "assets/images");
const outReview = path.join(root, "out/art");
fs.mkdirSync(outImages, { recursive: true });
fs.mkdirSync(outReview, { recursive: true });

const CELL = 128;
const SIZE = CELL * 8;
// Icons are authored edge-to-edge in the 128 box; shrink slightly for cell padding.
const PAD_SCALE = 0.9;

// The sheets: the first is full (8 x 8); the second holds what came later and is only as
// tall as its rows.
const SHEETS = {
	atlas: { icons: ICONS, grid: GRID, height: SIZE },
	atlas2: { icons: ICONS2, grid: GRID2, height: GRID2.length * CELL },
};

function atlasSvg(sheet) {
	let cells = "";
	sheet.grid.forEach((row, r) =>
		row.forEach((name, c) => {
			if (!sheet.icons[name]) throw new Error("missing icon " + name);
			const off = (CELL * (1 - PAD_SCALE)) / 2;
			cells += `<g transform="translate(${c * CELL + off} ${r * CELL + off}) scale(${PAD_SCALE})">${sheet.icons[name]()}</g>`;
		}),
	);
	return `<svg xmlns="http://www.w3.org/2000/svg" width="${SIZE}" height="${sheet.height}" viewBox="0 0 ${SIZE} ${sheet.height}">${cells}</svg>`;
}

const page = (body, bg = "transparent", extraCss = "") =>
	`<!doctype html><html><head><meta charset="utf-8"><style>html,body{margin:0;padding:0;background:${bg};}${extraCss}</style></head><body>${body}</body></html>`;

async function shot(browser, html, width, height, file, transparent = true) {
	const ctx = await browser.newContext({ viewport: { width, height }, deviceScaleFactor: 1 });
	const p = await ctx.newPage();
	await p.setContent(html, { waitUntil: "load" });
	await p.evaluate(() => document.fonts.ready);
	if (html.includes("data-ready")) await p.waitForSelector("body[data-ready]", { timeout: 15000 });
	await p.screenshot({ path: file, omitBackground: transparent, clip: { x: 0, y: 0, width, height } });
	await ctx.close();
}

// Any sheet after the first: the image, its manifest and one review picture on each ground.
async function buildSheet(browser, name) {
	const sheet = SHEETS[name];
	const svg = atlasSvg(sheet);
	fs.writeFileSync(path.join(outReview, name + ".svg"), svg);
	await shot(browser, page(svg), SIZE, sheet.height, path.join(outImages, name + ".png"));
	const icons = {};
	sheet.grid.forEach((row, r) => row.forEach((icon, c) => (icons[icon] = [c, r])));
	fs.writeFileSync(path.join(outImages, name + ".json"), JSON.stringify({ size: SIZE, height: sheet.height, cell: CELL, icons }, null, "\t") + "\n");
	const img = `data:image/png;base64,${fs.readFileSync(path.join(outImages, name + ".png")).toString("base64")}`;
	for (const [ground, bg] of [["cream", "#FFF4E2"], ["dark", "#2B2540"]]) {
		await shot(browser, page(`<img src="${img}" style="display:block">`, bg), SIZE, sheet.height, path.join(outReview, `${name}_${ground}.png`), false);
	}
	const small = [48, 32].map((px) => `<div style="margin:10px"><img src="${img}" style="width:${px * 8}px;display:block"></div>`).join("");
	await shot(browser, page(`<div style="display:flex;align-items:flex-start">${small}</div>`, "#FFF4E2"), 48 * 8 + 32 * 8 + 40, (48 * sheet.height) / CELL + 20, path.join(outReview, `${name}_small.png`), false);
}

async function buildAtlas(browser) {
	const svg = atlasSvg(SHEETS.atlas);
	fs.writeFileSync(path.join(outReview, "atlas.svg"), svg);
	await shot(browser, page(svg), SIZE, SIZE, path.join(outImages, "atlas.png"));
	const icons = {};
	GRID.forEach((row, r) => row.forEach((name, c) => (icons[name] = [c, r])));
	fs.writeFileSync(path.join(outImages, "atlas.json"), JSON.stringify({ size: SIZE, cell: CELL, icons }, null, "\t") + "\n");

	// review: half-atlases on ticket-cream and dark backgrounds, plus a tiny-size legibility sheet
	const data = fs.readFileSync(path.join(outImages, "atlas.png")).toString("base64");
	const img = `data:image/png;base64,${data}`;
	for (const [name, bg] of [["cream", "#FFF4E2"], ["dark", "#2B2540"]]) {
		for (const half of [0, 1]) {
			const html = page(`<div style="width:${SIZE}px;height:${SIZE / 2}px;overflow:hidden"><img src="${img}" style="margin-top:-${(half * SIZE) / 2}px;display:block"></div>`, bg);
			await shot(browser, html, SIZE, SIZE / 2, path.join(outReview, `atlas_${name}_${half ? "bottom" : "top"}.png`), false);
		}
	}
	const small = [48, 32].map((px) => `<div style="margin:10px"><img src="${img}" style="width:${px * 8}px;height:${px * 8}px;display:block"></div>`).join("");
	await shot(browser, page(`<div style="display:flex;align-items:flex-start">${small}</div>`, "#FFF4E2"), 48 * 8 + 32 * 8 + 40, 48 * 8 + 20, path.join(outReview, "atlas_small.png"), false);
}

async function buildLogo(browser) {
	await shot(browser, logoHtml(here), 1024, 512, path.join(outImages, "logo.png"));
	const data = fs.readFileSync(path.join(outImages, "logo.png")).toString("base64");
	for (const [name, bg] of [["cream", "#FFF4E2"], ["dark", "#2B2540"]]) {
		await shot(browser, page(`<img src="data:image/png;base64,${data}">`, bg), 1024, 512, path.join(outReview, `logo_${name}.png`), false);
	}
}

async function buildIcon(browser) {
	await shot(browser, iconHtml(here), 512, 512, path.join(outImages, "icon.png"), false);
	fs.copyFileSync(path.join(outImages, "icon.png"), path.join(outReview, "icon.png"));
}

const what = process.argv[2] || "all";
const browser = await chromium.launch();
try {
	if (what === "atlas" || what === "all") await buildAtlas(browser);
	if (what === "atlas" || what === "atlas2" || what === "all") await buildSheet(browser, "atlas2");
	if (what === "logo" || what === "all") await buildLogo(browser);
	if (what === "icon" || what === "all") await buildIcon(browser);
} finally {
	await browser.close();
}
console.log("built", what);
