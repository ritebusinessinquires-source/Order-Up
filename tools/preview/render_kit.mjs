#!/usr/bin/env node
// Renders labelled contact sheets of the mesh kit for visual review.
//
//   node tools/preview/render_kit.mjs [--out out/kit] [--only Name[,Name]]
//
// Writes sheet_<group>.png (3/4 view) and sheet_<group>_game.png (the steeper
// in-game camera angle) per group, plus sheet_assembled*.png showing a few
// composed props. With --only, writes close-ups of just those meshes.

import fs from "node:fs";
import path from "node:path";
import { openViewer, REPO_ROOT } from "./lib.mjs";

const manifest = JSON.parse(
  fs.readFileSync(path.join(REPO_ROOT, "assets/meshes/manifest.json"), "utf8"),
);

const hex = (h) => [((h >> 16) & 255) / 255, ((h >> 8) & 255) / 255, (h & 255) / 255];

const COLORS = {
  RoundBox: 0x3fb8af, RoundSlab: 0xf7ecd9, SoftCyl: 0xf2a65a, SoftDisc: 0xe86a5c,
  Pill: 0x8e7cc3, Dome: 0xf4d35e, Torus: 0xee6c8a, Cone: 0x58b368, Blob: 0x6cc070,
  Rock: 0x9a9fb0, RectRing: 0xc9ced8, Chevron: 0xffd23f, Star: 0xffc930,
  Plate: 0xfafafa, Bowl: 0x6fb7e9, Pan: 0x3c4150, PanHandle: 0xd9793b, Pot: 0xb9c2cf,
  Board: 0xd9a066, KnifeBlade: 0xdfe5ec, KnifeHandle: 0x5b4636, Faucet: 0xc5ccd6,
  Bell: 0xf2c14e, Bin: 0x6e7f99, ChefHat: 0xffffff, Crate: 0xc98f4e,
  Tomato: 0xe5433a, TomatoCap: 0x3f9b4b, Lettuce: 0x86c94f, LettuceLeaf: 0x8fd357,
  BunTop: 0xe2a14e, Patty: 0x7a4a32, CheeseWedge: 0xf9c62d, CheeseSlice: 0xfbc531,
  MushroomCap: 0xc8936a, MushroomSlice: 0xefe2cf, NoodleNest: 0xf3d57c, Egg: 0xfbf3e4,
  EggHalf: 0xfdfaf3, Tortilla: 0xecd5a0, Steak: 0xc4504d, Pepper: 0xe8a11c,
  PepperRing: 0xf0a81f, Cactus: 0x4ea766, Lantern: 0xf0593e,
};

const GROUPS = {
  generic: ["RoundBox", "RoundSlab", "SoftCyl", "SoftDisc", "Pill", "Dome", "Torus", "Cone",
    "Blob", "Rock", "RectRing", "Chevron", "Star"],
  kitchen: ["Plate", "Bowl", "Pan", "PanHandle", "Pot", "Board", "KnifeBlade", "KnifeHandle",
    "Faucet", "Bell", "Bin", "ChefHat", "Crate"],
  food: ["Tomato", "TomatoCap", "Lettuce", "LettuceLeaf", "BunTop", "Patty", "CheeseWedge",
    "CheeseSlice", "MushroomCap", "MushroomSlice", "NoodleNest", "Egg", "EggHalf", "Tortilla",
    "Steak", "Pepper", "PepperRing"],
  decor: ["Cactus", "Lantern"],
};

const IDENT = [1, 0, 0, 0, 1, 0, 0, 0, 1];
const FLOOR = hex(0xece7df);

function meshPart(name, pos, color, size) {
  const s = size || manifest[name].size;
  return {
    shape: "Mesh", mesh: name, size: s, cf: [pos[0], pos[1], pos[2], ...IDENT],
    color: color || hex(COLORS[name] || 0xcccccc), material: "SmoothPlastic",
  };
}

// Every item is scaled uniformly so its largest dimension is NORM studs: the
// sheets are for judging shape, the assembled sheet for judging proportion.
const NORM = 3.0;

function sheetScene(names, columns, title) {
  const cell = NORM * 1.5;
  const rows = Math.ceil(names.length / columns);
  const parts = [];
  const labels = [];
  names.forEach((name, i) => {
    const col = i % columns, row = Math.floor(i / columns);
    const x = (col - (columns - 1) / 2) * cell;
    const z = (row - (rows - 1) / 2) * cell;
    const size = manifest[name].size;
    const k = NORM / Math.max(...size);
    const shown = size.map((v) => v * k);
    parts.push(meshPart(name, [x, shown[1] / 2, z], null, shown));
    labels.push({ text: `${name}  ${size.join(" x ")}`, pos: [x, 0, z + cell * 0.47] });
  });
  parts.push({
    shape: "Block", size: [columns * cell + 0.6, 0.3, rows * cell + 0.6],
    cf: [0, -0.15, 0, ...IDENT], color: FLOOR, material: "SmoothPlastic",
  });
  return { parts, labels, title };
}

// A few composed props so proportions can be judged in context.
function assembledScene() {
  const parts = [];
  const labels = [];
  const add = (name, pos, color, size) => parts.push(meshPart(name, pos, hex(color), size));
  const counter = (x, z, body, top) => {
    add("RoundBox", [x, 1.5, z], body, [3.9, 3.0, 3.9]);
    add("RoundSlab", [x, 3.2, z], top, [4.0, 0.45, 4.0]);
  };
  const TOP = 3.425;
  // chopping station
  counter(-8, 0, 0x3fb8af, 0xf7ecd9);
  add("Board", [-8, TOP + 0.15, 0], 0xd9a066);
  // knife lying flat on the board (rotate +90 degrees about Z: blade faces up)
  const RZ = [0, -1, 0, 1, 0, 0, 0, 0, 1];
  parts.push({ shape: "Mesh", mesh: "KnifeBlade", size: manifest.KnifeBlade.size,
    cf: [-7.1, TOP + 0.36, -0.15, ...RZ], color: hex(0xdfe5ec), material: "SmoothPlastic" });
  parts.push({ shape: "Mesh", mesh: "KnifeHandle", size: manifest.KnifeHandle.size,
    cf: [-6.98, TOP + 0.36, 1.05, ...RZ], color: hex(0x5b4636), material: "SmoothPlastic" });
  add("Tomato", [-8.2, TOP + 0.85, 0], 0xe5433a);
  add("TomatoCap", [-8.2, TOP + 1.36, 0], 0x3f9b4b);
  labels.push({ text: "board + knife + tomato", pos: [-8, 0, 2.5] });
  // grill
  counter(-4, 0, 0x3fb8af, 0x4a4f5e);
  add("SoftDisc", [-4, TOP + 0.05, 0], 0xff7a3d, [2.5, 0.16, 2.5]);
  add("Pan", [-4, TOP + 0.4, 0], 0x3c4150);
  add("PanHandle", [-4, TOP + 0.55, 2.1], 0xd9793b);
  add("Patty", [-4, TOP + 0.4, 0], 0x7a4a32);
  labels.push({ text: "grill + pan + patty", pos: [-4, 0, 2.5] });
  // pot
  counter(0, 0, 0x3fb8af, 0x4a4f5e);
  add("Pot", [0, TOP + 0.9, 0], 0xb9c2cf);
  add("SoftDisc", [0, TOP + 1.35, 0], 0x7fd3f2, [2.1, 0.2, 2.1]);
  add("NoodleNest", [0, TOP + 1.6, 0], 0xf3d57c);
  labels.push({ text: "pot + noodles", pos: [0, 0, 2.5] });
  // crate
  counter(4, 0, 0xc98f4e, 0xb37a3f);
  add("Crate", [4, TOP + 0.6, 0], 0xd9a066);
  for (const [dx, dz] of [[-0.75, -0.6], [0.7, -0.5], [0, 0.65]]) {
    add("Lettuce", [4 + dx, TOP + 1.0, dz], 0x86c94f);
  }
  labels.push({ text: "crate of lettuce", pos: [4, 0, 2.5] });
  // sink
  counter(8, 0, 0x3fb8af, 0xdfe5ec);
  add("RectRing", [8, TOP + 0.2, 0.2], 0xc5ccd6, [3.2, 0.4, 2.6]);
  add("RoundSlab", [8, TOP + 0.05, 0.2], 0x6ec5f0, [2.6, 0.25, 2.0]);
  add("Faucet", [8, TOP + 0.8, -1.2], 0xc5ccd6);
  labels.push({ text: "sink + faucet", pos: [8, 0, 2.5] });
  // plated burger on a plain counter
  counter(-6, 6, 0xf08a5d, 0xf7ecd9);
  let y = TOP;
  add("Plate", [-6, y + 0.15, 6], 0xfafafa);
  y += 0.18;
  add("SoftDisc", [-6, y + 0.2, 6], 0xe2a14e, [1.7, 0.4, 1.7]);
  y += 0.4;
  add("Patty", [-6, y + 0.175, 6], 0x7a4a32);
  y += 0.33;
  add("CheeseSlice", [-6, y + 0.03, 6], 0xfbc531);
  y += 0.08;
  add("LettuceLeaf", [-6, y + 0.1, 6], 0x8fd357);
  y += 0.14;
  add("SoftDisc", [-6, y + 0.09, 6], 0xe5433a, [1.45, 0.18, 1.45]);
  y += 0.18;
  add("BunTop", [-6, y + 0.4, 6], 0xe2a14e);
  labels.push({ text: "plated burger", pos: [-6, 0, 8.6] });
  // noodle bowl
  counter(-2, 6, 0xf08a5d, 0xf7ecd9);
  add("Bowl", [-2, TOP + 0.55, 6], 0x6fb7e9);
  add("SoftDisc", [-2, TOP + 0.75, 6], 0xe9b872, [1.95, 0.3, 1.95]);
  add("NoodleNest", [-2, TOP + 1.0, 6], 0xf3d57c, [1.5, 0.6, 1.5]);
  add("EggHalf", [-2.45, TOP + 1.2, 6.3], 0xfdfaf3, [0.6, 0.3, 0.77]);
  add("Dome", [-2.45, TOP + 1.37, 6.34], 0xf6b93b, [0.34, 0.1, 0.34]);
  add("MushroomSlice", [-1.5, TOP + 1.2, 5.7], 0xefe2cf, [0.6, 0.12, 0.67]);
  labels.push({ text: "noodle bowl", pos: [-2, 0, 8.6] });
  // taco plate
  counter(2, 6, 0xf08a5d, 0xf7ecd9);
  add("Plate", [2, TOP + 0.15, 6], 0xfafafa);
  add("Tortilla", [2, TOP + 0.3, 6], 0xecd5a0);
  add("Steak", [2, TOP + 0.48, 6], 0x8a4b32, [1.2, 0.3, 0.9]);
  add("PepperRing", [2.3, TOP + 0.7, 6.2], 0xf0a81f, [0.8, 0.15, 0.8]);
  labels.push({ text: "taco plate", pos: [2, 0, 8.6] });
  // pass with bell + bin
  counter(6, 6, 0xffc930, 0xfff3c4);
  add("Bell", [6, TOP + 0.4, 6], 0xf2c14e);
  add("Chevron", [6, TOP + 0.1, 4.9], 0xff6b4a);
  add("Bin", [10, 1.5, 6], 0x6e7f99);
  labels.push({ text: "pass + bell / bin", pos: [8, 0, 8.6] });
  // decor
  add("Cactus", [-11.5, 1.6, 6], 0x4ea766);
  add("Blob", [12.6, 4.4, -1], 0x6cc070);
  add("SoftCyl", [12.6, 1.5, -1], 0x9c6b43, [1.1, 3.0, 1.1]);
  add("Lantern", [-11.5, 4.2, 0], 0xf0593e);
  add("ChefHat", [-10.6, 0.75, 9.3], 0xffffff);
  add("Rock", [12.4, 1.0, 4.8], 0x9a9fb0);
  parts.push({
    shape: "Block", size: [29, 0.4, 15.5], cf: [0.5, -0.2, 3.4, ...IDENT], color: FLOOR,
    material: "SmoothPlastic",
  });
  for (const l of labels) l.size = 12;
  return { parts, labels, title: "assembled props" };
}

const args = process.argv.slice(2);
let outDir = path.join(REPO_ROOT, "out", "kit");
let only = null;
let custom = null;
let customName = "custom";
for (let i = 0; i < args.length; i++) {
  if (args[i] === "--out") outDir = path.resolve(args[++i]);
  else if (args[i] === "--only") only = args[++i].split(",");
  else if (args[i] === "--sheet") custom = args[++i].split(",");
  else if (args[i] === "--name") customName = args[++i];
}

const VIEW_34 = [0.32, 1.0, 0.82];
const VIEW_GAME = [0.0, 0.848, 0.53]; // ~58 degrees above the horizon, looking toward -Z
const VIEW_LOW = [0.45, 0.42, 0.8];

const viewer = await openViewer();
const report = (file, info) => {
  const extra = [...new Set(info.warnings || [])].concat(info.pageErrors || []);
  console.log(`${file}${extra.length ? "  !! " + extra.join(" | ") : ""}`);
};
try {
  if (custom) {
    const scene = sheetScene(custom, Math.min(4, custom.length), `kit / ${customName}`);
    for (const [tag, dir] of [["34", VIEW_34], ["game", VIEW_GAME], ["low", VIEW_LOW]]) {
      const file = path.join(outDir, `sheet_${customName}_${tag}.png`);
      report(file, await viewer.render(scene, file, { viewDir: dir, fov: 30 }));
    }
  } else if (only) {
    for (const name of only) {
      if (!manifest[name]) {
        console.error(`unknown mesh ${name}`);
        continue;
      }
      const scene = sheetScene([name], 1, name);
      scene.labels = [];
      for (const [tag, dir] of [["34", VIEW_34], ["game", VIEW_GAME], ["low", VIEW_LOW]]) {
        const file = path.join(outDir, `closeup_${name}_${tag}.png`);
        report(file, await viewer.render(scene, file, { width: 900, height: 700, viewDir: dir, fov: 30 }));
      }
    }
  } else {
    for (const [group, names] of Object.entries(GROUPS)) {
      const per = 8;
      const pages = Math.ceil(names.length / per);
      for (let p = 0; p < pages; p++) {
        const chunk = names.slice(p * per, (p + 1) * per);
        const tag = pages > 1 ? `${group}_${p + 1}` : group;
        const scene = sheetScene(chunk, Math.min(4, chunk.length), `kit / ${tag}`);
        let file = path.join(outDir, `sheet_${tag}.png`);
        report(file, await viewer.render(scene, file, { viewDir: VIEW_34, fov: 30 }));
        file = path.join(outDir, `sheet_${tag}_game.png`);
        report(file, await viewer.render(scene, file, { viewDir: VIEW_GAME, fov: 30 }));
      }
    }
    const asm = assembledScene();
    let file = path.join(outDir, "sheet_assembled.png");
    report(file, await viewer.render(asm, file, { viewDir: VIEW_34, fov: 32 }));
    file = path.join(outDir, "sheet_assembled_game.png");
    report(file, await viewer.render(asm, file, { viewDir: VIEW_GAME, fov: 32 }));
  }
} finally {
  await viewer.close();
}
