// Renders clip.html frame by frame with headless Chrome.
//   node render.mjs frames                 -> frames/f0000.jpg … (27.4 s at 30 fps, 1920×1080)
//   node render.mjs check 1.0,7.3,16.2     -> check/t1.00.jpg … (single stills to look at)
import puppeteer from 'puppeteer-core';
import fs from 'fs';
const T = [0, 3.6, 6.9, 11.2, 16.6, 21.4, 27.4];   // scene starts; last value is the clip length
const FPS = 30, dir = process.argv[2] || 'frames';
const only = process.argv[3] ? process.argv[3].split(',').map(Number) : null;
const chrome = process.env.CHROME || '/Applications/Google Chrome.app/Contents/MacOS/Google Chrome';
fs.mkdirSync(dir, { recursive: true });
const b = await puppeteer.launch({ executablePath: chrome, headless: true, args: ['--hide-scrollbars'] });
const p = await b.newPage();
await p.setViewport({ width: 960, height: 540, deviceScaleFactor: 2 });
p.on('pageerror', e => console.log('PAGEERROR', e.message));
await p.goto('file://' + new URL('clip.html', import.meta.url).pathname, { waitUntil: 'networkidle0' });
await p.evaluate(async t => { await document.fonts.ready; window.setT(t); }, T);
if (only) {
  for (const t of only) {
    await p.evaluate(t => window.seek(t), t);
    await p.screenshot({ path: `${dir}/t${t.toFixed(2)}.jpg`, type: 'jpeg', quality: 85 });
  }
} else {
  const n = Math.round(T[6] * FPS);
  for (let i = 0; i < n; i++) {
    await p.evaluate(t => window.seek(t), i / FPS);
    await p.screenshot({ path: `${dir}/f${String(i).padStart(4, '0')}.jpg`, type: 'jpeg', quality: 95 });
  }
  console.log('frames', n);
}
await b.close();
