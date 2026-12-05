// Shared SVG drawing helpers for the Order Up! "sticker" icon style.
// Every icon is drawn in a 128x128 box. Shapes get a thick rounded dark-plum
// outline, one clipped shade shape and one highlight shape.

export const INK = "#2A1B3D";
export const SW = 6;

let uid = 0;
export const f = (n) => Math.round(n * 100) / 100;

export const P = {
	bun: "#F5B45A", bunS: "#DC8F3C", bunH: "#FFD793", seed: "#FFF3D0",
	rawP: "#F58E8E", rawPS: "#DE6C74", rawPH: "#FFC0BC",
	patty: "#8E4E2C", pattyS: "#6C3619", pattyH: "#B8713F",
	let: "#84D14B", letS: "#52A83A", letH: "#C2EE78",
	tom: "#F24B3B", tomS: "#C9302D", tomH: "#FF9478", tomF: "#FF6A55",
	chz: "#FFC93B", chzS: "#F19C1F", chzH: "#FFE88F",
	ndl: "#FFD560", ndlS: "#E9A93A", ndlH: "#FFEFA8", ndlRaw: "#FFE49A",
	mush: "#C88A5B", mushS: "#A1683E", mushH: "#E6B285", stem: "#FFF2DE", stemS: "#E8D2B4",
	scal: "#5FBE4C", scalS: "#3F9A3C", scalL: "#BFE88A", scalW: "#F7F8E8",
	egg: "#FFEFD6", eggS: "#EBCFA6", eggW: "#FFFFFF", eggWS: "#DDE4EE", yolk: "#FFB62E", yolkH: "#FFDD82",
	tort: "#F7DCA4", tortS: "#DDAF68", tortH: "#FFF0CC",
	stk: "#E4525C", stkS: "#C2363F", stkH: "#FF9A98", fat: "#FFE6DA",
	stkC: "#8E4E2C", stkCS: "#5C2E15", stkCH: "#B8713F",
	pep: "#FF8E22", pepS: "#E0680F", pepH: "#FFC06A",
	burnt: "#3B3442", burntS: "#27222E", burntH: "#5E5668", smoke: "#C9C4D4",
	plate: "#FFFFFF", plateS: "#D5DEEA",
	bowl: "#2FAAA2", bowlS: "#1F857F", bowlH: "#7FDDD3", bowlIn: "#FFF4E2", bowlInS: "#EAD9BC",
	gold: "#FFC93B", goldS: "#EE9A1C", goldH: "#FFEB9C",
	steel: "#DCE6EF", steelS: "#A9B7C6", steelH: "#FFFFFF",
	dark: "#4B4559", darkS: "#353044", darkH: "#756D88",
	red: "#F24B3B", redS: "#C9302D", redH: "#FF9478",
	green: "#58C24A", greenS: "#3B9A3A", greenH: "#A5E87A",
	blue: "#4AA8F0", blueS: "#2F7FCB", blueH: "#9AD4FF",
	purple: "#8E6FD6", purpleS: "#6A4DB3", purpleH: "#BBA4F2",
	cream: "#FFF4E2", creamS: "#EAD9BC",
	grey: "#D9D2E6", greyS: "#B4ABC6", greyH: "#F1EDF7",
	wood: "#B8713F", woodS: "#8E4E2C", woodH: "#DDA06A",
	dirt: "#B98A5A", dirtS: "#8E6A3C",
};

// ---------------------------------------------------------------- paths

export const ell = (cx, cy, rx, ry = rx) =>
	`M${f(cx - rx)},${f(cy)}a${f(rx)},${f(ry)} 0 1,0 ${f(2 * rx)},0a${f(rx)},${f(ry)} 0 1,0 ${f(-2 * rx)},0Z`;

export const rrect = (x, y, w, h, r) => {
	r = Math.min(r, w / 2, h / 2);
	return (
		`M${f(x + r)},${f(y)}h${f(w - 2 * r)}a${f(r)},${f(r)} 0 0 1 ${f(r)},${f(r)}v${f(h - 2 * r)}` +
		`a${f(r)},${f(r)} 0 0 1 ${f(-r)},${f(r)}h${f(-(w - 2 * r))}a${f(r)},${f(r)} 0 0 1 ${f(-r)},${f(-r)}` +
		`v${f(-(h - 2 * r))}a${f(r)},${f(r)} 0 0 1 ${f(r)},${f(-r)}Z`
	);
};

// Closed blob with n outward bumps around an ellipse.
export function scallop(cx, cy, rx, ry, n, bulge = 1.05, rot = 0) {
	const pts = [];
	for (let i = 0; i < n; i++) {
		const a = rot + (i / n) * 2 * Math.PI;
		pts.push([cx + rx * Math.cos(a), cy + ry * Math.sin(a)]);
	}
	let d = `M${f(pts[0][0])},${f(pts[0][1])}`;
	for (let i = 1; i <= n; i++) {
		const p = pts[i % n];
		const q = pts[i - 1];
		const r = (Math.hypot(p[0] - q[0], p[1] - q[1]) / 2) * bulge;
		d += `A${f(r)},${f(r)} 0 0 1 ${f(p[0])},${f(p[1])}`;
	}
	return d + "Z";
}

export function star(cx, cy, R, r, n, rot = -Math.PI / 2) {
	let d = "";
	for (let i = 0; i < 2 * n; i++) {
		const a = rot + (i * Math.PI) / n;
		const rad = i % 2 ? r : R;
		d += (i ? "L" : "M") + f(cx + rad * Math.cos(a)) + "," + f(cy + rad * Math.sin(a));
	}
	return d + "Z";
}

// Horizontal squiggle from x0 to x1.
export function wave(x0, y, x1, amp, n) {
	const step = (x1 - x0) / n;
	let d = `M${f(x0)},${f(y)}q${f(step / 2)},${f(-amp)} ${f(step)},0`;
	for (let i = 1; i < n; i++) d += `t${f(step)},0`;
	return d;
}

// ---------------------------------------------------------------- primitives

const strokeAttr = (w = SW, color = INK) =>
	`fill="none" stroke="${color}" stroke-width="${w}" stroke-linejoin="round" stroke-linecap="round"`;

export const fillp = (d, fill, extra = "") => `<path d="${d}" fill="${fill}" ${extra}/>`;
export const line = (d, color = INK, w = 4, extra = "") => `<path d="${d}" ${strokeAttr(w, color)} ${extra}/>`;
export const circ = (cx, cy, r, fill, extra = "") => `<circle cx="${f(cx)}" cy="${f(cy)}" r="${f(r)}" fill="${fill}" ${extra}/>`;
export const elli = (cx, cy, rx, ry, fill, rot = 0, extra = "") =>
	`<ellipse cx="${f(cx)}" cy="${f(cy)}" rx="${f(rx)}" ry="${f(ry)}" fill="${fill}" ${rot ? `transform="rotate(${rot} ${f(cx)} ${f(cy)})"` : ""} ${extra}/>`;
export const g = (transform, content) => `<g transform="${transform}">${content}</g>`;
// white glossy highlight
export const hi = (cx, cy, rx, ry, rot = -30, op = 0.55) => elli(cx, cy, rx, ry, "#FFFFFF", rot, `opacity="${op}"`);
// outlined coloured line (ink underlay + colour on top)
export const oline = (d, color, w = 6) => line(d, INK, w + SW * 2) + line(d, color, w);

// Filled + outlined object. `inner` is clipped to the shape.
export function obj(d, fill, inner = "", opts = {}) {
	const id = `c${uid++}`;
	const w = opts.w ?? SW;
	const rule = opts.evenodd ? ' fill-rule="evenodd" clip-rule="evenodd"' : "";
	return (
		`<clipPath id="${id}"><path d="${d}"${rule}/></clipPath>` +
		`<path d="${d}" fill="${fill}"${rule}/>` +
		(inner ? `<g clip-path="url(#${id})">${inner}</g>` : "") +
		(w > 0 ? `<path d="${d}" ${strokeAttr(w)}/>` : "")
	);
}

// Like obj but with softened (rounded) corners, for pointy shapes.
export function soft(d, fill, inner = "", round = 8) {
	const id = `c${uid++}`;
	return (
		`<clipPath id="${id}"><path d="${d}" stroke="#000" stroke-width="${round}" stroke-linejoin="round"/></clipPath>` +
		`<path d="${d}" fill="${INK}" stroke="${INK}" stroke-width="${round + SW * 2}" stroke-linejoin="round"/>` +
		`<path d="${d}" fill="${fill}" stroke="${fill}" stroke-width="${round}" stroke-linejoin="round"/>` +
		(inner ? `<g clip-path="url(#${id})">${inner}</g>` : "")
	);
}

// Outlined union of several parts ({d, t?}) sharing one fill; `inner` clipped to the union.
export function union(parts, fill, inner = "") {
	const id = `c${uid++}`;
	const tr = (p) => (p.t ? ` transform="${p.t}"` : "");
	return (
		`<clipPath id="${id}">${parts.map((p) => `<path d="${p.d}"${tr(p)}/>`).join("")}</clipPath>` +
		parts.map((p) => `<path d="${p.d}"${tr(p)} fill="${INK}" stroke="${INK}" stroke-width="${SW * 2}" stroke-linejoin="round"/>`).join("") +
		parts.map((p) => `<path d="${p.d}"${tr(p)} fill="${fill}"/>`).join("") +
		(inner ? `<g clip-path="url(#${id})">${inner}</g>` : "")
	);
}

// Round object: shade crescent bottom-right + glossy highlight top-left.
export function ball(cx, cy, rx, ry, main, shade, extra = "") {
	return obj(
		ell(cx, cy, rx, ry),
		shade,
		elli(cx - rx * 0.12, cy - ry * 0.14, rx, ry, main) + extra + hi(cx - rx * 0.42, cy - ry * 0.45, rx * 0.26, ry * 0.15),
	);
}

// Thick disc seen in 3/4 view (patties, coins...).
export function disc3d(cx, topY, rx, ry, h, top, side, topInner = "") {
	const d = `M${cx - rx},${topY}A${rx},${ry} 0 0 1 ${cx + rx},${topY}V${topY + h}A${rx},${ry} 0 0 1 ${cx - rx},${topY + h}Z`;
	const id = `c${uid++}`;
	return (
		obj(
			d,
			side,
			`<clipPath id="${id}"><path d="${ell(cx, topY, rx, ry)}"/></clipPath>` +
				elli(cx, topY, rx, ry, top) +
				`<g clip-path="url(#${id})">${topInner}</g>`,
		) + line(`M${cx - rx},${topY}A${rx},${ry} 0 0 0 ${cx + rx},${topY}`, INK, 4)
	);
}
