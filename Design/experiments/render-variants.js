// Renders every SVG in a folder to a 1024×1024 PNG, plus a labelled contact sheet.
//   node render-variants.js variants
const { chromium } = require('playwright');
const fs = require('fs'); const path = require('path');
(async () => {
  const dir = process.argv[2] || 'variants';
  const names = fs.readdirSync(dir).filter(f => f.endsWith('.svg')).sort().map(f => f.slice(0, -4));
  const browser = await chromium.launch();
  const page = await browser.newPage({ viewport: { width: 1024, height: 1024 } });
  for (const n of names) {
    await page.setContent(`<html><body style="margin:0">${fs.readFileSync(path.join(dir, n + '.svg'), 'utf8')}</body></html>`);
    await page.screenshot({ path: path.join(dir, n + '.png'), clip: { x: 0, y: 0, width: 1024, height: 1024 } });
  }
  const img = n => 'data:image/png;base64,' + fs.readFileSync(path.join(dir, n + '.png')).toString('base64');
  const sheet = await browser.newPage({ viewport: { width: 960, height: 660 }, deviceScaleFactor: 2 });
  await sheet.setContent(`<html><head><style>
    body{margin:0;padding:28px;background:linear-gradient(160deg,#dfe9ff,#f6e3ff);font:600 15px -apple-system,Helvetica,sans-serif;
         display:grid;grid-template-columns:repeat(3,1fr);gap:26px 10px;justify-items:center}
    .c{text-align:center} .big{width:180px;height:180px;border-radius:40px;box-shadow:0 8px 22px rgba(0,0,0,.22)}
    .small{width:60px;height:60px;border-radius:13.5px;vertical-align:middle;margin-left:10px;box-shadow:0 3px 8px rgba(0,0,0,.2)}
    .l{margin-top:8px;color:#222;display:flex;align-items:center;justify-content:center}
  </style></head><body>${names.map(n => `<div class="c"><img class="big" src="${img(n)}">
     <div class="l">${n.replace('stack-', '').replace(/-/g, ' ')}<img class="small" src="${img(n)}"></div></div>`).join('')}</body></html>`);
  await sheet.screenshot({ path: path.join(dir, 'variants-sheet.png') });
  await browser.close();
})();
