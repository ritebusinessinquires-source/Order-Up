// Shared plumbing for the offline previewers: a tiny static file server plus a
// headless Chromium (Playwright) session that drives viewer.html.

import http from "node:http";
import fs from "node:fs";
import path from "node:path";
import { createRequire } from "node:module";
import { fileURLToPath } from "node:url";

const here = path.dirname(fileURLToPath(import.meta.url));
export const REPO_ROOT = path.resolve(here, "..", "..");

const MIME = {
  ".html": "text/html; charset=utf-8",
  ".js": "text/javascript; charset=utf-8",
  ".mjs": "text/javascript; charset=utf-8",
  ".json": "application/json",
  ".glb": "model/gltf-binary",
  ".png": "image/png",
  ".jpg": "image/jpeg",
  ".css": "text/css",
  ".woff2": "font/woff2",
  ".ttf": "font/ttf",
};

function loadPlaywright() {
  const require = createRequire(import.meta.url);
  const candidates = ["playwright", "/opt/node-tools/node_modules/playwright"];
  for (const id of candidates) {
    try {
      return require(id);
    } catch {
      // try the next location
    }
  }
  throw new Error("playwright not found (expected globally at /opt/node-tools/node_modules)");
}

export function startServer(root = REPO_ROOT) {
  const server = http.createServer((req, res) => {
    const urlPath = decodeURIComponent(new URL(req.url, "http://x").pathname);
    const file = path.normalize(path.join(root, urlPath));
    if (!file.startsWith(root)) {
      res.writeHead(403).end();
      return;
    }
    fs.readFile(file, (err, data) => {
      if (err) {
        res.writeHead(404).end("not found");
        return;
      }
      res.writeHead(200, {
        "Content-Type": MIME[path.extname(file).toLowerCase()] || "application/octet-stream",
        "Cache-Control": "no-store",
      });
      res.end(data);
    });
  });
  return new Promise((resolve) => {
    server.listen(0, "127.0.0.1", () => resolve({ server, port: server.address().port }));
  });
}

/**
 * Opens the viewer once and returns { render(scene, outPath, opts), close() }.
 * opts: width, height, cam [x,y,z], target [x,y,z], fov, orthoSize, viewDir.
 */
export async function openViewer() {
  const { chromium } = loadPlaywright();
  const { server, port } = await startServer();
  const browser = await chromium.launch({
    args: [
      "--use-gl=angle",
      "--use-angle=swiftshader",
      "--enable-unsafe-swiftshader",
      "--ignore-gpu-blocklist",
      "--enable-webgl",
    ],
  });
  const page = await browser.newPage({ viewport: { width: 1600, height: 900 }, deviceScaleFactor: 1 });
  const errors = [];
  page.on("pageerror", (e) => errors.push(String(e)));
  page.on("console", (m) => {
    if (m.type() === "error") errors.push(m.text());
  });
  const base = `http://127.0.0.1:${port}`;
  await page.goto(`${base}/tools/preview/viewer.html`);
  await page.waitForFunction(() => window.__ready === true, null, { timeout: 30000 }).catch(() => {
    throw new Error("viewer failed to start: " + errors.join(" | "));
  });

  async function render(scene, outPath, opts = {}) {
    const width = opts.width || 1600;
    const height = opts.height || 900;
    await page.setViewportSize({ width, height });
    const info = await page.evaluate(
      ([s, o]) => window.renderScene(s, o),
      [
        scene,
        {
          ...opts,
          width,
          height,
          kitUrl: `${base}/assets/meshes/kit.glb`,
          manifestUrl: `${base}/assets/meshes/manifest.json`,
        },
      ],
    );
    fs.mkdirSync(path.dirname(path.resolve(outPath)), { recursive: true });
    await page.locator("#stage").screenshot({ path: outPath });
    if (errors.length) {
      info.pageErrors = errors.splice(0);
    }
    return info;
  }

  async function close() {
    await browser.close();
    server.close();
  }

  return { render, close };
}

export function parseVec(text, name) {
  const v = String(text).split(",").map(Number);
  if (v.length !== 3 || v.some((x) => !Number.isFinite(x))) {
    throw new Error(`--${name} expects x,y,z`);
  }
  return v;
}
