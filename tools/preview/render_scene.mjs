#!/usr/bin/env node
// Renders a scene dump (Roblox part semantics) to a PNG with three.js.
//
//   node tools/preview/render_scene.mjs <scene.json> <out.png>
//        [--width 1600 --height 900]
//        [--cam x,y,z] [--target x,y,z] [--fov 40] [--ortho-size N]
//        [--view-dir x,y,z]
//
// scene.json:
//   { "parts": [ { "shape": "Block"|"Ball"|"Cylinder"|"Wedge"|"Mesh",
//                  "mesh": "<kit name when shape == Mesh>",
//                  "size": [x,y,z],
//                  "cf": [x,y,z, r00,r01,r02, r10,r11,r12, r20,r21,r22],
//                  "color": [r,g,b], "material": "SmoothPlastic"|"Neon"|...,
//                  "transparency": 0..1 } ],
//     "lighting": { "ambient": [r,g,b], "sun": [dx,dy,dz], "background": [r,g,b] },
//     "labels": [ { "text": "...", "pos": [x,y,z] } ], "title": "..." }
//
// "cf" is CFrame:GetComponents() order. Cylinders run along local X, Balls use
// the smallest size axis as diameter, Wedges are Roblox WedgeParts, and Mesh
// parts are kit meshes (assets/meshes/kit.glb) stretched to "size".

import fs from "node:fs";
import { openViewer, parseVec } from "./lib.mjs";

function usage() {
  console.error(
    "usage: node tools/preview/render_scene.mjs <scene.json> <out.png> " +
      "[--width W --height H] [--cam x,y,z] [--target x,y,z] [--fov deg] " +
      "[--ortho-size N] [--view-dir x,y,z]",
  );
  process.exit(2);
}

const args = process.argv.slice(2);
const positional = [];
const opts = {};
for (let i = 0; i < args.length; i++) {
  const a = args[i];
  const next = () => {
    if (i + 1 >= args.length) usage();
    return args[++i];
  };
  if (a === "--width") opts.width = Number(next());
  else if (a === "--height") opts.height = Number(next());
  else if (a === "--fov") opts.fov = Number(next());
  else if (a === "--ortho-size") opts.orthoSize = Number(next());
  else if (a === "--cam") opts.cam = parseVec(next(), "cam");
  else if (a === "--target") opts.target = parseVec(next(), "target");
  else if (a === "--view-dir") opts.viewDir = parseVec(next(), "view-dir");
  else if (a.startsWith("--")) usage();
  else positional.push(a);
}
if (positional.length !== 2) usage();

const scene = JSON.parse(fs.readFileSync(positional[0], "utf8"));
const viewer = await openViewer();
try {
  const info = await viewer.render(scene, positional[1], opts);
  for (const w of new Set(info.warnings || [])) console.warn("warning:", w);
  for (const e of info.pageErrors || []) console.warn("page error:", e);
  console.log(
    `rendered ${info.parts} parts -> ${positional[1]} ` +
      `(bbox ${info.bbox.min.map((n) => n.toFixed(1))} .. ${info.bbox.max.map((n) => n.toFixed(1))}, ` +
      `camera ${info.camera.map((n) => n.toFixed(1))} -> ${info.target.map((n) => n.toFixed(1))})`,
  );
} finally {
  await viewer.close();
}
