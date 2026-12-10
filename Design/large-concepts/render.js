// Renders the Large Items concepts and a sheet that shows each one on the Home cards at real size.
const { chromium } = require('playwright');
const fs = require('fs'); const path = require('path');
(async () => {
  const dir = __dirname;
  const names = fs.readdirSync(dir).filter(f => new RegExp(process.argv[2] || '^large-.*\\.svg$').test(f)).map(f => f.slice(0, -4)).sort((a, b) => parseInt(a.slice(6)) - parseInt(b.slice(6)));
  const browser = await chromium.launch();
  const page = await browser.newPage({ viewport: { width: 1024, height: 1024 } });
  for (const n of names) {
    await page.setContent(`<html><body style="margin:0">${fs.readFileSync(path.join(dir, n + '.svg'), 'utf8')}</body></html>`);
    await page.screenshot({ path: path.join(dir, n + '.png'), clip: { x: 0, y: 0, width: 1024, height: 1024 } });
  }
  const img = p => 'data:image/png;base64,' + fs.readFileSync(p).toString('base64');
  const stack = img(path.join(dir, '..', 'icon-a-stack.png'));
  const card = (icon, title, sub, dark) => `<div class="card ${dark ? 'd' : ''}"><div class="row">
      <img class="ic" src="${icon}"><span class="t">${title}</span><span class="sp"></span>
      <span class="stat"><small>FREE UP TO</small>1.2 GB</span></div><div class="sub">${sub}</div>
      <div class="btn">Review</div></div>`;
  const phone = (n, i, dark) => `<div class="phone ${dark ? 'd' : ''}">
      ${card(stack, 'Similar Photos', '214 groups to review', dark)}
      ${card(img(path.join(dir, n + '.png')), 'Large Items', '38 items over 100 MB', dark)}</div>`;
  const col = (n, i) => `<div class="col"><img class="big" src="${img(path.join(dir, n + '.png'))}">
      <div class="lbl">${i + 1} · ${n.replace(/^large-\d+-/, '')}</div>${phone(n, i, false)}${phone(n, i, true)}</div>`;
  const p2 = await browser.newPage({ viewport: { width: 1360, height: 900 }, deviceScaleFactor: 2 });
  await p2.setContent(`<html><head><style>
    body{margin:0;padding:24px;background:#e9e9ef;font-family:-apple-system,Helvetica,Arial,sans-serif;display:flex;gap:20px}
    .col{width:320px;display:flex;flex-direction:column;align-items:center;gap:12px}
    .big{width:150px;height:150px;border-radius:34px;box-shadow:0 6px 18px rgba(0,0,0,.2)}
    .lbl{font-weight:700;font-size:17px;color:#222}
    .phone{width:300px;padding:12px;background:#f2f2f7;border-radius:20px;display:flex;flex-direction:column;gap:12px}
    .phone.d{background:#000}
    .card{background:#fff;border-radius:16px;padding:16px}.card.d{background:#1c1c1e;color:#fff}
    .row{display:flex;align-items:center;gap:8px}.ic{width:36px;height:36px;border-radius:8.1px}
    .t{font-size:20px;font-weight:600}.sp{flex:1}.stat{text-align:right;font-size:20px;font-weight:600}
    .stat small{display:block;font-size:10px;letter-spacing:.08em;color:#8e8e93;font-weight:600}
    .sub{margin:4px 0 0 44px;font-size:15px;color:#8e8e93}
    .btn{margin-top:16px;background:linear-gradient(90deg,#7684FF,#4450D6);color:#fff;text-align:center;border-radius:12px;padding:12px;font-weight:600}
  </style></head><body>${names.map(col).join('')}</body></html>`);
  await p2.screenshot({ path: path.join(dir, 'large-concepts-sheet.png'), fullPage: true });
  await browser.close();
})();
