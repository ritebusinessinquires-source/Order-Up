// Icons for the Robux products and game passes in assets/store.json, in the game's
// sticker style: assets/images/store/<key>.png (512x512). Usage: node tools/art/store.mjs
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
	const badge = art.badge
		? `<g font-family="Badge" font-size="${art.badge.length > 4 ? 92 : 112}" text-anchor="end">
			<text x="470" y="462" fill="${INK}" stroke="${INK}" stroke-width="26" stroke-linejoin="round">${art.badge}</text>
			<text x="470" y="462" fill="#FFF8E8">${art.badge}</text></g>`
		: "";
	return `<!doctype html><html><head><meta charset="utf-8"><style>
		@font-face{font-family:"Badge";src:url(data:font/woff2;base64,${font}) format("woff2");}
		html,body{margin:0;background:transparent}</style></head><body>
		<svg xmlns="http://www.w3.org/2000/svg" width="512" height="512" viewBox="0 0 512 512">
			<rect x="14" y="30" width="484" height="468" rx="104" fill="${INK}"/>
			<rect x="26" y="42" width="460" height="444" rx="92" fill="${art.shade}"/>
			<rect x="14" y="14" width="484" height="456" rx="104" fill="${INK}"/>
			<rect x="26" y="26" width="460" height="432" rx="92" fill="${art.color}"/>
			<path d="M70,150C70,96 110,60 160,60H352C402,60 442,96 442,150" fill="none" stroke="#FFFFFF" stroke-opacity="0.35" stroke-width="16" stroke-linecap="round"/>
			<g transform="translate(86 52) scale(2.65)">${ICONS[art.icon]()}</g>
			${badge}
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
