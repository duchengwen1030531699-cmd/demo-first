// Export compact muzzle and armor bursts from a local PixelFX checkout.
// Upstream examples are MIT, including the Hugo Duprez notices in assets/pixelfx/LICENSE.
import { spawnSync } from "node:child_process";
import { cpSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join, resolve } from "node:path";
import { fileURLToPath, pathToFileURL } from "node:url";

const checkout = process.argv[2];
if (!checkout) throw new Error("Pass the path to a PixelFX checkout.");
const project = fileURLToPath(new URL("../", import.meta.url));
const work = mkdtempSync(join(tmpdir(), "tank-bursts-"));
const output = join(work, "rendered");

function span(source, first, last, replacement) {
  const start = source.indexOf(first);
  const end = source.indexOf(last, start + first.length);
  if (start < 0 || end < 0) throw new Error("PixelFX source structure has changed.");
  return source.slice(0, start) + replacement + source.slice(end);
}

function exportEffect(id, name, options, fps) {
  const build = spawnSync(process.execPath, [
    join(work, "tools/render.mjs"), id, "--sheet", "--no-actor", "--bg", "none",
    "--fps", String(fps), "--seed", "4", "--opts", JSON.stringify(options), "--out", output,
  ], { cwd: work, stdio: "inherit" });
  if (build.status !== 0) throw new Error(`Could not export ${id}`);
  for (const extension of ["png", "json"]) {
    cpSync(join(output, id, `${name}.${extension}`),
      join(project, "assets/pixelfx", `${name}.${extension}`));
  }
}

async function exportShell() {
  const { encodePNG } = await import(pathToFileURL(join(work, "tools/lib/png.mjs")));
  // Profile points right, with its nose at the far right of the middle row.
  const profile = [
    "...............",
    "..sshHHhhhh....",
    ".shhChHHmmhs...",
    ".shmCmmmmHmmhs.",
    ".sdmCddddmmmhLt",
    ".sdmCddddmmsb..",
    "..sscsssdss....",
    "...............",
    "...............",
  ];
  const palette = {
    s: [28, 35, 42], d: [51, 59, 64], m: [95, 111, 115], h: [144, 158, 153],
    H: [187, 195, 176], L: [222, 223, 200], t: [184, 198, 184], b: [79, 91, 91],
    C: [202, 152, 99], c: [105, 69, 49],
  };
  const width = profile[0].length;
  const rgba = Uint8ClampedArray.from(profile.flatMap((row) => {
    if (row.length !== width) throw new Error("Inconsistent shell sprite width.");
    return Array.from(row).flatMap((pixel) => pixel === "." ? [0, 0, 0, 0] : [...palette[pixel], 255]);
  }));
  writeFileSync(join(project, "assets/pixelfx/tank-shell.png"), encodePNG(width, profile.length, rgba));
}

try {
  for (const file of ["src", "tools", "package.json"]) {
    cpSync(resolve(checkout, file), join(work, file), { recursive: true });
  }
  const muzzleFile = join(work, "src/fx/projectiles/cannonball.js");
  let muzzle = readFileSync(muzzleFile, "utf8");
  await exportShell();
  muzzle = span(muzzle, "  const ca = ", "  const jit = ", "");
  muzzle = span(muzzle, "      if (!ball.out) {", "      ps.update(dt);", "");
  muzzle = span(muzzle, "      // the ball:", "      // the flash:", "");
  muzzle = muzzle.replace("ANG = -0.32", "ANG = 0")
    .replace("duration: 3.8", "duration: 1.45")
    .replace("t = 0, wisp = 0", "t = 0")
    .replace("i < 34", "i < 23").replace("R.range(40, 260)", "R.range(20, 145)")
    .replace("R.range(2.7, 3.5)", "R.range(0.87, 1.26)")
    .replace("R.range(7, 13)", "R.range(16, 23)")
    .replace("0.2 + pop * 1.3", "0.36 + pop * 0.9")
    .replace('const F = fit(o.palette, 9), SM = fit(o.smoke, 7), IR = fit(o.iron, 4)',
      'const F = fit(o.palette, 9), SM = fit(o.smoke, 7)');
  writeFileSync(join(work, "src/fx/projectiles/tank-muzzle.js"), muzzle);
  exportEffect("projectiles/tank-muzzle", "tank-muzzle", {
    height: 18,
    smoke: ["#35383b", "#4a4e50", "#686a67", "#858880", "#a5a69a", "#c4c6b9", "#dadbcf"],
  }, 30);

  const blastFile = join(work, "src/fx/explosions/small-explosion.js");
  let blast = readFileSync(blastFile, "utf8").replace("duration: 5.4", "duration: 1.75");
  blast = span(blast, "  rings.push(", "  lights.add", "");
  blast = span(blast, "  // the ground's part:", "  return {", "");
  blast = span(blast, "      scorch(p,", "    },\n    draw(p)", '      ps.draw(p, "back");\n');
  blast = span(blast, "      const k = t / 0.5;", '      ps.draw(p, "front");', "");
  blast = blast.replace("R.range(40, 210)", "R.range(28, 118)")
    .replace("R.range(140, 380)", "R.range(90, 225)")
    .replace("rgb(34, 29, 38)", "rgb(84, 83, 79)")
    .replace("Math.round(10 * POWER)", "Math.round(14 * POWER)")
    .replace("R.range(1.8, 2.8), 0, R.range(RAD * 0.26, RAD * 0.44)",
      "R.range(0.8, 1.47), st.light, R.range(RAD * 0.32, RAD * 0.52)")
    .replace("R.range(1.2, 2.6)", "R.range(0.62, 1.25)")
    .replace("R.range(1.8, 2.6)", "R.range(0.78, 1.25)");
  writeFileSync(join(work, "src/fx/explosions/armor-impact.js"), blast);
  exportEffect("explosions/armor-impact", "armor-impact", { size: 0.64, stone: "#4d5154" }, 24);

  const landingFile = join(work, "src/fx/impacts/heavy-landing.js");
  let landing = readFileSync(landingFile, "utf8").replace("duration: 1.6", "duration: 0.85");
  landing = span(landing, "  const bits =", "  const DUST =", "");
  landing = span(landing, "  // pebbles that hop", "  return {", "");
  landing = span(landing, "      t += dt;", "      back.update(dt);", "");
  landing = span(landing, "      const fade =", "      back.draw(p);", "");
  landing = span(landing, "      rings(p, false);", "    },\n  };", "      front.draw(p);\n");
  landing = landing.replace("ring(20, 140, 190", "ring(12, 68, 108")
    .replace("ring(18, 70, 110", "ring(8, 24, 48")
    .replace("i < 12", "i < 8")
    .replace("R.range(25, 60)", "R.range(13, 31)")
    .replace("R.range(0.55, 0.9)", "R.range(0.42, 0.7)");
  writeFileSync(join(work, "src/fx/impacts/tread-landing.js"), landing);
  exportEffect("impacts/tread-landing", "tread-landing", {
    palette: ["#302d29", "#453f36", "#655d4d", "#827964", "#a0967e", "#b9af94", "#cfbfa2"],
    stone: "#726858",
  }, 30);

  // Isometric water ripple ring (one-shot, no central dark patch, SY=0.5).
  const rippleFile = join(work, "src/fx/water/ripples.js");
  let ripple = readFileSync(rippleFile, "utf8");
  ripple = ripple.replace("loop: true,", "loop: false,")
    .replace("duration: 2,", "duration: 0.95,")
    .replace("size: [136, 52],", "size: [72, 42],")
    .replace("origin: [68, 30],", "origin: [36, 21],")
    .replace("const D = meta.duration, SY = 0.26, EVERY = 0.5, LIFE = 2, RMAX = 60, PATCH = 64;",
      "const D = meta.duration, SY = 0.5, EVERY = 1.0, LIFE = 0.95, RMAX = 28, PATCH = 32;")
    .replace("  surface(p, C, t);\n", "")
    .replace("  // each ring starts with a drop: a white fleck, a bead thrown up and back down, a little light\n  for (const [a] of alive(t)) {",
      "  // compact wake ring without drop bounce\n  if (false) for (const [a] of alive(t)) {")
    .replace("  p.glow(0, 0, 40, C[4], 0.14);\n  p.glow(0, 0, 14, C[5], 0.12);\n", "")
    .replace("p.glow(x, y, 5, C[5], 0.4 * k);", "");
  writeFileSync(join(work, "src/fx/water/tank-ripple.js"), ripple);
  exportEffect("water/tank-ripple", "water-ripple", {
    palette: ["#1b3847", "#254856", "#35616e", "#4d7d86", "#6ea0a4", "#8dbab6", "#b6d8d2", "#e3f2ee"],
  }, 16);

  // Isometric water splash burst (one-shot, no falling stone, starts right on impact, SY=0.5).
  const splashFile = join(work, "src/fx/water/splash.js");
  let splash = readFileSync(splashFile, "utf8");
  splash = splash.replace("size: [176, 100],", "size: [96, 64],")
    .replace("origin: [88, 78],", "origin: [48, 44],")
    .replace("duration: 2.5,", "duration: 0.9,")
    .replace("const SY = 0.22, HIT = 0.16, G = 820, FINGERS = 12, JET = 0.3, TEAR = 0.11;",
      "const SY = 0.5, HIT = 0.0, G = 860, FINGERS = 8, JET = 0.22, TEAR = 0.09;")
    .replace("const height = (u) => 19 *", "const height = (u) => 13 *")
    .replace("const jetH = (u) => 26 *", "const jetH = (u) => 16 *")
    .replace("rings.add(0, 0, 8, 56, 2.0", "rings.add(0, 0, 5, 34, 0.9")
    .replace("rings.add(0, 0, 5, 38, 1.7", "rings.add(0, 0, 3, 24, 0.8")
    .replace("i < 20; i++) {\n          const a = R.range(0, TAU), v = R.range(50, 125);",
      "i < 12; i++) {\n          const a = R.range(0, TAU), v = R.range(36, 86);")
    .replace("      lights.draw(p);\n", "")
    .replace("      if (u > 0) {\n        p.glow(0, -2, 34, C[4], 0.2 * (1 - smooth(0, 1.6, u)));\n        p.glow(0, 2, 64, C[3], 0.16 * (1 - smooth(0.1, 2.1, u)));\n      }\n", "")
    .replaceAll("p.glow(", "void(");
  writeFileSync(join(work, "src/fx/water/tank-splash.js"), splash);
  exportEffect("water/tank-splash", "water-splash", {
    stone: false,
    palette: ["#1b3847", "#254856", "#35616e", "#4d7d86", "#6ea0a4", "#8dbab6", "#b6d8d2", "#e3f2ee"],
  }, 18);
} finally {
  rmSync(work, { recursive: true, force: true });
}
