// node render.mjs check square 0.5,3.7,6.5   stills into check/
// node render.mjs frames square|wide          all frames, then vassy-slow-part-<fmt>.mp4 with sound.wav
import { createRequire } from 'node:module';
import { mkdirSync, rmSync, existsSync } from 'node:fs';
import { spawnSync } from 'node:child_process';
import { fileURLToPath, pathToFileURL } from 'node:url';
import path from 'node:path';
const { chromium } = createRequire(import.meta.url)('playwright');
const [mode, fmt = 'square', list = ''] = process.argv.slice(2), here = path.dirname(fileURLToPath(import.meta.url)), out = process.env.OUT || here;
const FPS = 60, W = fmt === 'wide' ? 1920 : 1080, H = 1080, url = pathToFileURL(path.join(here, 'spot.html')).href + `?still&fmt=${fmt}`;
const b = await chromium.launch();
const open = async () => { const p = await b.newPage({ viewport: { width: W, height: H } }); p.on('pageerror', (e) => { console.error(e.message); process.exitCode = 1; }); await p.goto(url); await p.waitForFunction('window.READY'); await p.waitForFunction('[...document.images].every(i => i.complete)'); return p; };
if (mode === 'check') {
  const dir = path.join(out, 'check'); mkdirSync(dir, { recursive: true }); const p = await open();
  for (const t of list.split(',').map(Number)) { await p.evaluate((x) => seek(x), t); await p.screenshot({ path: path.join(dir, `${fmt}-${t.toFixed(2).padStart(5, '0')}.jpg`), type: 'jpeg', quality: 88 }); }
} else {
  const dir = path.join(out, `frames-${fmt}`); rmSync(dir, { recursive: true, force: true }); mkdirSync(dir, { recursive: true });
  const pages = await Promise.all(Array.from({ length: 4 }, open)), n = Math.round(await pages[0].evaluate('LEN') * FPS); let next = 0;
  await Promise.all(pages.map(async (p) => { while (next < n) { const i = next++; await p.evaluate((x) => seek(x), i / FPS); await p.screenshot({ path: path.join(dir, `f${String(i).padStart(4, '0')}.jpg`), type: 'jpeg', quality: 95 }); } }));
  const snd = path.join(out, 'sound.wav');
  const r = spawnSync('ffmpeg', ['-v', 'error', '-y', '-framerate', FPS, '-i', path.join(dir, 'f%04d.jpg'), ...(existsSync(snd) ? ['-i', snd, '-c:a', 'aac', '-b:a', '192k', '-shortest'] : []), '-c:v', 'libx264', '-preset', 'medium', '-crf', '17', '-vf', 'scale=out_color_matrix=bt709:out_range=tv,format=yuv420p', '-colorspace', 'bt709', '-color_primaries', 'bt709', '-color_trc', 'bt709', '-movflags', '+faststart', path.join(out, `vassy-slow-part-${fmt}.mp4`)].map(String), { stdio: 'inherit' });
  if (r.status) process.exitCode = 1;
}
await b.close();
