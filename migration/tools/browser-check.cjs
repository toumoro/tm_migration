// Load pages of both sites in a headless Chromium and compare what a text comparison cannot
// see: script errors, requests that fail, position and size of the blocks, colours and font
// sizes. Called by browser-check.sh, which gives the settings in the environment.
const fs = require('fs');
const env = process.env;
const { chromium } = require(env.BROWSER_DIR + '/node_modules/playwright-core');
const crawl = env.BROWSER_CRAWL, out = crawl + '/browser';
const sites = { old: [env.BROWSER_OLD_URL, env.BROWSER_OLD_IP], new: [env.BROWSER_NEW_URL, env.BROWSER_NEW_IP] };
const max = parseInt(env.BROWSER_PAGES_MAX || '40', 10);
const ignore = new RegExp(env.BROWSER_IGNORE_REQUESTS || 'fileadmin/|_processed_/');
const rows = f => fs.existsSync(f) ? fs.readFileSync(f, 'utf8').split('\n').filter(Boolean).map(l => l.split('\t')) : [];

// Pages: the project list, one page per content type, then a regular sample of the others.
const urls = rows(crawl + '/urls.tsv');
const pathOf = {};
urls.forEach(r => { if (!(r[0] in pathOf)) pathOf[r[0]] = r[2]; });
const paths = [];
const add = p => { if (p && !paths.includes(p)) paths.push(p); };
(env.BROWSER_PAGES_FILE && fs.existsSync(env.BROWSER_PAGES_FILE) ? fs.readFileSync(env.BROWSER_PAGES_FILE, 'utf8').split('\n') : [])
  .map(l => l.trim()).filter(l => l && !l.startsWith('#')).forEach(add);
if (urls.length) add(urls[0][2]);
const seen = new Set();
rows(crawl + '/content-types.tsv').forEach(r => { if (!seen.has(r[1]) && pathOf[r[0]]) { seen.add(r[1]); add(pathOf[r[0]]); } });
const step = Math.max(1, Math.floor(urls.length / Math.max(1, max - paths.length)));
for (let i = step; i < urls.length && paths.length < max; i += step) add(urls[i][2]);

async function visit(browser, base, path, shot) {
  const page = await browser.newPage({ viewport: { width: 1400, height: 900 }, ignoreHTTPSErrors: true, extraHTTPHeaders: { 'X-Forwarded-Proto': 'https' } });
  const errors = [], failed = [];
  page.on('pageerror', e => errors.push(String(e).replace(/\s+/g, ' ').slice(0, 160)));
  page.on('response', r => {
    if (r.status() >= 400 && !ignore.test(r.url())) failed.push(r.status() + ' ' + r.url().replace(/^https?:\/\/[^/]+/, '').replace(/\?.*/, '').slice(0, 120));
  });
  let status = 0;
  try { const r = await page.goto(base + path, { waitUntil: 'load', timeout: 90000 }); status = r ? r.status() : 0; }
  catch (e) { errors.push('page not loaded: ' + String(e).replace(/\s+/g, ' ').slice(0, 120)); }
  await page.waitForTimeout(2500);
  const boxes = await page.evaluate(() => {
    const res = {};
    let count = 0;
    const name = e => e.id ? '#' + e.id : e.tagName.toLowerCase() + '.' + (typeof e.className === 'string' ? e.className : '').trim().split(/\s+/).slice(0, 2).join('.');
    const walk = (e, depth, prefix) => {
      if (depth > 5) return;
      let i = 0;
      for (const c of e.children) {
        if (['SCRIPT', 'STYLE', 'LINK', 'NOSCRIPT', 'BR', 'IMG'].includes(c.tagName) || count > 600) continue;
        const r = c.getBoundingClientRect(), s = getComputedStyle(c);
        const key = prefix + '>' + name(c).replace(/\d{2,}/g, 'N') + '[' + (i++) + ']';
        count++;
        res[key] = [Math.round(r.x), Math.round(r.width), s.display === 'none' || s.visibility === 'hidden' ? 0 : 1, s.backgroundColor, s.fontSize];
        walk(c, depth + 1, key.slice(-80));
      }
    };
    walk(document.body, 0, 'body');
    return res;
  }).catch(() => ({}));
  if (shot) await page.screenshot({ path: shot }).catch(() => {});
  await page.close();
  return { status, errors: [...new Set(errors)], failed: [...new Set(failed)], boxes };
}

(async () => {
  fs.mkdirSync(out, { recursive: true });
  const browsers = {};
  for (const side of ['old', 'new']) {
    const [url, ip] = sites[side];
    const host = url.replace(/^https?:\/\//, '').replace(/[:/].*/, '');
    browsers[side] = await chromium.launch({ executablePath: env.BROWSER_EXECUTABLE || undefined, args: ip ? ['--host-resolver-rules=MAP ' + host + ' ' + ip] : [] });
  }
  const lines = ['n\tverdict\tpath\tstatus_old\tstatus_new\tnew_script_errors\tnew_failed_requests\tblocks_that_differ\tdetails'];
  const total = { pages: 0, differ: 0, script_errors: 0, failed_requests: 0, layout: 0 };
  let n = 0;
  for (const p of paths) {
    n++;
    const a = await visit(browsers.old, sites.old[0], p, `${out}/${n}-old.png`);
    const b = await visit(browsers.new, sites.new[0], p, `${out}/${n}-new.png`);
    const diffs = [];
    for (const k of new Set([...Object.keys(a.boxes), ...Object.keys(b.boxes)])) {
      const x = a.boxes[k], y = b.boxes[k], why = [];
      if (!x) why.push('only on the new site'); else if (!y) why.push('only on the old site');
      else {
        if (Math.abs(x[0] - y[0]) > 2) why.push('left ' + x[0] + ' -> ' + y[0]);
        if (Math.abs(x[1] - y[1]) > 2) why.push('width ' + x[1] + ' -> ' + y[1]);
        if (x[2] !== y[2]) why.push(x[2] ? 'hidden on the new site' : 'hidden on the old site');
        if (x[3] !== y[3]) why.push('background ' + x[3] + ' -> ' + y[3]);
        if (x[4] !== y[4]) why.push('font size ' + x[4] + ' -> ' + y[4]);
      }
      if (why.length) diffs.push(k.slice(-60) + ': ' + why.join(', '));
    }
    // A request that fails on both sites is not a finding, even when the address is written
    // differently (relative on one site, absolute on the other): compare the end of the path.
    const tail = f => f.split(' ')[0] + ' ' + f.split('/').slice(-3).join('/');
    const oldTails = a.failed.map(tail);
    const errs = b.errors.filter(e => !a.errors.includes(e)), fails = b.failed.filter(f => !oldTails.includes(tail(f)));
    const bad = diffs.length || errs.length || fails.length || a.status !== b.status;
    total.pages++; if (bad) total.differ++;
    total.script_errors += errs.length; total.failed_requests += fails.length; if (diffs.length) total.layout++;
    const details = [...errs.map(e => 'script error: ' + e), ...fails.map(f => 'failed request: ' + f), ...diffs.slice(0, 5)].join(' | ');
    lines.push([n, bad ? 'differs' : 'same', p, a.status, b.status, errs.length, fails.length, diffs.length, details].join('\t'));
    console.log(`${bad ? 'DIFFERS' : 'same   '} ${n}/${paths.length} ${p.slice(0, 100)}${bad ? '\n        ' + details.slice(0, 300) : ''}`);
  }
  for (const side of ['old', 'new']) await browsers[side].close();
  fs.writeFileSync(crawl + '/browser.tsv', lines.join('\n') + '\n');
  fs.writeFileSync(crawl + '/browser-findings.txt', Object.entries(total).map(([k, v]) => `browser_${k}=${v}`).join('\n') + '\n');
  console.log(`\n${total.pages} page(s) loaded in a browser on both sites, ${total.differ} differ: ${total.script_errors} script error(s) and ${total.failed_requests} failed request(s) that only the new site has, ${total.layout} page(s) with blocks that differ.`);
  console.log(`Report: ${crawl}/browser.tsv, screenshots of both sites: ${out}/`);
})().catch(e => { console.error(String(e)); process.exit(1); });
