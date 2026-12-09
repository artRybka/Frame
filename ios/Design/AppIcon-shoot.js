const { chromium } = require('playwright');
const fs = require('fs');
const out = process.argv[2];
(async () => {
  const pages = JSON.parse(fs.readFileSync(out + '/_layers.json'));
  const b = await chromium.launch();
  const p = await b.newPage({ viewport: { width: 1024, height: 1024 }, deviceScaleFactor: 1 });
  for (const [name, html] of Object.entries(pages)) {
    await p.setContent(html.replace('body{margin:0}', 'body{margin:0;background:transparent}'));
    await p.screenshot({ path: `${out}/_${name}.png`, omitBackground: true });
  }
  await b.close();
})();
