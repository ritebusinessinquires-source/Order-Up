// Icons for the Robux products and game passes in assets/store.json, in the game's
// sticker style, round: assets/images/store/<key>.png (512x512). Usage: node tools/art/store.mjs
import { createRequire } from "module";
import { fileURLToPath } from "url";
import path from "path";
import fs from "fs";
import { ICONS as ICONS1 } from "./icons.mjs";
import { ICONS2 } from "./icons2.mjs";
import { INK } from "./lib.mjs";

const ICONS = { ...ICONS1, ...ICONS2 };

const require = createRequire("/opt/node-tools/node_modules/");
const { chromium } = require("playwright");

const here = path.dirname(fileURLToPath(import.meta.url));
const root = path.resolve(here, "../..");
const out = path.join(root, "assets/images/store");
fs.mkdirSync(out, { recursive: true });

const font = fs
	.readFileSync(path.join(here, "node_modules/@fontsource/titan-one/files/titan-one-latin-400-normal.woff2"))
	.toString("base64");

function html(art) {
	if (!ICONS[art.icon]) throw new Error("missing icon " + art.icon);
	// Roblox shows these cropped to a circle, so the sticker is one: everything that
	// matters sits inside it, the label on a ribbon across the foot.
	const size = !art.badge ? 0 : art.badge.length > 4 ? 64 : art.badge.length > 3 ? 76 : 88;
	const badge = art.badge
		? `<g clip-path="url(#disc)"><rect x="0" y="352" width="512" height="160" fill="${INK}"/>
			<rect x="0" y="364" width="512" height="160" fill="${art.shade}"/></g>
			<g font-family="Badge" font-size="${size}" text-anchor="middle">
			<text x="256" y="${418 + size * 0.36}" fill="${INK}" stroke="${INK}" stroke-width="20" stroke-linejoin="round">${art.badge}</text>
			<text x="256" y="${418 + size * 0.36}" fill="#FFF8E8">${art.badge}</text></g>`
		: "";
	const scale = art.badge ? 2.15 : 2.5;
	const side = 128 * scale;
	const top = art.badge ? 58 : (512 - side) / 2;
	return `<!doctype html><html><head><meta charset="utf-8"><style>
		@font-face{font-family:"Badge";src:url(data:font/woff2;base64,${font}) format("woff2");}
		html,body{margin:0;background:transparent}</style></head><body>
		<svg xmlns="http://www.w3.org/2000/svg" width="512" height="512" viewBox="0 0 512 512">
			<defs><clipPath id="disc"><circle cx="256" cy="256" r="240"/></clipPath></defs>
			<circle cx="256" cy="256" r="254" fill="${INK}"/>
			<circle cx="256" cy="256" r="240" fill="${art.color}"/>
			<path d="M96,176A180,180 0 0 1 416,176" fill="none" stroke="#FFFFFF" stroke-opacity="0.35" stroke-width="16" stroke-linecap="round"/>
			<g transform="translate(${(512 - side) / 2} ${top}) scale(${scale})">${ICONS[art.icon]()}</g>
			${badge}
			<circle cx="256" cy="256" r="247" fill="none" stroke="${INK}" stroke-width="14"/>
		</svg></body></html>`;
}

const store = JSON.parse(fs.readFileSync(path.join(root, "assets/store.json"), "utf8"));
const browser = await chromium.launch();
for (const entry of [...store.products, ...store.passes]) {
	const ctx = await browser.newContext({ viewport: { width: 512, height: 512 }, deviceScaleFactor: 1 });
	const page = await ctx.newPage();
	await page.setContent(html(entry.art), { waitUntil: "load" });
	await page.evaluate(() => document.fonts.ready);
	await page.screenshot({ path: path.join(out, entry.key + ".png"), omitBackground: true });
	await ctx.close();
	console.log(entry.key);
}
await browser.close();
