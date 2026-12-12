// Run with node Scripts/test-site.cjs [https://pasteslip.com/]. This never submits a checkout.
const assert = require('node:assert/strict');
const fs = require('node:fs');
const http = require('node:http');
const path = require('node:path');
const crypto = require('node:crypto');
const { chromium, webkit } = require(process.env.PLAYWRIGHT_PATH || 'playwright');
const root = path.resolve(__dirname, '../site');
const evidence = path.resolve(__dirname, '../.build/evals/browser');
const hash = data => crypto.createHash('sha256').update(data).digest('hex');
const disk = hash(fs.readFileSync(path.join(root, 'downloads/PasteSlip.dmg')));
const types = { html: 'text/html', js: 'text/javascript', css: 'text/css', mp4: 'video/mp4',
  jpg: 'image/jpeg', svg: 'image/svg+xml', png: 'image/png', dmg: 'application/x-apple-diskimage' };
const csp = fs.readFileSync(path.join(root, '_headers'), 'utf8').match(/Content-Security-Policy: (.+)/)[1];
const server = http.createServer((req, res) => {
  const name = new URL(req.url, 'http://localhost').pathname;
  const file = path.resolve(root, '.' + (name === '/' ? '/index.html' : name));
  const type = types[path.extname(file).slice(1)];
  if (!file.startsWith(root + path.sep) || !type || !fs.existsSync(file)) return res.writeHead(404).end();
  const size = fs.statSync(file).size;
  const range = /^bytes=(\d+)-(\d*)$/.exec(req.headers.range || '');
  const start = range ? Number(range[1]) : 0;
  const end = range && range[2] ? Math.min(Number(range[2]), size - 1) : size - 1;
  if (start > end) return res.writeHead(416).end();
  if (range) res.setHeader('Content-Range', 'bytes ' + start + '-' + end + '/' + size);
  if (file.endsWith('.dmg')) res.setHeader('Content-Disposition', 'attachment; filename="PasteSlip.dmg"');
  res.writeHead(range ? 206 : 200, { 'Content-Type': type, 'Accept-Ranges': 'bytes',
    'Content-Length': end - start + 1, 'Content-Security-Policy': csp });
  fs.createReadStream(file, { start, end }).pipe(res);
});

async function testStories(p, engine) {
  await p.getByRole('link', {name: 'Demos', exact: true}).click();
  await p.waitForURL('**/#demos');
  for (const [id, name] of [['together', 'Clip together'], ['kyoto', 'Ticket redaction']]) {
    const film = p.locator('#' + id);
    const control = p.locator('button[aria-controls="' + id + '"]');
    assert(await control.evaluate(b => {
      const v = b.previousElementSibling.getBoundingClientRect();
      return b.getBoundingClientRect().top >= v.bottom;
    }), 'Playback button hides an action');
    assert.equal(await film.locator('source').getAttribute('src'), '/media/' + id + '.mp4');
    assert(await film.evaluate(v => v.loop && v.muted && v.playsInline && !v.controls && v.preload === 'none'));
    await film.evaluate(v => v.scrollIntoView({block:'center'}));
    await p.waitForFunction(id => {
      const v = document.getElementById(id);
      return v.dataset.autoplay === 'blocked' || (!v.paused && v.currentTime > .1);
    }, id);
    if (await film.getAttribute('data-autoplay') === 'blocked') {
      assert.equal(engine, 'webkit', 'Unexpected autoplay denial for ' + id);
      await control.press('Enter');
    }
    await p.waitForFunction(id => {
      const v = document.getElementById(id);
      return !v.paused && v.currentTime > .15 && v.videoWidth > 0;
    }, id);
    assert.equal(await control.getAttribute('aria-label'), 'Pause ' + name + ' demo');
    await control.press('Enter');
    await p.waitForFunction(id => document.getElementById(id).paused, id);
    const position = await film.evaluate(v => v.currentTime);
    await p.locator('footer').scrollIntoViewIfNeeded();
    await film.evaluate(v => v.scrollIntoView({block:'center'}));
    await p.waitForFunction(([id, t]) => {
      const v = document.getElementById(id);
      return v.paused && !v.seeking && Math.abs(v.currentTime - t) < .1;
    }, [id, position]);
    assert.equal(await control.getAttribute('aria-label'), 'Play ' + name + ' demo');
    await film.click();
    await p.waitForFunction(id => !document.getElementById(id).paused, id);
    await film.evaluate(v => { v.currentTime = v.duration - .25; });
    await p.waitForFunction(id => {
      const v = document.getElementById(id);
      return !v.paused && !v.seeking && v.currentTime < 2;
    }, id);
    await p.locator('footer').scrollIntoViewIfNeeded();
    await p.waitForFunction(id => document.getElementById(id).paused, id);
  }
}

async function exercise(browser, engine, url, width, height) {
  const p = await browser.newPage({ viewport: { width, height }, reducedMotion: 'no-preference', acceptDownloads: true });
  const errors = [];
  p.on('pageerror', e => errors.push(String(e)));
  p.on('console', e => { if (e.type() === 'error') errors.push(e.text()); });
  p.setDefaultTimeout(10000);
  await p.goto(url);
  assert(await p.locator('.brand img').evaluate(x => x.complete && x.naturalWidth > 0), 'Missing logo');
  const title = await p.locator('h1').innerText();
  assert.equal(title.replace(/\s+/g, ' ').trim(), 'Copy it once. Paste it again.');
  assert(await p.evaluate(() => document.documentElement.scrollWidth <= innerWidth), 'Horizontal overflow');
  assert(await p.locator('.brand').evaluate(x => x.getBoundingClientRect().right + 12 <=
    document.querySelector('.header nav').getBoundingClientRect().left), 'Crowded navigation');
  const video = p.locator('#demo');
  const description = await video.getAttribute('aria-describedby');
  assert(description, 'Missing demo description');
  const story = await p.locator('#' + description).textContent();
  assert.match(story, /door code[\s\S]*Mercer[\s\S]*top of history/i);
  assert.doesNotMatch(story, /crop|redact|kyoto/i);
  assert.equal(await video.locator('source').getAttribute('src'), '/media/history.mp4');
  assert.equal(await p.getByRole('slider').count(), 1);
  assert.equal(await p.locator('#demos input, #demos progress, #demos video[controls]').count(), 0);
  assert.equal(await p.locator('#demos video').count(), 2);
  assert.match(await p.locator('#install').innerText(), /Clip together[\s\S]*clipboard/i);
  assert.match(await p.locator('#shortcuts').innerText(), /Clip together/i);
  assert.match(await p.locator('#shortcuts').innerText(), /Paste text and images into chat/i);
  assert.match(await p.locator('#install').innerText(), /Paste into chat[\s\S]*Copy in parts/);
  const toggle = p.locator('.demo-toggle');
  const sound = p.locator('.sound');
  const slider = p.getByRole('slider', { name: 'Demo position' });
  await video.scrollIntoViewIfNeeded();
  await p.waitForFunction(() => {
    const v = document.querySelector('#demo');
    return v.dataset.autoplay === 'blocked' || (!v.paused && v.currentTime > .25 && v.videoWidth > 0);
  });
  if (await video.getAttribute('data-autoplay') === 'blocked') {
    assert.equal(engine, 'webkit', 'Unexpected autoplay denial');
    console.log('WebKit denied autoplay. Checking manual start.');
    await p.getByRole('button', { name: 'Play demo' }).click();
    await p.waitForFunction(() => document.querySelector('#demo').currentTime > .25);
  }
  assert(await video.evaluate(v => v.loop && v.muted && v.playsInline && !v.controls && v.duration > 5));
  assert.equal(await toggle.getAttribute('aria-label'), 'Pause demo');
  await toggle.click();
  await p.waitForFunction(() => document.querySelector('#demo').paused);
  // Test audio changes while paused, so the suite never plays a sound.
  assert.equal(await sound.getAttribute('aria-label'), 'Unmute demo');
  await sound.press('Enter');
  assert(await video.evaluate(v => !v.muted && v.paused));
  assert.equal(await sound.getAttribute('aria-label'), 'Mute demo');
  await sound.click();
  assert(await video.evaluate(v => v.muted && v.paused));
  assert.equal(await sound.getAttribute('aria-label'), 'Unmute demo');
  assert(await slider.evaluate(x => x.getBoundingClientRect().width >= 60));
  await slider.press('Home');
  await slider.press('ArrowRight');
  await p.waitForFunction(() => document.querySelector('#demo').currentTime < .1);
  await slider.click({ position: { x: (await slider.boundingBox()).width * .67, y: 17 } });
  await p.waitForFunction(() => {
    const v = document.querySelector('#demo');
    return !v.seeking && v.currentTime > v.duration * .55 && v.currentTime < v.duration * .75;
  });
  const paused = await video.evaluate(v => v.currentTime);
  assert.match(await slider.getAttribute('aria-valuetext'), /0:\d+ of 0:\d+/);
  await p.evaluate(() => { document.activeElement.blur(); scrollTo(0, 0); });
  // WebKit's full-page snapshot helper injects inline styles blocked by this site's CSP.
  if (engine === 'chrome') await p.screenshot({ path: path.join(evidence, engine + '-' + width + '.png'), caret: 'initial', fullPage: true });
  await testStories(p, engine);
  await p.locator('a[href="#compare"]').click();
  assert.equal(await p.getByRole('table').count(), 1);
  assert(await p.locator('table').evaluate(t => t.getBoundingClientRect().right <= innerWidth &&
    [...t.querySelectorAll('th,td')].every(c => c.scrollWidth <= c.clientWidth + 1)), 'Clipped comparison');
  await p.locator('.comparison-sources summary').click();
  assert(await p.locator('.comparison-sources ul').isVisible());
  await p.locator('footer').scrollIntoViewIfNeeded();
  await video.scrollIntoViewIfNeeded();
  assert(await video.evaluate((v, time) => v.paused && Math.abs(v.currentTime - time) < .15, paused));
  await video.click();
  await p.waitForFunction(() => !document.querySelector('#demo').paused);
  await video.evaluate(v => { v.currentTime = v.duration - .35; });
  await p.waitForFunction(() => {
    const v = document.querySelector('#demo');
    return !v.paused && !v.seeking && v.currentTime < 2;
  });
  if (width === 1440) {
    if (engine === 'chrome' && await p.locator('.expand').isVisible()) {
      await p.locator('.expand').click();
      await p.waitForFunction(() => !!document.fullscreenElement);
      await p.getByRole('button', { name: 'Exit full screen' }).click();
      await p.waitForFunction(() => !document.fullscreenElement);
    }
    await p.locator('footer').scrollIntoViewIfNeeded();
    await p.waitForFunction(() => document.querySelector('#demo').paused);
    await video.scrollIntoViewIfNeeded();
    await p.waitForFunction(() => !document.querySelector('#demo').paused);
    const [download] = await Promise.all([p.waitForEvent('download'), p.locator('a.download').click()]);
    assert.equal(download.suggestedFilename(), 'PasteSlip.dmg');
    assert.equal(hash(fs.readFileSync(await download.path())), disk);
    assert.equal(new URL(await p.locator('.contribute').getAttribute('href')).hostname, 'buy.stripe.com');
  }
  assert.deepEqual(errors, []);
  await p.close();
  console.log(engine, width, 'passed');
}

async function test(url, engine) {
  const browser = engine === 'webkit' ? await webkit.launch({ executablePath: process.env.WEBKIT_EXECUTABLE }) :
    await chromium.launch({ channel: process.env.CHROME_CHANNEL || 'chrome' });
  try {
    for (const [width, height] of [[1440,960], [1120,750], [768,1024], [390,844], [320,740]]) {
      await exercise(browser, engine, url, width, height);
    }
    const p = await browser.newPage({ reducedMotion: 'reduce' });
    await p.goto(url);
    await p.waitForFunction(() => document.querySelector('#demo').readyState >= 1);
    assert(await p.locator('#demo').evaluate(v => v.paused && v.currentTime === 0));
    assert(await p.locator('#demo').evaluate(v => v.muted && !v.autoplay));
    await p.getByRole('button', { name: 'Play demo' }).click();
    await p.waitForFunction(() => document.querySelector('#demo').currentTime > .1);
    for (const id of ['together', 'kyoto']) {
      const film = p.locator('#' + id);
      await film.evaluate(v => v.scrollIntoView({block:'center'}));
      const button = p.locator('button[aria-controls="' + id + '"]');
      assert(await film.evaluate(v => v.paused && v.currentTime === 0 && !v.autoplay));
      await button.press('Enter');
      await p.waitForFunction(id => document.getElementById(id).currentTime > .1, id);
      await button.click();
      assert(await film.evaluate(v => v.paused));
    }
    const fallback = await browser.newPage({ javaScriptEnabled: false });
    await fallback.goto(url);
    assert(await fallback.locator('#demo').evaluate(v => v.controls));
    for (const id of ['together', 'kyoto']) {
      assert(await fallback.locator('#demos a[href="/media/' + id + '.mp4"]').isVisible());
    }
    console.log(engine, 'reduced motion and native fallback passed');
  } finally { await browser.close(); }
}

(async () => {
  fs.mkdirSync(evidence, { recursive: true });
  if (!process.argv[2]) await new Promise(resolve => server.listen(0, '127.0.0.1', resolve));
  const url = process.argv[2] || 'http://127.0.0.1:' + server.address().port;
  for (const engine of ['chrome', 'webkit']) await test(url, engine);
  console.log('Installer verified', disk);
})().catch(err => { console.error(err); process.exitCode = 1; }).finally(() => server.close());
