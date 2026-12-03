// Re-records the doorway-arch fields of tests/parity_cases.json.
//
// The Godot port deliberately fixes the original's doorway-arch placement (see
// "Doorway arches" in scripts/dungeon_generator.gd). Everything else in the
// fixture still comes from the unmodified JS generator. This script runs that
// generator, keeps its arch count as "archesOriginal", and replaces "arches"
// and "archHash" with the result of the fixed algorithm applied to the same
// generator output.
//
// Usage: node tests/tools/fixed_arches.mjs <path/to/threejs-procedural-dungeon/src/main.js>
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { pathToFileURL, fileURLToPath } from 'node:url';

const src = fs.readFileSync(process.argv[2], 'utf8').split('\n');
// The generator is everything between the three.js import and the renderer setup.
const start = src.findIndex(l => l.startsWith('import * as THREE')) + 1;
const end = src.findIndex(l => l.startsWith('const canvasBg'));
const tmp = path.join(fs.mkdtempSync(path.join(os.tmpdir(), 'arches-')), 'gen.mjs');
fs.writeFileSync(tmp, src.slice(start, end).join('\n') + '\nexport { generateDungeon };\n');
const { generateDungeon } = await import(pathToFileURL(tmp).href);

export function fixedArches(d) {
  const { W, H, grid, roomId, doorway } = d; const FLOOR = 1;
  const idx = (x, y) => y * W + x, inB = (x, y) => x >= 0 && y >= 0 && x < W && y < H;
  const room = (x, y) => inB(x, y) && roomId[idx(x, y)] >= 0;
  const solid = (x, y) => inB(x, y) && grid[idx(x, y)] !== FLOOR;
  const arches = [], aseen = new Uint8Array(W * H);
  for (let y = 0; y < H; y++) for (let x = 0; x < W; x++) {
    const c = idx(x, y); if (!doorway[c] || aseen[c]) continue;
    for (const [rx, ry] of [[1, 0], [-1, 0], [0, 1], [0, -1]]) {
      if (!room(x + rx, y + ry)) continue;
      const px = ry !== 0 ? 1 : 0, py = rx !== 0 ? 1 : 0;
      const run = (ax, ay) => inB(ax, ay) && doorway[idx(ax, ay)] && !aseen[idx(ax, ay)] && room(ax + rx, ay + ry);
      let x0 = x, y0 = y, x1 = x, y1 = y;
      while (run(x0 - px, y0 - py)) { x0 -= px; y0 -= py; }
      while (run(x1 + px, y1 + py)) { x1 += px; y1 += py; }
      const len = Math.abs(x1 - x0) + Math.abs(y1 - y0) + 1;
      if (len > 3 || !solid(x0 - px, y0 - py) || !solid(x1 + px, y1 + py)) continue;
      for (let ax = x0, ay = y0; ; ax += px, ay += py) { aseen[idx(ax, ay)] = 1; if (ax === x1 && ay === y1) break; }
      arches.push({ x: (x0 + x1) / 2, y: (y0 + y1) / 2, px, py, len });
      break;
    }
    aseen[c] = 1;
  }
  return arches;
}

// Order-sensitive checksum of every arch; mirrored by arch_hash() in tests/parity_test.gd.
export function archHash(arches) {
  let h = 0;
  for (const a of arches) h = (h * 31 + (((a.x * 2) * 512 + a.y * 2) * 2 + a.px) * 4 + a.len) % 4294967296;
  return h;
}

const fixture = path.join(path.dirname(fileURLToPath(import.meta.url)), '..', 'parity_cases.json');
const data = JSON.parse(fs.readFileSync(fixture, 'utf8'));
for (const c of data.cases) {
  const d = generateDungeon({ seed: c.seed, roomCount: c.roomCount, loopChance: c.loopChance,
    decorDensity: c.decorDensity, themeKey: c.theme });
  if (d.arches.length !== (c.out.archesOriginal ?? c.out.arches)) throw new Error(`seed ${c.seed}: original arch count changed`);
  const f = fixedArches(d);
  c.out.archesOriginal = d.arches.length;
  c.out.arches = f.length;
  c.out.archHash = archHash(f);
}
data.arches_note = 'arches/archHash use the fixed doorway-arch placement (tests/tools/fixed_arches.mjs); archesOriginal is the unmodified JS count.';
fs.writeFileSync(fixture, JSON.stringify(data, null, 1) + '\n');
console.log(`updated ${data.cases.length} cases`);
