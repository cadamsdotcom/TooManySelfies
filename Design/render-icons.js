const { chromium } = require('playwright');
const fs = require('fs'); const path = require('path');
(async () => {
  const dir = process.argv[2], out = process.argv[3];
  const browser = await chromium.launch();
  const page = await browser.newPage({ viewport: { width: 1024, height: 1024 }, deviceScaleFactor: 1 });
  const names = ['icon-a-stack', 'icon-b-blink', 'icon-c-grid'];
  for (const n of names) {
    const svg = fs.readFileSync(path.join(dir, n + '.svg'), 'utf8');
    await page.setContent(`<html><body style="margin:0">${svg}</body></html>`);
    await page.screenshot({ path: path.join(out, n + '.png'), clip: { x: 0, y: 0, width: 1024, height: 1024 } });
  }
  // Preview sheet: each icon masked like iOS, big and at home-screen size, light & dark wallpaper.
  const p2 = await browser.newPage({ viewport: { width: 900, height: 560 }, deviceScaleFactor: 2 });
  const img = n => 'data:image/png;base64,' + fs.readFileSync(path.join(out, n + '.png')).toString('base64');
  const labels = ['A · Stack', 'B · Blink', 'C · Grid'];
  const cell = (n, i) => `<div class="c"><img class="big" src="${img(n)}"><div class="row">
      <img class="small" src="${img(n)}"><img class="small" src="${img(n)}" style="filter:none"></div>
      <div class="l">${labels[i]}</div></div>`;
  await p2.setContent(`<html><head><style>
    body{margin:0;font:600 18px -apple-system,Helvetica,sans-serif;display:flex;height:560px}
    .half{flex:1;display:flex;justify-content:space-around;align-items:center}
    .light{background:linear-gradient(160deg,#cfe3ff,#f6d6ff)} .c{text-align:center}
    .big{width:200px;height:200px;border-radius:45px;box-shadow:0 8px 24px rgba(0,0,0,.25)}
    .small{width:60px;height:60px;border-radius:13.5px;margin:18px 6px 0}
    .l{margin-top:10px;color:#222}
  </style></head><body><div class="half light">${['icon-a-stack','icon-b-blink','icon-c-grid'].map(cell).join('')}</div></body></html>`);
  await p2.screenshot({ path: path.join(out, 'icon-concepts.png') });
  await browser.close();
})();
