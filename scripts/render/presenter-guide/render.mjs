#!/usr/bin/env node
// Renders the pictures of the presenter set-up guide with system Chrome (headless, SwiftShader) and writes WebP files to
// server/short-link/site/present/img/. Usage: node render.mjs [shot ...] [--no-webp] [] [--param=a=1,b=2]   (no shot = all)
import http from "node:http";
import fs from "node:fs";
import os from "node:os";
import path from "node:path";
import { spawn, spawnSync } from "node:child_process";
import { fileURLToPath } from "node:url";

const here = path.dirname(fileURLToPath(import.meta.url));
const IMG = path.resolve(here, "../../../server/short-link/site/present/img");
const RAW = path.join(os.tmpdir(), "greenroom-guide-render"); fs.mkdirSync(RAW, { recursive: true });
const CHROME = process.env.CHROME || "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome";
const ALL = ["browser", "extend-out", "extend-in", "allow-a", "allow-b", "share-a", "share-b", "go-a", "go-b", "confirm", "lost", "live", "fix-1", "fix-2", "fix-3", "fix-win", "allow-zoom", "keys-mac", "keys-win"];
const args = process.argv.slice(2), flags = args.filter((a) => a.startsWith("--")), shots = args.filter((a) => !a.startsWith("--"));
const quality = (flags.find((f) => f.startsWith("--q=")) || "").slice(4);
const BG = { light: "FAFAF7", dark: "0F1115" };   // --bg of present.css (light and dark tokens)
const extra = (flags.find((f) => f.startsWith("--param=")) || "").slice(8).split(",").filter(Boolean).join("&");
const MIME = { ".html": "text/html", ".js": "text/javascript", ".mjs": "text/javascript" };

let onSave = null; const infos = {};
const server = http.createServer((req, res) => {
  const u = new URL(req.url, "http://x");
  if (req.method === "POST") {
    const chunks = []; req.on("data", (c) => chunks.push(c)); req.on("end", () => {
      const body = Buffer.concat(chunks);
      if (u.pathname === "/save") { const name = u.searchParams.get("name").replace(/[^\w.-]/g, ""); fs.writeFileSync(path.join(RAW, name + ".png"), body); res.end("ok"); onSave && onSave(name); }
      else { try { const i = JSON.parse(body.toString()); infos[i.shot] = i; } catch {} res.end("ok"); }
    }); return;
  }
  const f = path.join(here, u.pathname === "/" ? "render.html" : u.pathname);
  if (!f.startsWith(here) || !fs.existsSync(f)) { res.statusCode = 404; return res.end(); }
  res.setHeader("content-type", MIME[path.extname(f)] || "application/octet-stream"); res.end(fs.readFileSync(f));
});
await new Promise((r) => server.listen(0, "127.0.0.1", r));
const port = server.address().port;

async function one(shot, theme) {
  const name = shot + "-" + theme;
  const prof = fs.mkdtempSync(path.join(os.tmpdir(), "gr-chrome-"));
  const url = `http://127.0.0.1:${port}/render.html?shot=${shot}&save=${name}&bg=${BG[theme]}${extra ? "&" + extra : ""}`;
  const p = spawn(CHROME, ["--headless=new", "--use-gl=angle", "--use-angle=swiftshader", "--enable-unsafe-swiftshader", "--ignore-gpu-blocklist", "--no-first-run", "--disable-extensions", `--user-data-dir=${prof}`, "--window-size=800,600", url], { stdio: "ignore" });
  const done = new Promise((res, rej) => { onSave = (n) => n === name && res(); setTimeout(() => rej(new Error("timeout " + name)), 240000); });
  try { await done; await new Promise((r) => setTimeout(r, 700)); } finally { p.kill("SIGKILL"); try { fs.rmSync(prof, { recursive: true, force: true, maxRetries: 5, retryDelay: 300 }); } catch {} }
  if (!flags.includes("--no-webp")) {
    fs.mkdirSync(IMG, { recursive: true });
    const out = path.join(IMG, name + ".webp");
    // near-lossless keeps the flat page colour exact (lossy WebP shifts it by a level or two, which shows as a faint rectangle); strongest level that is under 118 KB
    let ok = false;
    for (const nl of [60, 45, 30, 20, 10, 0]) {
      const r = spawnSync("cwebp", ["-near_lossless", String(nl), "-m", "6", path.join(RAW, name + ".png"), "-o", out], { stdio: "ignore" });
      if (r.status !== 0) throw new Error("cwebp failed for " + name);
      if (fs.statSync(out).size < 118 * 1024) { ok = true; break; }
    }
    if (!ok) console.warn(name, "is over 118 KB");
    console.log(name, (fs.statSync(out).size / 1024).toFixed(0) + " KB", JSON.stringify(infos[shot] && infos[shot].port));
  } else console.log(name, "png in", RAW);
}
for (const s of shots.length ? shots : ALL) for (const t of ["light", "dark"]) await one(s, t);
server.close(); process.exit(0);
