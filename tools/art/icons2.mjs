// Order Up! icon set, second sheet: the DLC packs' ingredients and dishes (the first
// sheet, icons.mjs, is full). Same rules: each entry returns SVG markup for a 128x128 cell.
import { INK, P, f, ell, rrect, scallop, star, wave, fillp, line, circ, elli, g, hi, oline, obj, ball, union, soft } from "./lib.mjs";
import { ICONS, bowl34, plate34, sparkleAt } from "./icons.mjs";

// alien pack colours
const A = {
	sau: "#BEACF0", sauS: "#8E78D0", sauH: "#E8DEFF", dome: "#70E2D6", domeS: "#3FB8B0",
	ten: "#A86CDE", tenS: "#7C48B8", tenH: "#D2AAF6", tenC: "#EC7A96", tenCS: "#C4506E", tenCH: "#FFB4C4", suck: "#FAD6EE",
	pod: "#54A860", podS: "#357A46", podH: "#8CD48E", slime: "#96EC54", slimeS: "#5CB43A", slimeH: "#DAFFA6",
	star: "#54E2F0", starS: "#2AAAC8", starH: "#CCFBFF",
	skin: "#8FE06A", skinS: "#5CB04A", skinH: "#C8F7A0",
};
// zombie pack colours
const Z = {
	worm: "#FF7A98", wormS: "#D8527A", wormH: "#FFBCCB", wormG: "#96DE6E", wormGS: "#62B048", dry: "#FAC8D2", dryS: "#E79CB0",
	meatR: "#EE9696", meatRS: "#D07078", meat: "#8C5438", meatS: "#643620", meatH: "#B87848", iris: "#58BEF0",
	brain: "#F6A8C4", brainS: "#D87CA0", brainH: "#FFD4E2",
	ghost: "#F4F7FC", ghostS: "#C4CCE4",
	skin: "#9CCB8C", skinS: "#6E9E68", skinH: "#C6E8B4", hair: "#5B4A78",
};

// ------------------------------------------------------------ alien ingredients

const DOME = "M34,70C34,40 46,22 64,22C82,22 94,40 94,70Z";
function saucerTop(cy = 78) {
	const lights = [[26, -1], [45, 5], [64, 7], [83, 5], [102, -1]].map(([x, dy]) => circ(x, cy + 6 + dy, 5, A.slime)).join("");
	return obj(ell(64, cy, 54, 21), A.sauS, elli(61, cy - 4, 54, 21, A.sau) + lights + line(`M22,${cy - 8}C30,${cy - 15} 44,${cy - 19} 58,${cy - 20}`, A.sauH, 5));
}
function saucerDome(dy = 0) {
	return g(`translate(0 ${dy})`, obj(DOME, A.domeS, fillp("M28,66C28,36 40,16 58,16C76,16 88,36 88,66Z", A.dome) + hi(50, 40, 6, 11, 25, 0.6)));
}
function saucer() {
	return saucerDome() + saucerTop();
}

function sucker(x, y, r = 4.6) {
	return obj(ell(x, y, r), A.suck, "", { w: 2.5 });
}
function tentacleRaw() {
	const d = "M28,110C14,72 34,30 70,29C99,28 108,56 93,70C81,81 62,75 66,60";
	return (
		line(d, INK, 31) + line(d, A.ten, 19) + line("M26,84C24,62 36,44 54,38", A.tenH, 5, 'opacity="0.9"') +
		sucker(40, 96) + sucker(41, 76) + sucker(50, 58) + sucker(66, 47, 4.2) + sucker(84, 49, 3.8) + sucker(86, 62, 3.4)
	);
}
function chunk(cx, cy, rot, fill, shade, light, cooked) {
	const marks = cooked
		? line(`M${cx - 13},${cy - 12}l26,9M${cx - 13},${cy + 4}l26,9`, shade, 5)
		: obj(ell(cx, cy - 10, 5), A.suck, "", { w: 2.5 }) + obj(ell(cx, cy + 8, 5), A.suck, "", { w: 2.5 });
	return g(`rotate(${rot} ${cx} ${cy})`, obj(rrect(cx - 14, cy - 31, 28, 62, 14), shade, fillp(rrect(cx - 18, cy - 35, 28, 62, 14), fill) + marks + line(`M${cx - 7},${cy - 24}v9`, light, 3.5)));
}
function tentacleChopped() {
	return chunk(34, 66, -16, A.ten, A.tenS, A.tenH) + chunk(64, 60, 0, A.ten, A.tenS, A.tenH) + chunk(94, 66, 16, A.ten, A.tenS, A.tenH);
}
function tentacleCooked() {
	return chunk(34, 66, -16, A.tenC, A.tenCS, A.tenCH, true) + chunk(64, 60, 0, A.tenC, A.tenCS, A.tenCH, true) + chunk(94, 66, 16, A.tenC, A.tenCS, A.tenCH, true);
}

const POD = "M64,14C88,14 104,50 104,76C104,100 87,114 64,114C41,114 24,100 24,76C24,50 40,14 64,14Z";
function slimeRaw() {
	return (
		obj(POD, A.podS, fillp("M58,8C82,8 98,44 98,70C98,94 81,108 58,108C35,108 18,94 18,70C18,44 34,8 58,8Z", A.pod) + line(wave(14, 70, 114, 9, 5), A.slime, 11) + line(wave(14, 90, 114, 7, 5), A.podH, 5) + hi(46, 42, 7, 13, 18, 0.55)) +
		obj(ell(98, 26, 9), A.slime, circ(96, 24, 3, A.slimeH), { w: 4 }) + obj(ell(112, 44, 5), A.slime, "", { w: 3.5 })
	);
}
function slime() {
	const drip = "M92,84C92,98 84,102 84,110a8,8 0 0 0 16,0C100,102 92,98 92,84Z";
	return (
		obj(drip, A.slimeS, "") +
		obj(scallop(64, 66, 47, 33, 8, 1.14, 0.25), A.slimeS, fillp(scallop(60, 61, 47, 33, 8, 1.14, 0.25), A.slime) + circ(48, 54, 9, A.slimeH) + circ(80, 70, 6, A.slimeH) + circ(62, 80, 4, A.slimeH) + line("M28,56C34,44 46,38 58,36", "#FFFFFF", 5, 'opacity="0.6"')) +
		obj(ell(104, 32, 7), A.slime, circ(102, 30, 2.5, A.slimeH), { w: 3.5 })
	);
}

function starShape(cx, cy, R, rot, fill, shade, light) {
	const d = star(cx, cy, R, R * 0.52, 5, rot);
	return (
		`<path d="${d}" fill="${INK}" stroke="${INK}" stroke-width="${f(R * 0.36 + 10)}" stroke-linejoin="round"/>` +
		`<path d="${d}" fill="${shade}" stroke="${shade}" stroke-width="${f(R * 0.36)}" stroke-linejoin="round"/>` +
		g(`translate(${f(-R * 0.07)} ${f(-R * 0.08)})`, `<path d="${d}" fill="${fill}" stroke="${fill}" stroke-width="${f(R * 0.3)}" stroke-linejoin="round"/>`) +
		fillp(star(cx - R * 0.05, cy - R * 0.05, R * 0.5, R * 0.26, 5, rot), light, `stroke="${light}" stroke-width="${f(R * 0.12)}" stroke-linejoin="round"`)
	);
}
function starfruit() {
	return starShape(64, 68, 40, -Math.PI / 2, A.star, A.starS, A.starH) + sparkleAt(104, 24, 13, "#FFFFFF") + sparkleAt(20, 34, 9, "#FFFFFF");
}
function starfruitChopped() {
	const seeds = (cx, cy) => circ(cx - 4, cy - 2, 2.2, A.starS) + circ(cx + 4, cy + 1, 2.2, A.starS);
	return starShape(44, 48, 24, -1.2, A.star, A.starS, A.starH) + seeds(43, 47) + starShape(84, 78, 27, -1.9, A.star, A.starS, A.starH) + seeds(83, 77);
}

// ------------------------------------------------------------ alien dishes

// A saucer bun on a plate: fillings ride round the rim, slime sauce drips over the edge.
function alienDish(fill) {
	const kinds = {
		tentacle: (x, y) => obj(rrect(x - 9, y - 14, 18, 26, 8), A.tenC, line(`M${x - 4},${y - 5}h8M${x - 4},${y + 2}h8`, A.tenCS, 3), { w: 4.5 }),
		starfruit: (x, y) => obj(star(x, y - 3, 13, 7, 5), A.star, circ(x, y - 3, 3.5, A.starH), { w: 4.5 }),
	};
	const dry = fill.filter((k) => k !== "slime");
	let bits = "";
	[[20, 66], [40, 58], [88, 58], [108, 66]].forEach(([x, y], i) => {
		if (dry.length) bits += kinds[dry[i % dry.length]](x, y);
	});
	const drips = fill.includes("slime")
		? obj("M18,82C34,92 94,92 110,82V88C106,94 104,104 98,104C92,104 92,96 86,96C80,96 80,110 72,110C64,110 66,97 58,97C50,97 52,104 44,104C36,104 36,95 30,94C24,93 20,90 18,88Z", A.slime, line("M30,90q8,3 16,4", A.slimeH, 3.5), { w: 4.5 })
		: "";
	return plate34(64, 100, 52, 16) + saucerDome(-4) + saucerTop(76) + bits + drips;
}

// ------------------------------------------------------------ zombie ingredients

function wormsRaw() {
	let rows = "";
	for (let i = 0; i < 5; i++) rows += line(wave(10, 40 + i * 13, 118, 9, 6), i % 2 ? Z.wormGS : Z.dryS, 5);
	return g("rotate(-7 64 64)", obj(rrect(16, 26, 96, 76, 18), Z.dry, rows + line("M26,44V40Q26,35 31,35H44", "#FFFFFF", 5, 'opacity="0.7"')));
}
function wormHead(d, color) {
	return line(d, INK, 19) + line(d, color, 9);
}
function worms() {
	let strands = "";
	[44, 57, 70, 83, 96].forEach((y, i) => (strands += line(wave(i % 2 ? 4 : 12, y, i % 2 ? 124 : 132, 8, 6), i % 2 ? Z.wormGS : Z.wormS, 5)));
	return (
		wormHead("M88,44C92,30 104,24 108,14", Z.wormG) + circ(105, 17, 1.8, INK) +
		obj("M13,84C13,52 37,29 64,29C91,29 115,52 115,84C115,99 99,107 64,107C29,107 13,99 13,84Z", Z.worm, strands + line("M28,60C34,46 46,38 58,36", Z.wormH, 5))
	);
}

function googly(cx, cy, r, look = 1) {
	return obj(ell(cx, cy, r), "#FFFFFF", circ(cx + r * 0.22 * look, cy + r * 0.2, r * 0.56, Z.iris) + circ(cx + r * 0.3 * look, cy + r * 0.28, r * 0.3, INK) + circ(cx + r * 0.06 * look, cy + r * 0.02, r * 0.14, "#FFFFFF") + fillp(`M${cx - r},${cy + r * 0.55}h${2 * r}v${r}h${-2 * r}Z`, "#DDE4EE", 'opacity="0.55"'), { w: Math.max(3, r * 0.19) });
}
function eyeball(cooked) {
	const main = cooked ? Z.meat : Z.meatR;
	const shade = cooked ? Z.meatS : Z.meatRS;
	const marks = cooked
		? line("M22,86l22,16M40,98l-4,10M88,100l16,-12", Z.meatS, 5) + circ(30, 62, 3, Z.meatH) + circ(100, 70, 3, Z.meatH)
		: elli(28, 72, 5, 2.6, "#FFC4C0", -30) + elli(98, 84, 5, 2.6, "#FFC4C0", 30) + elli(60, 102, 5, 2.4, "#FFC4C0");
	return ball(64, 68, 47, 44, main, shade, marks) + googly(64, 58, 25);
}

function brainBlob(cx, cy, rx, ry, rot = 0.2) {
	return obj(
		scallop(cx, cy, rx, ry, 9, 1.16, rot),
		Z.brainS,
		fillp(scallop(cx - rx * 0.08, cy - ry * 0.1, rx, ry, 9, 1.16, rot), Z.brain) +
			line(`M${cx},${f(cy - ry)}V${f(cy + ry)}`, Z.brainS, Math.max(3, rx * 0.09)) +
			line(`M${f(cx - rx * 0.7)},${f(cy - ry * 0.1)}q${f(rx * 0.16)},${f(-ry * 0.3)} ${f(rx * 0.32)},0t${f(rx * 0.3)},0M${f(cx + rx * 0.14)},${f(cy - ry * 0.3)}q${f(rx * 0.16)},${f(-ry * 0.3)} ${f(rx * 0.32)},0t${f(rx * 0.3)},0M${f(cx - rx * 0.62)},${f(cy + ry * 0.42)}q${f(rx * 0.14)},${f(-ry * 0.28)} ${f(rx * 0.28)},0M${f(cx + rx * 0.2)},${f(cy + ry * 0.36)}q${f(rx * 0.16)},${f(ry * 0.26)} ${f(rx * 0.32)},0`, Z.brainS, Math.max(2.5, rx * 0.08)) +
			line(`M${f(cx - rx * 0.66)},${f(cy - ry * 0.42)}q${f(rx * 0.14)},${f(-ry * 0.3)} ${f(rx * 0.4)},${f(-ry * 0.36)}`, Z.brainH, Math.max(2.5, rx * 0.1)),
	);
}
function brainflower() {
	const leafL = "M18,74C14,94 30,112 54,112L58,84Z";
	const leafR = "M110,74C114,94 98,112 74,112L70,84Z";
	return (
		obj(rrect(50, 80, 28, 34, 9), P.scalL, fillp(rrect(62, 80, 20, 40, 4), P.let, 'opacity="0.6"')) +
		obj(leafL, P.letS, fillp("M14,70C10,90 26,106 50,108L54,80Z", P.let)) + obj(leafR, P.letS, fillp("M106,70C110,90 94,106 70,108L66,80Z", P.let)) +
		brainBlob(64, 52, 46, 36)
	);
}
function floret(tx, ty, s, rot) {
	return g(`translate(${tx} ${ty}) rotate(${rot}) scale(${s})`, obj(rrect(-9, 8, 18, 26, 7), P.scalL, "", { w: 5 / s }) + brainBlob(0, -6, 26, 21, 0.4));
}
function brainflowerChopped() {
	return floret(40, 46, 1.0, -18) + floret(90, 52, 0.95, 16) + floret(62, 88, 1.05, -4);
}

const PEP = "M64,38C76,27 104,31 108,55C112,79 100,111 84,113C76,114 70,109 64,109C58,109 52,114 44,113C28,111 16,79 20,55C24,31 52,27 64,38Z";
function ghostpepper() {
	return (
		obj(PEP, Z.ghostS, fillp("M58,32C70,21 98,25 102,49C106,73 94,105 78,107C70,108 64,103 58,103C52,103 46,108 38,107C22,105 10,73 14,49C18,25 46,21 58,32Z", Z.ghost) + hi(34, 54, 6, 12, 12, 0.9)) +
		elli(50, 66, 7, 9.5, INK) + elli(78, 66, 7, 9.5, INK) + circ(52, 62, 2.4, "#FFFFFF") + circ(80, 62, 2.4, "#FFFFFF") + elli(64, 88, 6, 7.5, INK) +
		obj("M57,38C56,26 59,17 66,11Q70,9 74,13L76,17C71,22 71,30 71,38Q64,42 57,38Z", P.let, fillp("M66,8H80V44H66Z", P.letS))
	);
}
function ghostRing(cx, cy, r, rot) {
	const d = scallop(cx, cy, r, r * 0.94, 4, 1.22, rot) + scallop(cx, cy, r * 0.52, r * 0.48, 4, 1.22, rot);
	return obj(d, Z.ghost, line(`M${f(cx + r * 0.25)},${f(cy + r * 0.8)}A${f(r * 0.84)},${f(r * 0.84)} 0 0 0 ${f(cx + r * 0.8)},${f(cy + r * 0.25)}`, Z.ghostS, 6), { evenodd: true });
}
function ghostpepperChopped() {
	return ghostRing(46, 48, 31, 0.3) + ghostRing(82, 80, 33, 0.9);
}

// ------------------------------------------------------------ zombie dishes

function wormMound(toppings) {
	const d = "M22,57C22,34 44,20 64,20C84,20 106,34 106,57A42,11 0 0 1 22,57Z";
	return obj(d, Z.worm, line("M30,56C32,40 48,30 64,30C80,30 96,40 98,56", Z.wormS, 4.5) + line("M44,60C46,48 56,42 64,42C72,42 82,48 84,60", Z.wormGS, 4.5) + line("M30,42C36,32 46,26 56,25", Z.wormH, 4.5)) + toppings;
}
const tEye = (x, y, look = 1) => obj(ell(x, y + 3, 16), Z.meat, "", { w: 4 }) + googly(x, y, 12, look);
const tBrain = (x, y) => obj(scallop(x, y, 14, 11, 6, 1.18, 0.3), Z.brain, line(`M${x},${y - 10}v20M${x - 9},${y}q4,-5 8,0M${x + 2},${y + 2}q4,5 8,0`, Z.brainS, 2.5), { w: 4 });
const tGhost = (x, y, r = 8) => obj(ell(x, y, r) + ell(x, y, r * 0.42), Z.ghost, "", { w: 3.5, evenodd: true });
function zombieDish(kind) {
	let tops = "";
	if (kind === "stare") tops = tEye(44, 38, -1) + tEye(84, 38, 1);
	if (kind === "brain") tops = tBrain(44, 38) + tBrain(82, 34) + tGhost(63, 48, 9) + tGhost(96, 52, 7.5);
	if (kind === "boo") tops = tEye(46, 36, 1) + tGhost(80, 32, 9.5) + tGhost(92, 50, 8) + tGhost(70, 52, 8);
	if (kind === "mash") tops = tEye(42, 38, 1) + tBrain(80, 30) + tGhost(70, 52, 8.5) + tGhost(94, 50, 7.5);
	return bowl34(wormMound(tops));
}

// ------------------------------------------------------------ pack badges

const hat = (tx, ty, s, rot) => g(`translate(${tx} ${ty}) rotate(${rot}) scale(${s}) translate(-64 -64)`, ICONS.chef_hat());

// A friendly little alien in a chef's hat.
function packAlien() {
	const head = "M64,34C94,34 110,56 106,78C102,100 82,118 64,118C46,118 26,100 22,78C18,56 34,34 64,34Z";
	const eye = (cx, rot) => g(`rotate(${rot} ${cx} 76)`, obj(ell(cx, 76, 13, 18), INK, elli(cx - 3, 69, 4, 6, "#FFFFFF"), { w: 0 }));
	return (
		oline("M34,52L22,30", A.skin, 6) + oline("M94,52L106,30", A.skin, 6) + obj(ell(21, 28, 7), A.slime, "", { w: 4 }) + obj(ell(107, 28, 7), A.slime, "", { w: 4 }) +
		obj(head, A.skinS, fillp("M58,28C88,28 104,50 100,72C96,94 76,112 58,112C40,112 20,94 16,72C12,50 28,28 58,28Z", A.skin) + line("M30,70C30,56 38,46 50,42", A.skinH, 5)) +
		eye(46, 14) + eye(82, -14) + line("M54,102q10,7 20,0", INK, 4.5) +
		hat(64, 26, 0.5, -6)
	);
}

// A sleepy cartoon zombie in a chef's hat: one big eye, one small, a stitched grin.
function packZombie() {
	const head = rrect(22, 36, 84, 80, 30);
	return (
		obj(ell(20, 80, 8, 11), Z.skinS, "") + obj(ell(108, 80, 8, 11), Z.skinS, "") +
		obj(head, Z.skinS, fillp(rrect(16, 30, 84, 80, 30), Z.skin) + fillp("M22,36h84v16q-10,-8 -20,0t-20,0t-20,0t-24,0Z", Z.hair) + line("M30,82C30,70 34,62 42,58", Z.skinH, 5)) +
		googly(47, 76, 15, 1) + googly(84, 78, 9.5, -1) +
		line("M46,102q18,8 36,0", INK, 4.5) + line("M54,100v8M64,102v8M74,100v8", INK, 3) +
		fillp(rrect(58, 103, 8, 9, 2), "#FFFFFF", `stroke="${INK}" stroke-width="3"`) +
		line("M88,52l10,10M98,52l-10,10", Z.skinS, 4) +
		hat(60, 24, 0.5, -10)
	);
}

// ------------------------------------------------------------ UI glyphs

function extinguisher() {
	return (
		oline("M70,30C86,26 98,32 104,46", P.dark, 6) + obj("M98,44L114,50L108,64L94,56Z", P.darkS, "", { w: 5 }) +
		obj(rrect(52, 12, 26, 12, 5), P.darkS, fillp(rrect(50, 10, 24, 8, 4), P.dark)) +
		obj(rrect(55, 22, 18, 16, 4), P.steelS, fillp(rrect(52, 20, 14, 18, 4), P.steel)) +
		obj("M36,58C36,44 48,36 64,36C80,36 92,44 92,58V104Q92,116 80,116H48Q36,116 36,104Z", P.redS, fillp("M30,54C30,40 42,30 58,30C74,30 86,40 86,54V98Q86,110 74,110H30Z", P.red) + fillp(rrect(36, 66, 56, 24, 0), "#FFFFFF") + fillp("M64,69C66,75 72,77 72,82C72,87 68,89 64,89C60,89 56,87 56,82C56,79 59,77 60,74C62,76 63,74 64,69Z", "#FF8A2A") + line("M44,50C46,44 52,40 58,39", P.redH, 5))
	);
}

function speech() {
	const d = "M30,18H98Q116,18 116,36V70Q116,88 98,88H62L36,112V88H30Q12,88 12,70V36Q12,18 30,18Z";
	return obj(d, P.plateS, fillp("M24,12H92Q110,12 110,30V64Q110,82 92,82H56L30,106V82H24Q6,82 6,64V30Q6,12 24,12Z", "#FFFFFF") + line("M24,40V34Q24,28 30,28H44", P.plateS, 5)) + fillp(rrect(57, 28, 14, 32, 7), P.red, `stroke="${INK}" stroke-width="4"`) + obj(ell(64, 72, 7.5), P.red, "", { w: 4 });
}

// ------------------------------------------------------------ chef hats (the hat shop)

const PUFFS = [{ d: ell(36, 50, 23) }, { d: ell(64, 38, 27) }, { d: ell(92, 50, 23) }, { d: "M35,56H93V101Q93,110 84,110H44Q35,110 35,101Z" }];
// A toque in any colours: `band` is the cuff, `over` is drawn across the whole hat.
function toque(fill, shade, band = shade, over = "", glint = "#FFFFFF") {
	return union(
		PUFFS,
		fill,
		fillp("M76,10H124V120H84Z", shade, 'opacity="0.75"') + over + fillp("M20,90H110V120H20Z", band) + line("M35,90H93", INK, 3, 'opacity="0.35"') +
			line("M52,66V82M64,62V82M76,66V82", shade, 4.5) + line("M22,44C24,36 30,32 36,31", glint, 4.5, 'opacity="0.85"'),
	);
}
const halo = (color, r = 58, op = 0.35) => circ(64, 64, r, color, `opacity="${op}"`) + circ(64, 64, r * 0.74, color, `opacity="${op}"`);

function hatToque() {
	return toque("#FFFFFF", P.plateS, P.plateS);
}
function hatBeret() {
	const body = "M12,80C6,50 38,24 74,26C106,28 124,50 116,72C111,86 86,94 58,96C34,98 15,94 12,80Z";
	return (
		obj(rrect(64, 10, 10, 22, 5), P.redS) +
		obj(body, P.red, fillp("M70,40C100,44 120,60 124,84L60,110Z", P.redS, 'opacity="0.7"') + line("M14,84C44,100 92,94 116,72", "#3B3442", 9) + hi(44, 46, 17, 7, -24, 0.6))
	);
}
function hatDiner() {
	const d = "M14,86L28,40Q64,22 100,40L114,86Q64,102 14,86Z";
	return obj(
		d,
		"#FFFFFF",
		fillp("M84,10H124V120H94Z", P.plateS, 'opacity="0.8"') + `<path d="M10,70Q64,88 118,70V88Q64,106 10,88Z" fill="${P.blue}"/>` + `<path d="M10,62Q64,80 118,62V67Q64,85 10,67Z" fill="${P.red}"/>` +
			line("M64,30V58", P.plateS, 4.5) + line("M30,52C34,44 40,40 48,37", "#FFFFFF", 4),
	);
}
function hatCopper() {
	const C1 = "#E08A4C", C2 = "#B5622C", C3 = "#FFC08A";
	return (
		obj(rrect(4, 50, 30, 15, 7.5), C2) + obj(rrect(94, 50, 30, 15, 7.5), C2) + obj(rrect(52, 16, 24, 18, 7), C2, hi(60, 22, 5, 2.5, 0)) +
		obj(rrect(26, 28, 76, 66, 14), C1, fillp("M74,20H110V100H84Z", C2, 'opacity="0.7"') + line("M38,40V78", C3, 6, 'opacity="0.9"') + line("M26,50H102", C2, 3, 'opacity="0.6"')) +
		obj(rrect(16, 86, 96, 18, 9), C1, fillp("M70,80H120V110H80Z", C2, 'opacity="0.7"') + line("M26,92H58", C3, 4)) +
		sparkleAt(106, 26, 11, "#FFFFFF") + sparkleAt(18, 30, 7, "#FFFFFF")
	);
}
function hatSprinkle() {
	const bits = [[40, 46, 30, P.blue], [58, 32, -40, P.gold], [74, 46, 60, P.green], [92, 50, -20, P.purple], [50, 62, 80, "#FFFFFF"], [84, 68, 20, P.gold], [34, 60, -60, P.green], [66, 22, 10, "#FFFFFF"]]
		.map(([x, y, r, c]) => g(`rotate(${r} ${x} ${y})`, fillp(rrect(x - 6, y - 2.5, 12, 5, 2.5), c, `stroke="${INK}" stroke-width="1.5"`)))
		.join("");
	return toque("#FFA9CF", "#E97FB0", "#FF7FB6", bits) + sparkleAt(108, 24, 10, "#FFFFFF") + sparkleAt(14, 78, 7, "#FFFFFF");
}
function hatWasabi() {
	return halo("#96EC54") + toque("#9BEA6A", "#62BF45", "#D8FF8A", "", "#F2FFD0") + sparkleAt(108, 26, 11, "#EAFFB0") + sparkleAt(16, 34, 8, "#EAFFB0") + sparkleAt(104, 98, 6, "#EAFFB0");
}
function hatMidnight() {
	const N1 = "#3A2B63", N2 = "#241A42", V = "#B07CFF";
	const crown = "M33,90L38,24Q64,14 90,24L95,90Q64,100 33,90Z";
	return (
		halo(V, 58, 0.28) +
		obj(ell(64, 92, 54, 15), N2, elli(60, 88, 54, 15, N1)) +
		obj(crown, N1, fillp("M72,10H110V110H82Z", N2, 'opacity="0.8"') + `<path d="M20,66Q64,80 108,66V82Q64,96 20,82Z" fill="${V}"/>` + line("M44,32V58", "#6A56A0", 5)) +
		`<path d="M33,90Q64,100 95,90" fill="none" stroke="${INK}" stroke-width="5" stroke-linecap="round"/>` +
		sparkleAt(108, 30, 11, "#E4D2FF") + sparkleAt(18, 40, 8, "#E4D2FF") + sparkleAt(98, 112, 6, "#E4D2FF")
	);
}
function hatInferno() {
	const ember = fillp("M20,90H110V120H20Z", P.gold) + line("M40,100h8M58,100h12M80,100h8", "#FF6A2A", 5);
	return (
		g("translate(64 60) scale(1.06) translate(-64 -64)", ICONS.flame()) +
		g("translate(64 84) scale(0.74) translate(-64 -64)", toque("#7A1F1F", "#521212", P.gold, ember, "#FF9478")) +
		sparkleAt(110, 82, 8, P.goldH) + sparkleAt(16, 90, 7, P.goldH)
	);
}
function hatRainbow() {
	const stripes = ["#F24B3B", "#FF8E22", "#FFC93B", "#58C24A", "#4AA8F0", "#8E6FD6"].map((c, i) => `<path d="M0,${30 + i * 9}Q64,${18 + i * 9} 128,${30 + i * 9}V${39 + i * 9}Q64,${27 + i * 9} 0,${39 + i * 9}Z" fill="${c}"/>`).join("");
	return toque("#FFFFFF", P.plateS, "#FFF4E2", stripes + fillp("M84,10H124V90H92Z", "#2A1B3D", 'opacity="0.12"')) + sparkleAt(110, 22, 11) + sparkleAt(14, 30, 8) + sparkleAt(112, 100, 6);
}
function hatCrown() {
	const d = "M20,100L12,46L40,68L64,32L88,68L116,46L108,100Z";
	const gem = (x, c) => circ(x, 88, 7.5, c, `stroke="${INK}" stroke-width="3.5"`) + circ(x - 2, 86, 2.4, "#FFFFFF", 'opacity="0.8"');
	const tip = (x, y) => obj(ell(x, y, 6.5), P.goldH, "", { w: 4 });
	return (
		soft(d, P.gold, fillp("M70,20H124V110H86Z", P.goldS, 'opacity="0.55"') + fillp("M0,76H128V104H0Z", P.goldS) + line("M22,60L30,96", P.goldH, 5, 'opacity="0.9"') + gem(40, P.red) + gem(64, P.blue) + gem(88, P.red), 8) +
		tip(12, 44) + tip(64, 30) + tip(116, 44) +
		obj(star(64, 12, 10, 4.6, 5), P.goldH, "", { w: 3.5 }) + sparkleAt(100, 20, 8) + sparkleAt(26, 22, 7)
	);
}

// The Midas Toque (limited): a gold toque, a band set with jewels and a big diamond.
function hatMidas() {
	const gem = (x, y, r, c) => circ(x, y, r, c, `stroke="${INK}" stroke-width="3"`) + circ(x - r * 0.3, y - r * 0.3, r * 0.32, "#FFFFFF", 'opacity="0.85"');
	const diamond = `<path d="M52,82L58,74H70L76,82L64,98Z" fill="#9FF3FF" stroke="${INK}" stroke-width="3.5" stroke-linejoin="round"/>` +
		`<path d="M58,74L64,82L70,74M52,82H76M64,82V98" fill="none" stroke="#3FB8D8" stroke-width="2"/>` + circ(60, 79, 2.2, "#FFFFFF");
	return (
		toque(P.gold, P.goldS, P.goldS, line("M30,36C40,26 56,22 70,24", P.goldH, 6, 'opacity="0.9"'), P.goldH) +
		gem(30, 104, 6.5, P.red) + gem(46, 106, 5.5, "#3E8BFF") + gem(82, 106, 5.5, "#3FD26E") + gem(98, 104, 6.5, P.red) +
		diamond + sparkleAt(108, 22, 11, "#FFFFFF") + sparkleAt(20, 26, 8, "#FFFFFF") + sparkleAt(112, 64, 6, "#FFFFFF")
	);
}

// ------------------------------------------------------------ registry

export const ICONS2 = {
	saucer, tentacle_raw: tentacleRaw, tentacle_chopped: tentacleChopped, tentacle: tentacleCooked, slime_raw: slimeRaw, slime, starfruit, starfruit_chopped: starfruitChopped,
	dish_alien_snack: () => alienDish(["tentacle"]), dish_alien_glow: () => alienDish(["starfruit", "slime"]), dish_alien_goo: () => alienDish(["tentacle", "slime"]), dish_alien_galaxy: () => alienDish(["tentacle", "starfruit", "slime"]),
	pack_alien: packAlien, pack_zombie: packZombie, extinguisher, speech,
	hat_toque: hatToque, hat_beret: hatBeret, hat_diner: hatDiner, hat_copper: hatCopper, hat_sprinkle: hatSprinkle,
	hat_wasabi: hatWasabi, hat_midnight: hatMidnight, hat_inferno: hatInferno, hat_rainbow: hatRainbow, hat_crown: hatCrown, hat_midas: hatMidas,
	worms_raw: wormsRaw, worms, eyeball_raw: () => eyeball(false), eyeball: () => eyeball(true), brainflower, brainflower_chopped: brainflowerChopped, ghostpepper, ghostpepper_chopped: ghostpepperChopped,
	dish_zombie_stare: () => zombieDish("stare"), dish_zombie_brain: () => zombieDish("brain"), dish_zombie_boo: () => zombieDish("boo"), dish_zombie_mash: () => zombieDish("mash"),
};

// Rows of up to eight; the sheet is as tall as it needs to be.
export const GRID2 = [
	["saucer", "tentacle_raw", "tentacle_chopped", "tentacle", "slime_raw", "slime", "starfruit", "starfruit_chopped"],
	["dish_alien_snack", "dish_alien_glow", "dish_alien_goo", "dish_alien_galaxy", "pack_alien", "pack_zombie", "extinguisher", "speech"],
	["worms_raw", "worms", "eyeball_raw", "eyeball", "brainflower", "brainflower_chopped", "ghostpepper", "ghostpepper_chopped"],
	["dish_zombie_stare", "dish_zombie_brain", "dish_zombie_boo", "dish_zombie_mash", "hat_toque", "hat_beret", "hat_diner", "hat_copper"],
	["hat_sprinkle", "hat_wasabi", "hat_midnight", "hat_inferno", "hat_rainbow", "hat_crown", "hat_midas"],
];
