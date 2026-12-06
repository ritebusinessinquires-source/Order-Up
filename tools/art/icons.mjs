// Order Up! icon set. Each entry returns SVG markup for a 128x128 cell.
import { INK, P, f, ell, rrect, scallop, star, wave, fillp, line, circ, elli, g, hi, oline, obj, soft, union, ball, disc3d } from "./lib.mjs";

// ------------------------------------------------------------ ingredient parts

const BUN_TOP = "M16,68C16,36 38,20 64,20C90,20 112,36 112,68C112,75 106,79 100,79H28C22,79 16,75 16,68Z";
const seeds = (list) => list.map(([x, y, r]) => elli(x, y, 4.6, 2.9, P.seed, r)).join("");

function bunTop(inner = "") {
	return obj(
		BUN_TOP,
		P.bunS,
		fillp("M8,62C8,30 32,12 60,12C86,12 108,30 108,62C108,69 102,71 96,71H8Z", P.bun) +
			line("M29,54C32,41 42,32 55,29", P.bunH, 7) +
			seeds([[62, 40, -20], [82, 37, 25], [94, 55, 40], [72, 57, 10], [46, 60, -30]]) +
			inner,
	);
}

function bun() {
	return obj(rrect(20, 86, 88, 24, 11), P.bunS, fillp(rrect(14, 80, 88, 20, 9), P.bun)) + bunTop();
}

function patty(raw) {
	const top = raw ? P.rawP : P.patty;
	const side = raw ? P.rawPS : P.pattyS;
	const light = raw ? P.rawPH : P.pattyH;
	const marks = raw
		? elli(46, 50, 5, 2.5, light, -20) + elli(74, 46, 6, 2.5, light, 15) + elli(84, 58, 4, 2, light, -10) + elli(58, 62, 5, 2.2, light, 10) + elli(34, 60, 3.5, 2, light, 30)
		: line("M30,44L58,70", P.pattyS, 6) + line("M50,38L82,68", P.pattyS, 6) + line("M72,36L100,62", P.pattyS, 6);
	return (
		disc3d(64, 54, 47, 21, 26, top, side, marks + line("M26,48C34,40 46,36 58,35", light, 5, 'opacity="0.9"')) +
		line("M24,84C40,94 60,97 78,96", light, 4, 'opacity="0.55"')
	);
}

function lettuce() {
	return (
		obj(
			scallop(64, 66, 45, 43, 9, 1.08, 0.2),
			P.letS,
			fillp(scallop(59, 60, 45, 43, 9, 1.08, 0.2), P.let) + hi(38, 40, 10, 5, -35, 0.5),
		) +
		obj(scallop(66, 70, 29, 27, 7, 1.1, 0.5), P.let, fillp(scallop(63, 67, 29, 27, 7, 1.1, 0.5), "#9FE05E"), { w: 4 }) +
		obj(scallop(67, 72, 14, 13, 5, 1.1, 0.1), P.letH, "", { w: 4 })
	);
}

function leaf(cx, cy, rx, ry, rot, fill, shade) {
	return g(
		`rotate(${rot} ${cx} ${cy})`,
		obj(scallop(cx, cy, rx, ry, 8, 1.15, 0.3), shade, fillp(scallop(cx - 3, cy - 3, rx, ry, 8, 1.15, 0.3), fill) + line(`M${cx - rx * 0.6},${cy}Q${cx},${cy - 5} ${cx + rx * 0.6},${cy}`, P.letH, 4)),
	);
}

function lettuceChopped() {
	return leaf(50, 46, 32, 20, -18, P.letS, "#3F8F32") + leaf(80, 66, 32, 20, 22, P.let, P.letS) + leaf(52, 88, 34, 19, -4, "#9FE05E", P.let);
}

const TOMATO = "M64,35C92,25 115,44 115,70C115,96 93,113 64,113C35,113 13,96 13,70C13,44 36,25 64,35Z";
function tomatoStem(cx, cy, s = 1) {
	return (
		line(`M${cx},${cy}v${-12 * s}`, INK, 10 * s) +
		line(`M${cx},${cy}v${-12 * s}`, P.letS, 4 * s) +
		soft(star(cx, cy + 2 * s, 19 * s, 8 * s, 5), P.let, "", 6 * s)
	);
}
function tomato() {
	return (
		obj(TOMATO, P.tomS, fillp("M58,29C86,19 109,38 109,64C109,90 87,107 58,107C29,107 7,90 7,64C7,38 30,19 58,29Z", P.tom) + hi(36, 58, 11, 6, -40)) +
		tomatoStem(64, 36)
	);
}

function tomSlice(cx, cy, r) {
	let pockets = "";
	for (let i = 0; i < 4; i++) {
		const a = (i / 4) * 2 * Math.PI + 0.5;
		const px = cx + Math.cos(a) * r * 0.48;
		const py = cy + Math.sin(a) * r * 0.48;
		const deg = (a * 180) / Math.PI + 90;
		pockets += elli(px, py, r * 0.27, r * 0.19, P.tomS, deg) + elli(px - 2, py, r * 0.07, r * 0.05, P.chzH, deg) + elli(px + 3, py + 1, r * 0.07, r * 0.05, P.chzH, deg);
	}
	return obj(ell(cx, cy, r), P.tom, circ(cx, cy, r - 5.5, P.tomF) + pockets + circ(cx, cy, r * 0.14, P.tomH) + line(`M${f(cx - r * 0.62)},${f(cy - r * 0.2)}A${f(r * 0.66)},${f(r * 0.66)} 0 0 1 ${f(cx - r * 0.1)},${f(cy - r * 0.65)}`, "#FFFFFF", 3.5, 'opacity="0.45"'));
}
function tomatoChopped() {
	return tomSlice(47, 50, 31) + tomSlice(78, 77, 35);
}

function cheese() {
	const whole = "M14,76L72,31Q78,27 83,32L114,72V100Q114,107 107,107H21Q14,107 14,100Z";
	return (
		obj(
			whole,
			P.chz,
			fillp("M10,76L78,22L118,74Z", P.chzH) + elli(72, 55, 9, 5.5, P.chz, -8) + elli(52, 66, 5, 3, P.chz, -8) +
				fillp("M10,100H118V110H10Z", P.chzS) + circ(38, 92, 7.5, P.chzS) + circ(72, 88, 10, P.chzS) + circ(99, 96, 5.5, P.chzS) + circ(56, 100, 4, P.chzS),
		) + line("M14,76L114,73", INK, 4)
	);
}

function cheeseSlice(cx, cy, rot, fill, shade) {
	const s = 27;
	return g(
		`rotate(${rot} ${cx} ${cy})`,
		obj(rrect(cx - s, cy - s, 2 * s, 2 * s, 9), shade, fillp(rrect(cx - s - 4, cy - s - 4, 2 * s, 2 * s, 9), fill) + circ(cx - 9, cy - 8, 6, shade) + circ(cx + 11, cy + 4, 8, shade) + circ(cx - 6, cy + 14, 4.5, shade) + line(`M${cx - s + 7},${cy - s + 20}V${cy - s + 12}Q${cx - s + 7},${cy - s + 7} ${cx - s + 13},${cy - s + 7}H${cx - s + 22}`, P.chzH, 4)),
	);
}
function cheeseChopped() {
	return cheeseSlice(52, 52, -14, "#FFB52E", P.chzS) + cheeseSlice(76, 76, 10, P.chz, P.chzS);
}

function noodlesRaw() {
	let rows = "";
	for (let i = 0; i < 5; i++) rows += line(wave(10, 40 + i * 13, 118, 9, 6), P.ndlS, 5);
	return g("rotate(-7 64 64)", obj(rrect(16, 26, 96, 76, 18), P.ndlRaw, rows + line("M26,44V40Q26,35 31,35H44", "#FFFFFF", 5, 'opacity="0.7"')));
}

function noodles() {
	let strands = "";
	[44, 57, 70, 83, 96].forEach((y, i) => (strands += line(wave(i % 2 ? 4 : 12, y, i % 2 ? 124 : 132, 8, 6), P.ndlS, 5)));
	return obj("M13,84C13,52 37,29 64,29C91,29 115,52 115,84C115,99 99,107 64,107C29,107 13,99 13,84Z", P.ndl, strands + line("M28,60C34,46 46,38 58,36", P.ndlH, 5));
}

function mushroom() {
	const stem = "M50,60C48,80 43,96 45,104Q47,113 64,113Q81,113 83,104C85,96 80,80 78,60Z";
	const cap = "M12,62C12,34 36,15 64,15C92,15 116,34 116,62C116,73 106,76 96,73C80,68 48,68 32,73C22,76 12,73 12,62Z";
	return (
		obj(stem, P.stem, fillp("M70,60H90V116H74Z", P.stemS) + fillp("M40,60H90V74H40Z", P.stemS)) +
		obj(cap, P.mushS, fillp("M6,56C6,28 30,9 58,9C86,9 110,28 110,56C110,63 100,66 90,63C74,58 42,60 26,65C16,68 6,67 6,56Z", P.mush) + elli(46, 36, 8, 6, P.mushH, -20) + elli(74, 30, 6, 4.5, P.mushH, 10) + elli(88, 48, 7, 5, P.mushH, 30) + elli(60, 52, 5, 4, P.mushH) + elli(30, 54, 5, 4, P.mushH, -30))
	);
}

function mushSlice(tx, ty, s, rot) {
	const d = "M-30,-4C-30,-26 -14,-37 0,-37C14,-37 30,-26 30,-4C30,3 24,5 18,3L11,1L10,26Q10,35 0,35Q-10,35 -10,26L-11,1L-18,3C-24,5 -30,3 -30,-4Z";
	return g(
		`translate(${tx} ${ty}) rotate(${rot}) scale(${s})`,
		obj(d, P.stem, line("M-30,-4C-30,-26 -14,-37 0,-37C14,-37 30,-26 30,-4", P.mush, 13) + line("M-14,-4V-9M-5,-3V-10M5,-3V-10M14,-4V-9", P.stemS, 3.5) + fillp("M3,4H14V40H3Z", P.stemS, 'opacity="0.7"')),
	);
}
function mushroomChopped() {
	return mushSlice(42, 48, 0.86, -22) + mushSlice(88, 54, 0.82, 18) + mushSlice(62, 86, 0.9, -3);
}

function scallionStalk(tx, rot, forkDir) {
	const stalk = "M-8,46C-13,38 -11,28 -7,20L-6,-34Q0,-44 6,-34L7,20C11,28 13,38 8,46Q0,52 -8,46Z";
	const forkLeaf = `M-5,-8C${-4 + forkDir * 6},-24 ${forkDir * 12},-40 ${forkDir * 20},-52Q${forkDir * 25},-54 ${forkDir * 24},-48C${forkDir * 19},-34 ${forkDir * 10},-18 6,-2Z`;
	return g(
		`translate(57 71) rotate(42) translate(${tx} 2) rotate(${rot}) scale(1.0)`,
		obj(forkLeaf, P.scalS, "") +
			obj(stalk, P.scalW, fillp("M-20,-50H20V4H-20Z", P.scal) + fillp("M-20,4H20V16H-20Z", P.scalL) + fillp("M2,-50H20V60H2Z", "#000000", 'opacity="0.08"') + line("M-3,-28V-4", "#FFFFFF", 2.5, 'opacity="0.5"')) +
			line("M-4,49v5M0,50v6M4,49v5", INK, 2.5),
	);
}
function scallion() {
	return scallionStalk(-13, -5, -1) + scallionStalk(12, 4, 1);
}

function scalRing(cx, cy, r, fill = P.scal, core = P.scalL) {
	return obj(ell(cx, cy, r), fill, line(`M${f(cx - r * 0.6)},${f(cy - r * 0.25)}A${f(r * 0.7)},${f(r * 0.7)} 0 0 1 ${f(cx - r * 0.1)},${f(cy - r * 0.68)}`, "#FFFFFF", 3, 'opacity="0.55"')) + obj(ell(cx, cy, r * 0.42), core, "", { w: 3.5 });
}
function scallionChopped() {
	return scalRing(40, 42, 20) + scalRing(84, 38, 16, "#8ED46A", P.scalW) + scalRing(66, 78, 22, P.scal) + scalRing(28, 88, 14, "#8ED46A", P.scalW) + scalRing(100, 84, 16, P.scalS, P.scalL);
}

const EGG = "M64,13C88,13 105,52 105,77C105,101 87,115 64,115C41,115 23,101 23,77C23,52 40,13 64,13Z";
function egg() {
	return g("rotate(-12 64 64)", obj(EGG, P.eggS, fillp("M58,7C82,7 99,46 99,71C99,95 81,109 58,109C35,109 17,95 17,71C17,46 34,7 58,7Z", P.egg) + hi(46, 46, 9, 15, 18, 0.7)));
}
function eggHalf(tx, ty, s, rot) {
	return g(
		`translate(${tx} ${ty}) rotate(${rot}) scale(${s}) translate(-64 -64)`,
		obj(EGG, P.eggWS, fillp("M60,9C84,9 101,48 101,73C101,97 83,111 60,111C37,111 19,97 19,73C19,48 36,9 60,9Z", P.eggW)) +
			obj(ell(64, 76, 24), P.yolk, circ(64, 76, 24, P.yolk) + hi(55, 66, 7, 4, -30, 0.7), { w: 4.5 }),
	);
}
function eggCooked() {
	return eggHalf(44, 54, 0.66, -22) + eggHalf(82, 74, 0.72, 16);
}

function tortilla() {
	return obj(
		ell(64, 64, 50, 49),
		P.tortS,
		circ(60, 60, 50, P.tort) + elli(44, 46, 9, 6, P.tortS, -25) + elli(80, 40, 6, 4.5, P.tortS, 20) + elli(88, 72, 10, 6.5, P.tortS, 50) + elli(56, 82, 8, 5, P.tortS, 10) + elli(34, 72, 4.5, 3.5, P.tortS) + elli(66, 60, 4, 3, P.tortS) +
			circ(70, 30, 2, P.tortH) + circ(40, 60, 2, P.tortH) + circ(74, 90, 2, P.tortH) + line("M24,50C30,34 44,24 60,22", P.tortH, 5),
	);
}

function steakRaw() {
	const d = "M20,62C14,38 34,20 58,22C70,23 78,30 88,32C104,36 114,50 110,70C106,92 88,108 62,106C40,104 25,86 20,62Z";
	return obj(
		d,
		P.stkS,
		fillp("M14,56C8,32 28,14 52,16C64,17 72,24 82,26C98,30 108,44 104,64C100,86 82,102 56,100C34,98 19,80 14,56Z", P.stk) +
			line("M22,66C16,40 36,22 58,24C70,25 78,32 88,34", P.fat, 11) +
			line("M44,58C54,52 62,60 72,56", P.fat, 4) + line("M50,80C60,76 70,84 82,78", P.fat, 4) +
			hi(42, 46, 8, 4, -30, 0.4),
	) + obj(ell(88, 56, 9, 8), P.cream, "", { w: 4 });
}

function strip(cx, cy, rot, fill, shade, detail) {
	return g(`rotate(${rot} ${cx} ${cy})`, obj(rrect(cx - 12, cy - 38, 24, 76, 11), shade, fillp(rrect(cx - 16, cy - 42, 24, 76, 11), fill) + detail(cx, cy)));
}
function steakChopped() {
	const d = (cx, cy) => line(`M${cx - 4},${cy - 24}C${cx + 2},${cy - 8} ${cx - 6},${cy + 6} ${cx},${cy + 24}`, P.fat, 4) + line(`M${cx - 6},${cy - 30}v10`, P.stkH, 3.5);
	return strip(36, 66, -14, P.stk, P.stkS, d) + strip(64, 62, 0, P.stk, P.stkS, d) + strip(92, 66, 14, P.stk, P.stkS, d);
}
function steakCooked() {
	const d = (cx, cy) => line(`M${cx - 14},${cy - 20}l28,10M${cx - 14},${cy - 2}l28,10M${cx - 14},${cy + 16}l28,10`, P.stkCS, 5) + line(`M${cx - 6},${cy - 31}v8`, P.stkCH, 3.5);
	return strip(36, 66, -14, P.stkC, P.pattyS, d) + strip(64, 62, 0, P.stkC, P.pattyS, d) + strip(92, 66, 14, P.stkC, P.pattyS, d);
}

function pepper() {
	const body = "M64,38C76,27 104,31 108,55C112,79 100,111 84,113C76,114 70,109 64,109C58,109 52,114 44,113C28,111 16,79 20,55C24,31 52,27 64,38Z";
	return (
		obj(body, P.pepS, fillp("M58,32C70,21 98,25 102,49C106,73 94,105 78,107C70,108 64,103 58,103C52,103 46,108 38,107C22,105 10,73 14,49C18,25 46,21 58,32Z", P.pep) + line("M63,42C59,62 59,90 63,107", P.pepS, 4) + hi(36, 58, 7, 14, 12, 0.5)) +
		obj("M57,38C56,26 59,17 66,11Q70,9 74,13L76,17C71,22 71,30 71,38Q64,42 57,38Z", P.let, fillp("M66,8H80V44H66Z", P.letS))
	);
}

function pepRing(cx, cy, r, rot) {
	const d = scallop(cx, cy, r, r * 0.94, 4, 1.22, rot) + scallop(cx, cy, r * 0.52, r * 0.48, 4, 1.22, rot);
	return obj(d, P.pep, line(`M${f(cx - r * 0.78)},${f(cy - r * 0.2)}A${f(r * 0.8)},${f(r * 0.8)} 0 0 1 ${f(cx - r * 0.2)},${f(cy - r * 0.78)}`, P.pepH, 4.5) + line(`M${f(cx + r * 0.25)},${f(cy + r * 0.8)}A${f(r * 0.84)},${f(r * 0.84)} 0 0 0 ${f(cx + r * 0.8)},${f(cy + r * 0.25)}`, P.pepS, 5), { evenodd: true });
}
function pepperChopped() {
	return pepRing(46, 48, 31, 0.3) + pepRing(82, 80, 33, 0.9);
}

function burnt() {
	const lump = "M20,94C14,76 28,60 44,62C50,50 76,48 84,60C100,58 114,74 108,94C104,108 86,112 64,112C42,112 24,108 20,94Z";
	return (
		oline("M46,46C38,36 54,30 46,16", P.smoke, 6) +
		oline("M80,42C72,32 88,26 80,12", P.smoke, 6) +
		obj(lump, P.burntS, fillp("M14,88C8,70 22,54 38,56C44,44 70,42 78,54C94,52 108,68 102,88C98,102 80,106 58,106C36,106 18,102 14,88Z", P.burnt) + line("M36,78l10,8l-4,10M70,70l8,10l12,-2M56,92l10,-6", P.burntH, 4) + circ(50, 74, 3, P.pep) + circ(86, 90, 2.5, P.pep) + circ(66, 98, 2, P.red))
	);
}

// ------------------------------------------------------------ dishes

function frill(y, x0, x1, n, fill, shade) {
	const step = (x1 - x0) / n;
	let d = `M${x0 + 4},${y}H${x1 - 4}Q${x1},${y} ${x1},${y + 5}`;
	for (let i = 0; i < n; i++) d += `a${f(step / 2)},${f(step / 2.6)} 0 0 1 ${f(-step)},0`;
	d += `Q${x0},${y} ${x0 + 4},${y}Z`;
	return obj(d, fill, fillp(`M${x0},${y + 9}H${x1}V${y + 30}H${x0}Z`, shade, 'opacity="0.55"') + line(`M${x0 + 12},${y + 5}h16`, P.letH, 3.5));
}

function burger(layers) {
	// layers bottom -> top between the buns
	const H = { patty: 17, lettuce: 10, tomato: 12, cheese: 8 };
	const domeH = layers.length >= 3 ? 38 : layers.length === 2 ? 44 : 50;
	const bunB = layers.length >= 3 ? 18 : 20;
	let total = bunB + domeH;
	for (const l of layers) total += H[l] - 2;
	let y = 64 + total / 2; // bottom of stack
	let out = "";
	y -= bunB;
	out += obj(rrect(22, y, 84, bunB, 9), P.bunS, fillp(rrect(16, y - 5, 84, bunB, 9), P.bun));
	for (const l of layers) {
		y -= H[l] - 2;
		if (l === "patty") out += obj(rrect(16, y, 96, H[l], 8.5), P.pattyS, fillp(rrect(10, y - 5, 96, H[l], 8.5), P.patty) + line(`M26,${y + 6}h14`, P.pattyH, 3.5));
		if (l === "lettuce") out += frill(y, 9, 119, 5, P.let, P.letS);
		if (l === "tomato") out += obj(rrect(17, y, 94, H[l], 6), P.tomS, fillp(rrect(11, y - 4, 94, H[l], 6), P.tom) + line(`M28,${y + 4.5}h12`, P.tomH, 3.5));
		if (l === "cheese") out += obj(`M14,${y}H114V${y + 5}L98,${y + 14}L84,${y + 5}H14Z`, P.chz, "");
	}
	out += bunDome(y + 3, domeH);
	return out;
}
function bunDome(bottomY, h) {
	const top = bottomY - h;
	const d = `M16,${f(bottomY - 11)}C16,${f(top + h * 0.28)} 38,${f(top)} 64,${f(top)}C90,${f(top)} 112,${f(top + h * 0.28)} 112,${f(bottomY - 11)}C112,${f(bottomY - 4)} 106,${f(bottomY)} 100,${f(bottomY)}H28C22,${f(bottomY)} 16,${f(bottomY - 4)} 16,${f(bottomY - 11)}Z`;
	const m = top + h * 0.5;
	return obj(
		d,
		P.bunS,
		fillp(`M8,${f(bottomY - 17)}C8,${f(top + h * 0.2)} 32,${f(top - 8)} 60,${f(top - 8)}C86,${f(top - 8)} 108,${f(top + h * 0.2)} 108,${f(bottomY - 17)}C108,${f(bottomY - 10)} 102,${f(bottomY - 8)} 96,${f(bottomY - 8)}H8Z`, P.bun) +
			line(`M29,${f(m + 4)}C32,${f(m - 6)} 42,${f(top + h * 0.2)} 55,${f(top + h * 0.15)}`, P.bunH, 6) +
			seeds([[64, m - h * 0.12, -20], [84, m - h * 0.1, 25], [94, m + h * 0.2, 40], [74, m + h * 0.22, 10], [48, m + h * 0.26, -30]]),
	);
}

function plate34(cx, cy, rx, ry) {
	return obj(ell(cx, cy, rx, ry), P.plateS, elli(cx - 2, cy - 3, rx, ry, P.plate)) + line(ell(cx, cy - 1, rx * 0.66, ry * 0.58), P.plateS, 3);
}

function salad() {
	return (
		plate34(64, 92, 52, 18) +
		obj(scallop(64, 62, 41, 30, 8, 1.1, 0.25), P.letS, fillp(scallop(60, 58, 41, 30, 8, 1.1, 0.25), P.let) + line("M34,58C42,44 54,40 64,40", P.letH, 5) + line("M52,76C62,70 76,70 88,76", P.letS, 4)) +
		tomSlice(47, 60, 15) + tomSlice(82, 54, 17) + scalRingless(66, 78)
	);
}
function scalRingless(cx, cy) {
	return obj(scallop(cx, cy, 13, 9, 6, 1.15, 0.1), "#9FE05E", "", { w: 4 });
}

function bowl34(content = "", dirty = false) {
	const body = "M12,56A52,15 0 0 1 116,56C116,88 99,109 80,109H48C29,109 12,88 12,56Z";
	return (
		obj(
			body,
			P.bowlS,
			fillp("M6,50A52,15 0 0 1 110,50C110,82 93,103 74,103H42C23,103 6,82 6,50Z", P.bowl) +
				line("M14,80C40,92 88,92 114,80", P.bowlH, 6) +
				line("M22,66C24,76 28,84 34,90", "#FFFFFF", 5, 'opacity="0.45"') +
				elli(64, 56, 52, 15, P.bowlIn) + elli(64, 60, 44, 10, P.bowlInS) +
				(dirty ? elli(48, 58, 12, 4, P.dirt) + elli(80, 60, 9, 3.5, P.dirtS) + fillp("M92,70c0,10 -6,14 -6,22a6,6 0 0 0 12,0c0,-8 -6,-12 -6,-22Z", P.dirt) + fillp("M36,74c0,7 -4,10 -4,15a4,4 0 0 0 8,0c0,-5 -4,-8 -4,-15Z", P.dirtS) : ""),
		) +
		content +
		line("M12,56A52,15 0 0 0 116,56", INK, 4.5)
	);
}

function noodleMound(toppings) {
	const d = "M22,57C22,34 44,20 64,20C84,20 106,34 106,57A42,11 0 0 1 22,57Z";
	return obj(d, P.ndl, line("M30,56C32,40 48,30 64,30C80,30 96,40 98,56", P.ndlS, 4.5) + line("M44,60C46,48 56,42 64,42C72,42 82,48 84,60", P.ndlS, 4.5) + line("M30,42C36,32 46,26 56,25", P.ndlH, 4.5)) + toppings;
}
const tScal = (cx, cy, r = 7.5) => obj(ell(cx, cy, r), P.scal, circ(cx, cy, r * 0.4, P.scalL), { w: 3.5 });
const tMush = (tx, ty, rot) => g(`translate(${tx} ${ty}) rotate(${rot}) scale(0.36)`, obj("M-30,-4C-30,-26 -14,-37 0,-37C14,-37 30,-26 30,-4C30,3 24,5 18,3L11,1L10,26Q10,35 0,35Q-10,35 -10,26L-11,1L-18,3C-24,5 -30,3 -30,-4Z", P.stem, line("M-30,-4C-30,-26 -14,-37 0,-37C14,-37 30,-26 30,-4", P.mush, 16), { w: 10 }));
const tEgg = (tx, ty, s, rot) => g(`translate(${tx} ${ty}) rotate(${rot}) scale(${s}) translate(-64 -64)`, obj(EGG, P.eggW, fillp("M96,20H120V120H70Z", P.eggWS, 'opacity="0.6"'), { w: 6 / s }) + obj(ell(64, 76, 25), P.yolk, hi(55, 66, 8, 5, -30, 0.7), { w: 4 / s }));

function bowlDish(kind) {
	let tops = "";
	if (kind === "classic") tops = tScal(48, 40, 8.5) + tScal(70, 32, 9) + tScal(84, 46, 8) + tScal(62, 50, 7);
	if (kind === "forest") tops = tMush(46, 40, -20) + tMush(84, 42, 22) + tScal(64, 32, 8) + tScal(64, 50, 7.5);
	if (kind === "sunrise") tops = tEgg(52, 38, 0.36, -20) + tScal(82, 36, 8.5) + tScal(88, 50, 7) + tScal(72, 50, 7);
	if (kind === "loaded") tops = tEgg(46, 38, 0.34, -22) + tMush(82, 36, 20) + tScal(66, 28, 7.5) + tScal(66, 50, 7.5) + tScal(92, 52, 6.5);
	return bowl34(noodleMound(tops));
}

function taco(fill) {
	// fill: array of filling kinds placed along the opening arc
	const kinds = {
		steak: (x, y, a) => g(`rotate(${a} ${x} ${y})`, obj(rrect(x - 13, y - 11, 26, 22, 8), P.stkC, line(`M${x - 6},${y - 4}h12`, P.stkCS, 3.5) + line(`M${x - 7},${y - 8}h6`, P.stkCH, 3), { w: 4.5 })),
		pepper: (x, y, a) => g(`rotate(${a} ${x} ${y})`, obj(rrect(x - 8, y - 15, 16, 30, 8), P.pep, line(`M${x - 3},${y - 9}v8`, P.pepH, 3.5), { w: 4.5 })),
		cheese: (x, y, a) => g(`rotate(${a} ${x} ${y})`, obj(`M${x - 13},${y + 10}L${x},${y - 15}L${x + 13},${y + 10}Z`, P.chz, circ(x, y + 3, 3, P.chzS), { w: 4.5 })),
		tomato: (x, y) => obj(ell(x, y, 12.5), P.tom, circ(x - 3, y - 3, 4.5, P.tomH), { w: 4.5 }),
	};
	const cx = 66, cy = 100, R = 51;
	let bits = "";
	const n = 6;
	for (let i = 0; i < n; i++) {
		const a = Math.PI * (1.13 + (0.74 * i) / (n - 1));
		const x = cx + Math.cos(a) * R * 1.02;
		const y = cy + Math.sin(a) * R;
		const kind = fill[i % fill.length];
		bits += kinds[kind](f(x), f(y), f((a * 180) / Math.PI + 90));
	}
	const back = "M14,98C14,64 38,38 68,38C98,38 122,64 122,98Z";
	const front = "M8,104C8,76 30,58 58,58C86,58 108,76 108,104C108,110 103,113 97,113H19C13,113 8,110 8,104Z";
	return g(
		"translate(64 70) scale(0.9) translate(-64 -70) rotate(-9 64 76) translate(1 -3)",
		obj(back, P.tortS, fillp("M24,98C24,70 44,48 68,48C92,48 112,70 112,98Z", "#C99A55")) +
			bits +
			obj(front, P.tortS, fillp("M2,98C2,70 24,52 52,52C80,52 102,70 102,98C102,104 97,107 91,107H2Z", P.tort) + elli(40, 86, 7, 5, P.tortS, -20) + elli(72, 80, 5, 4, P.tortS, 20) + elli(58, 98, 6, 4, P.tortS) + elli(86, 96, 4, 3, P.tortS) + line("M18,92C22,78 32,68 46,64", P.tortH, 5)),
	);
}

function plateTop(dirty) {
	return (
		obj(
			ell(64, 64, 50),
			P.plateS,
			circ(60, 60, 50, P.plate) + line(ell(64, 64, 32), P.plateS, 4) + line("M26,52C30,38 40,28 54,24", "#FFFFFF", 5) +
				(dirty ? elli(52, 58, 15, 9, P.dirt, -20) + elli(80, 74, 11, 7, P.dirtS, 30) + elli(62, 86, 7, 4, P.dirt, 10) + circ(84, 48, 3.5, P.dirtS) + circ(40, 80, 3, P.dirtS) + circ(72, 44, 2.5, P.dirt) + line("M44,54q6,-5 12,0", "#D9B080", 3) : ""),
		) + (dirty ? "" : sparkleAt(98, 28, 15))
	);
}

function sparkleAt(cx, cy, r, fill = "#FFE566") {
	const k = r * 0.22;
	const d = `M${cx},${cy - r}C${cx + k},${cy - k} ${cx + k},${cy - k} ${cx + r},${cy}C${cx + k},${cy + k} ${cx + k},${cy + k} ${cx},${cy + r}C${cx - k},${cy + k} ${cx - k},${cy + k} ${cx - r},${cy}C${cx - k},${cy - k} ${cx - k},${cy - k} ${cx},${cy - r}Z`;
	return obj(d, fill, "", { w: Math.min(6, r * 0.34) });
}

// ------------------------------------------------------------ UI glyphs

function coin() {
	return (
		obj(ell(64, 70, 46), P.goldS, "") +
		obj(ell(64, 61, 46), P.gold, circ(64, 61, 34, P.goldH) + circ(66, 63, 34, P.gold) + line(ell(64, 61, 34), P.goldS, 4) + fillp(star(64, 62, 19, 8.5, 5), P.goldS, `stroke="${P.goldS}" stroke-width="5" stroke-linejoin="round"`) + line("M30,50C34,36 46,26 60,24", "#FFFFFF", 5, 'opacity="0.7"'))
	);
}

function flame() {
	const outer = "M64,11C70,34 101,46 101,78C101,101 85,116 64,116C43,116 27,101 27,78C27,62 37,54 41,41C47,49 50,56 54,58C52,40 56,24 64,11Z";
	return obj(outer, "#FF6A2A", fillp("M90,40H110V120H76Z", "#E8481C", 'opacity="0.55"') + fillp("M64,58C68,71 83,78 83,93C83,105 75,112 64,112C53,112 45,105 45,93C45,83 53,77 55,68C59,72 62,70 64,58Z", P.gold) + fillp("M64,84C66,91 72,94 72,101C72,107 68,110 64,110C60,110 56,107 56,101C56,96 60,93 64,84Z", P.goldH) + line("M38,74C38,66 42,60 46,54", "#FFB07A", 4.5));
}

function clock() {
	return (
		obj(rrect(55, 9, 18, 16, 5), P.redS, "") +
		g("rotate(40 64 66)", obj(rrect(58, 12, 12, 14, 4), P.redS, "")) +
		obj(ell(64, 68, 46), P.redS, circ(61, 65, 46, P.red) + circ(64, 68, 35, P.cream) + circ(66, 70, 35, P.cream) + line(ell(64, 68, 35), P.creamS, 3) + line("M64,38v6M64,92v6M34,68h6M88,68h6", P.greyS, 4) + line("M30,48C36,36 46,29 58,27", "#FFFFFF", 5, 'opacity="0.6"')) +
		line("M64,68V46", INK, 6.5) + line("M64,68L80,76", INK, 6.5) + circ(64, 68, 5, P.red) + line(ell(64, 68, 5), INK, 3)
	);
}

function starIcon(full) {
	const d = star(64, 67, 49, 23, 5);
	return full
		? soft(d, P.gold, fillp("M64,67L130,40V130H20Z", P.goldS, 'opacity="0.55"') + line("M42,52L54,34", "#FFFFFF", 6, 'opacity="0.75"') + line("M34,64L38,58", "#FFFFFF", 6, 'opacity="0.75"'), 10)
		: soft(d, P.grey, fillp(star(64, 68, 30, 14, 5), P.greyS, `stroke="${P.greyS}" stroke-width="8" stroke-linejoin="round"`), 10);
}

function bell() {
	return (
		obj(rrect(57, 14, 14, 22, 6), P.goldS, fillp(rrect(55, 12, 12, 22, 6), P.gold)) +
		obj("M22,86C22,54 40,35 64,35C88,35 106,54 106,86Z", P.goldS, fillp("M16,82C16,50 34,29 58,29C82,29 100,50 100,82V90H16Z", P.gold) + line("M34,74C36,58 44,48 56,44", P.goldH, 7)) +
		obj(rrect(11, 84, 106, 22, 10), P.darkS, fillp(rrect(11, 80, 100, 16, 8), P.dark) + line("M24,91H52", P.darkH, 4))
	);
}

function knife() {
	return g(
		"rotate(42 64 64) translate(64 62) scale(1.12)",
		obj("M-9,-54C12,-42 17,-10 15,22H-9Z", P.steelS, fillp("M-15,-60C4,-48 9,-10 8,28H-15Z", P.steel) + line("M-3,-36V10", "#FFFFFF", 4, 'opacity="0.9"')) +
			obj(rrect(-11, 22, 24, 34, 8), P.woodS, fillp(rrect(-15, 18, 24, 34, 8), P.wood) + circ(1, 32, 2.6, INK) + circ(1, 45, 2.6, INK)),
	);
}

function pan() {
	return (
		g("rotate(-42 92 44)", obj(rrect(84, 34, 44, 17, 8), P.woodS, fillp(rrect(84, 30, 44, 15, 7), P.wood))) +
		obj(ell(54, 70, 42, 37), P.darkS, elli(52, 67, 42, 37, P.dark) + elli(54, 71, 31, 27, P.darkS) + elli(56, 74, 31, 27, "#5B546B") + line("M22,58C26,46 36,38 48,35", P.darkH, 5))
	);
}

function pot() {
	return (
		obj(rrect(6, 58, 22, 13, 6), P.darkS, "") + obj(rrect(100, 58, 22, 13, 6), P.darkS, "") +
		obj("M20,50H108V98Q108,112 94,112H34Q20,112 20,98Z", P.blueS, fillp("M14,44H100V92Q100,106 86,106H28Q14,106 14,92Z", P.blue) + line("M32,62V92", P.blueH, 6)) +
		obj("M16,52C16,38 38,30 64,30C90,30 112,38 112,52Q112,56 106,56H22Q16,56 16,52Z", P.steelS, fillp("M10,48C10,34 32,24 58,24C84,24 106,32 106,46Q106,50 100,50H10Z", P.steel) + line("M32,44C38,38 48,35 58,34", "#FFFFFF", 4.5)) +
		obj(ell(64, 22, 9, 8), P.dark, hi(61, 19, 3, 2, -30, 0.5))
	);
}

function hand() {
	const parts = [
		{ d: rrect(36, 60, 56, 46, 18) },
		{ d: rrect(36, 28, 13.5, 50, 6.75) },
		{ d: rrect(50.5, 16, 13.5, 60, 6.75) },
		{ d: rrect(65, 19, 13.5, 58, 6.75) },
		{ d: rrect(79.5, 30, 12.5, 48, 6.25) },
		{ d: rrect(0, 0, 15, 40, 7.5), t: "translate(15 58) rotate(-38)" },
	];
	return (
		union(parts, P.cream, fillp("M82,10H110V120H70Z", P.creamS, 'opacity="0.75"') + line("M50,74V64M64.5,72V62M79,74V64", P.creamS, 3.5) + line("M43,36V52", "#FFFFFF", 4)) +
		obj(rrect(38, 100, 52, 16, 7), P.blueS, fillp(rrect(34, 96, 52, 14, 6), P.blue))
	);
}

function dash() {
	const cloud = [{ d: ell(84, 62, 26) }, { d: ell(59, 74, 18) }, { d: ell(101, 80, 14) }, { d: ell(78, 86, 18) }];
	return (
		oline("M18,44H40", "#FFFFFF", 6) + oline("M14,66H32", "#FFFFFF", 6) + oline("M20,88H38", "#FFFFFF", 6) +
		union(cloud, "#FFFFFF", fillp("M40,84C60,100 100,100 122,76V120H40Z", P.plateS) + line("M64,52C68,44 76,40 84,40", P.plateS, 0))
	);
}

function bubble(cx, cy, r) {
	return obj(ell(cx, cy, r), "#8FD4F2", circ(cx - r * 0.1, cy - r * 0.1, r, "#C4ECFB") + line(`M${f(cx - r * 0.55)},${f(cy - r * 0.1)}A${f(r * 0.6)},${f(r * 0.6)} 0 0 1 ${f(cx - r * 0.1)},${f(cy - r * 0.58)}`, "#FFFFFF", Math.max(3, r * 0.2)) + circ(cx + r * 0.4, cy + r * 0.42, r * 0.12, "#FFFFFF"));
}
function bubbles() {
	return bubble(50, 74, 34) + bubble(92, 40, 21) + bubble(98, 92, 13) + sparkleAt(30, 28, 13, "#FFFFFF");
}

function trash() {
	return (
		obj(rrect(50, 14, 28, 18, 6), P.greyS, "") +
		obj("M30,44H98L92,108Q91,115 84,115H44Q37,115 36,108Z", P.greyS, fillp("M24,40H90L84,104Q83,111 76,111H38Q31,111 30,104Z", P.grey) + line("M50,58L52,98M64,58V98M78,58L76,98", P.greyS, 5)) +
		obj(rrect(20, 28, 88, 18, 8), P.greyS, fillp(rrect(16, 25, 88, 14, 7), P.greyH))
	);
}

function warning() {
	return soft("M64,18L113,104H15Z", P.gold, fillp("M64,18L130,60V130H40Z", P.goldS, 'opacity="0.45"') + line("M40,74L56,46", "#FFFFFF", 5, 'opacity="0.6"'), 12) + fillp(rrect(57.5, 44, 13, 34, 6.5), INK) + circ(64, 91, 7.5, INK);
}

function check() {
	return ball(64, 64, 49, 49, P.green, P.greenS) + line("M40,66L57,83L90,46", INK, 23) + line("M40,66L57,83L90,46", "#FFFFFF", 11);
}
function cross() {
	return ball(64, 64, 49, 49, P.red, P.redS) + line("M44,44L84,84M84,44L44,84", INK, 23) + line("M44,44L84,84M84,44L44,84", "#FFFFFF", 11);
}

function music(on) {
	const fill = on ? P.purple : P.grey;
	const shade = on ? P.purpleS : P.greyS;
	const parts = [
		{ d: rrect(45, 26, 11, 64, 3) },
		{ d: rrect(91, 16, 11, 64, 3) },
		{ d: "M45,24L102,13V34L45,45Z" },
		{ d: ell(37, 91, 17, 13), t: "rotate(-18 37 91)" },
		{ d: ell(83, 81, 17, 13), t: "rotate(-18 83 81)" },
	];
	let out = union(parts, fill, fillp("M45,37L102,26V34L45,45Z", shade) + elli(40, 95, 15, 10, shade, -18, 'opacity="0.6"') + elli(86, 85, 15, 10, shade, -18, 'opacity="0.6"') + line("M30,86q4,-5 9,-5", "#FFFFFF", 3.5, 'opacity="0.7"') + line("M76,76q4,-5 9,-5", "#FFFFFF", 3.5, 'opacity="0.7"'));
	if (!on) out += line("M22,22L106,106", INK, 20) + line("M22,22L106,106", P.red, 9);
	return out;
}

function chefHat() {
	const parts = [{ d: ell(36, 50, 23) }, { d: ell(64, 38, 27) }, { d: ell(92, 50, 23) }, { d: "M35,56H93V101Q93,110 84,110H44Q35,110 35,101Z" }];
	return union(parts, "#FFFFFF", fillp("M76,10H124V120H84Z", P.plateS, 'opacity="0.8"') + fillp("M20,90H110V120H20Z", P.plateS) + line("M35,90H93", P.greyS, 3.5) + line("M52,66V82M64,62V82M76,66V82", P.plateS, 4.5) + line("M22,44C24,36 30,32 36,31", "#FFFFFF", 4));
}

function arrowRight() {
	return soft("M17,48H64V25L113,64L64,103V80H17Z", P.gold, fillp("M10,66H120V110H10Z", P.goldS, 'opacity="0.6"') + line("M26,56H58", "#FFFFFF", 5, 'opacity="0.7"'), 10);
}

function lock() {
	return (
		line("M42,60V44a22,22 0 0 1 44,0V60", INK, 22) + line("M42,60V44a22,22 0 0 1 44,0V60", P.steel, 10) +
		obj(rrect(25, 56, 78, 58, 15), P.goldS, fillp(rrect(19, 50, 78, 58, 15), P.gold) + line("M35,72V66Q35,61 40,61H52", "#FFFFFF", 5, 'opacity="0.7"')) +
		circ(64, 80, 8.5, INK) + fillp(rrect(59.5, 82, 9, 20, 4), INK)
	);
}

function bust(tx, ty, s, fill, shade) {
	const parts = [{ d: ell(0, -8, 19) }, { d: "M-29,46C-29,22 -15,13 0,13C15,13 29,22 29,46Q29,50 25,50H-25Q-29,50 -29,46Z" }];
	return g(`translate(${tx} ${ty}) scale(${s})`, union(parts, fill, fillp("M6,-40H40V60H14Z", shade, 'opacity="0.7"') + line("M-10,-16q3,-6 9,-8", "#FFFFFF", 4, 'opacity="0.6"')));
}
function players() {
	return bust(86, 56, 0.98, P.blue, P.blueS) + bust(46, 62, 1.12, P.gold, P.goldS);
}

function trophy() {
	return (
		line("M36,30H22C20,50 30,58 40,60", INK, 19) + line("M36,30H22C20,50 30,58 40,60", P.goldS, 7) +
		line("M92,30H106C108,50 98,58 88,60", INK, 19) + line("M92,30H106C108,50 98,58 88,60", P.goldS, 7) +
		obj(rrect(57, 74, 14, 22, 2), P.goldS, "") +
		obj(rrect(38, 94, 52, 19, 7), P.darkS, fillp(rrect(34, 91, 52, 14, 6), P.dark)) +
		obj("M33,17H95V44C95,66 81,79 64,79C47,79 33,66 33,44Z", P.goldS, fillp("M27,11H87V40C87,62 73,75 56,75C39,75 27,62 27,40Z", P.gold) + fillp(star(64, 43, 15, 6.5, 5), P.goldH, `stroke="${P.goldH}" stroke-width="4" stroke-linejoin="round"`) + line("M43,26V44", "#FFFFFF", 5, 'opacity="0.7"'))
	);
}

function sparkle() {
	return sparkleAt(56, 68, 46, "#FFE566") + fillp("M56,46C58,60 62,64 78,68C62,72 58,76 56,90C54,76 50,72 34,68C50,64 54,60 56,46Z", "#FFFFFF") + sparkleAt(102, 28, 16, "#FFFFFF");
}

// ------------------------------------------------------------ gadgets

function spray() {
	const C = "#35C6D6", CS = "#1E97AD", CH = "#A9F0F4";
	const body = "M18,80C18,66 32,64 36,54H62C66,64 80,66 80,80V102Q80,116 66,116H32Q18,116 18,102Z";
	return (
		oline("M60,42C70,44 81,47 85,58", P.gold, 6) +
		obj(rrect(70, 20, 19, 15, 4), P.darkS, fillp(rrect(68, 18, 19, 11, 4), P.dark)) +
		obj(rrect(37, 38, 24, 20, 4), P.steelS, fillp(rrect(33, 36, 20, 24, 4), P.steel)) +
		obj(body, CS, fillp(body, C, 'transform="translate(-6 -5)"') + fillp(rrect(27, 76, 38, 27, 8), "#FFFFFF") + fillp(star(46, 89.5, 10, 4.5, 4), P.gold, `stroke="${P.gold}" stroke-width="3" stroke-linejoin="round"`) + line("M27,84C27,74 34,70 39,66", CH, 5)) +
		obj("M22,30Q22,14 38,14H62Q76,14 76,28V38Q76,42 72,42H26Q22,42 22,38Z", P.redS, fillp("M16,26Q16,10 32,10H56Q70,10 70,24V32Q70,36 66,36H16Z", P.red) + line("M32,24Q33,20 38,20H50", P.redH, 4.5)) +
		bubble(106, 28, 10) + bubble(113, 9, 5) + sparkleAt(108, 62, 11, "#FFFFFF")
	);
}

function cat() {
	const PINK = "#FF8FA3";
	const lower = [
		{ d: ell(54, 90, 32, 25) },
		{ d: rrect(0, 0, 23, 60, 11.5), t: "translate(89 22) rotate(8)" },
		{ d: ell(37, 109, 14, 8) },
		{ d: ell(71, 109, 14, 8) },
	];
	const head = [
		{ d: ell(52, 44, 35, 28) },
		{ d: "M19,40L22,9L48,20Z" },
		{ d: "M85,40L82,9L56,20Z" },
	];
	const collar = "M22,71Q52,86 84,70";
	return (
		union(
			lower,
			P.gold,
			fillp("M72,60H130V130H40Z", P.goldS, 'opacity="0.8"') + fillp(rrect(0, 0, 9, 60, 4), P.goldS, 'transform="translate(103 22) rotate(8)" opacity="0.8"') +
				elli(53, 96, 17, 14, P.cream) + line("M37,104v6M71,104v6", P.goldS, 3) +
				elli(98, 36, 6, 7, PINK, 8) + line("M93,25v5M99,24v5", P.goldS, 3) +
				line(collar, INK, 16) + line(collar, P.red, 8),
		) +
		union(
			head,
			P.gold,
			fillp("M70,0H130V80H58Z", P.goldS, 'opacity="0.7"') +
				fillp("M26,34L27,17L41,23Z", P.red, `stroke="${P.red}" stroke-width="3" stroke-linejoin="round"`) + fillp("M78,34L77,17L63,23Z", P.red, `stroke="${P.red}" stroke-width="3" stroke-linejoin="round"`) +
				elli(30, 54, 6, 4, PINK, 0, 'opacity="0.85"') + elli(74, 54, 6, 4, PINK, 0, 'opacity="0.85"') +
				line("M26,36C29,28 36,24 44,23", "#FFFFFF", 4, 'opacity="0.7"'),
		) +
		line("M32,47q7,-9 14,0M58,47q7,-9 14,0", INK, 4.5) +
		elli(52, 53, 3.6, 2.6, INK) + line("M45,57q3.5,5 7,0q3.5,5 7,0", INK, 3.5) +
		obj(ell(52, 80, 9), P.goldS, circ(50.5, 78.5, 9, P.goldH) + line("M47,80h10", P.goldS, 3), { w: 4.5 })
	);
}

function chicken() {
	const Y = "#FFE04A", YS = "#F0AE1E", YH = "#FFF6B0";
	const parts = [
		{ d: ell(0, -36, 17, 16) },
		{ d: rrect(-9, -40, 18, 42, 9) },
		{ d: ell(0, 14, 23, 24) },
		{ d: rrect(-14, 30, 8, 19, 4), t: "rotate(8 -10 30)" },
		{ d: rrect(6, 30, 8, 19, 4), t: "rotate(-8 10 30)" },
	];
	const comb = [{ d: ell(-10, -52, 7) }, { d: ell(0, -58, 8) }, { d: ell(10, -52, 7) }];
	const foot = (x, rot) => g(`translate(${x} 49) rotate(${rot})`, obj("M0,-5L11,6Q12,10 7,10H-7Q-12,10 -11,6Z", P.pep, fillp("M3,-6H14V12H5Z", P.pepS), { w: 5 }));
	return g(
		"translate(60 63) rotate(38)",
		union(comb, P.red, fillp("M3,-70H20V-40H3Z", P.redS)) +
			foot(-13, 12) + foot(13, -12) +
			union(parts, Y, fillp("M5,-70H40V70H5Z", YS, 'opacity="0.85"') + line("M-8,-22V-6", YH, 4.5) + line("M-14,6C-15,12 -13,19 -10,23", YH, 4.5) + line("M3,8q11,8 3,19", YS, 4)) +
			obj("M10,-26C18,-27 21,-19 18,-13C15,-8 9,-11 9,-18Z", P.redS, fillp("M8,-28C16,-29 19,-21 16,-15C13,-10 7,-13 7,-20Z", P.red), { w: 5 }) +
			soft("M15,-33L31,-27L15,-25Z", P.pepS, "", 4) + soft("M15,-44L38,-37L15,-33Z", P.pep, line("M17,-41L28,-38", P.pepH, 2.5), 4) +
			obj(ell(2, -41, 8.5), "#FFFFFF", circ(4.5, -40, 3.6, INK), { w: 4.5 }),
	);
}

// ------------------------------------------------------------ registry

export const ICONS = {
	bun, patty_raw: () => patty(true), patty: () => patty(false), lettuce, lettuce_chopped: lettuceChopped, tomato, tomato_chopped: tomatoChopped, cheese,
	cheese_chopped: cheeseChopped, noodles_raw: noodlesRaw, noodles, mushroom, mushroom_chopped: mushroomChopped, scallion, scallion_chopped: scallionChopped, egg,
	egg_cooked: eggCooked, tortilla, steak_raw: steakRaw, steak_chopped: steakChopped, steak: steakCooked, pepper, pepper_chopped: pepperChopped, burnt,
	dish_burger_plain: () => burger(["patty"]), dish_burger_garden: () => burger(["patty", "lettuce"]), dish_burger_works: () => burger(["patty", "tomato", "lettuce"]), dish_salad: salad,
	dish_bowl_classic: () => bowlDish("classic"), dish_bowl_forest: () => bowlDish("forest"), dish_bowl_sunrise: () => bowlDish("sunrise"), dish_bowl_loaded: () => bowlDish("loaded"),
	dish_taco_street: () => taco(["steak"]), dish_taco_fiesta: () => taco(["steak", "pepper"]), dish_taco_melt: () => taco(["cheese", "pepper"]), dish_taco_supreme: () => taco(["steak", "cheese", "tomato"]),
	plate_clean: () => plateTop(false), plate_dirty: () => plateTop(true), bowl_clean: () => bowl34(sparkleAt(100, 26, 15)), bowl_dirty: () => bowl34("", true),
	coin, flame, clock, star_full: () => starIcon(true), star_empty: () => starIcon(false), bell, knife, pan,
	pot, hand, spray, bubbles, trash, warning, check, cross,
	music_on: () => music(true), music_off: () => music(false), chef_hat: chefHat, arrow_right: arrowRight, lock, cat, chicken, sparkle,
	dash, players, trophy,
};

export const GRID = [
	["bun", "patty_raw", "patty", "lettuce", "lettuce_chopped", "tomato", "tomato_chopped", "cheese"],
	["cheese_chopped", "noodles_raw", "noodles", "mushroom", "mushroom_chopped", "scallion", "scallion_chopped", "egg"],
	["egg_cooked", "tortilla", "steak_raw", "steak_chopped", "steak", "pepper", "pepper_chopped", "burnt"],
	["dish_burger_plain", "dish_burger_garden", "dish_burger_works", "dish_salad", "dish_bowl_classic", "dish_bowl_forest", "dish_bowl_sunrise", "dish_bowl_loaded"],
	["dish_taco_street", "dish_taco_fiesta", "dish_taco_melt", "dish_taco_supreme", "plate_clean", "plate_dirty", "bowl_clean", "bowl_dirty"],
	["coin", "flame", "clock", "star_full", "star_empty", "bell", "knife", "pan"],
	["pot", "hand", "spray", "bubbles", "trash", "warning", "check", "cross"],
	["music_on", "music_off", "chef_hat", "arrow_right", "lock", "cat", "chicken", "sparkle"],
];

// Drawing parts the second sheet (icons2.mjs) builds on.
export { bowl34, plate34, sparkleAt };
