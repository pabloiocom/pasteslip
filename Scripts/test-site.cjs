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
  const file = path.resolve(root, '.' + (name.endsWith('/') ? name + 'index.html' : name));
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

const films = [
  { id: 'demo', media: 'history', description: /door code[\s\S]*Mercer[\s\S]*top of history/i },
  { id: 'together', media: 'together', description: /dinner[\s\S]*door code[\s\S]*saved clip/i },
  { id: 'kyoto', media: 'kyoto', description: /crop[\s\S]*booking code[\s\S]*separate clip/i },
];

function surface(p, id) {
  return p.locator('button.demo-surface[aria-controls="' + id + '"]');
}

async function checkSurface(p, {id, media, description}) {
  const figure = p.locator('figure:has(video#' + id + ')');
  const button = surface(p, id);
  const video = button.locator('video#' + id);
  assert.equal(await video.count(), 1, 'Expected one video inside the button: ' + id);
  assert(await button.isEnabled(), 'Inert video surface: ' + id);
  assert.match(await button.getAttribute('aria-label'), /^(Play|Pause)\s+\S/);
  assert.equal(await video.getAttribute('aria-describedby'), id + '-description');
  assert.match(await figure.locator('#' + id + '-description').textContent(), description);
  assert.equal(await video.locator('source').getAttribute('src'), '/media/' + media + '.mp4');
  assert.equal(await video.getAttribute('poster'), '/media/' + media + '.jpg');
  assert(await video.evaluate(v => v.loop && v.muted && v.playsInline && !v.controls));
  assert.equal(await figure.getByRole('button').count(), 1, 'Extra playback button: ' + id);
  assert.equal(await figure.locator('input:visible, progress:visible, output:visible, time:visible, ' +
    '[role="slider"]:visible, [role="timer"]:visible, [role="toolbar"]:visible, .player:visible, .time:visible').count(), 0);
  assert.equal((await button.innerText()).trim(), '', 'The video surface displays text: ' + id);
  assert.equal(await button.locator('img:visible, svg:visible, canvas:visible, [role="img"]:visible').count(), 0);
  assert(await button.evaluate(b => {
    const frame = b.getBoundingClientRect();
    const video = b.querySelector('video').getBoundingClientRect();
    return ['top','left','right','bottom'].every(edge => Math.abs(frame[edge] - video[edge]) < 2) &&
      ['::before','::after'].every(pseudo => {
        const style = getComputedStyle(b, pseudo);
        return style.display === 'none' || ['none','normal'].includes(style.content);
      });
  }), 'Expected a video-sized surface without control icons: ' + id);
}

async function scrollToFilm(p, id) {
  await p.locator('#' + id).evaluate(v => v.scrollIntoView({block: 'center'}));
}

async function waitForPlayback(p, id, playing) {
  await p.waitForFunction(([id, playing]) => {
    const film = document.getElementById(id);
    const label = film.closest('button').getAttribute('aria-label');
    return playing ? (!film.paused && film.currentTime > .1 && film.videoWidth > 0 && label.startsWith('Pause ')) :
      (film.paused && label.startsWith('Play '));
  }, [id, playing]);
}

async function exerciseFilm(p, id) {
  const film = p.locator('#' + id);
  const button = surface(p, id);
  await scrollToFilm(p, id);
  await p.waitForFunction(id => {
    const v = document.getElementById(id);
    return v.dataset.autoplay === 'blocked' || (!v.paused && v.currentTime > .1);
  }, id);
  if (await film.evaluate(v => v.paused && v.dataset.autoplay === 'blocked')) await button.click();
  await waitForPlayback(p, id, true);

  await button.press('Enter');
  await waitForPlayback(p, id, false);
  const position = await film.evaluate(v => v.currentTime);
  await p.locator('footer').scrollIntoViewIfNeeded();
  await p.waitForFunction(id => document.getElementById(id).getBoundingClientRect().bottom <= 0, id);
  await scrollToFilm(p, id);
  await p.waitForFunction(([id, time]) => {
    const v = document.getElementById(id);
    return v.paused && !v.seeking && Math.abs(v.currentTime - time) < .15;
  }, [id, position]);

  await button.press('Space');
  await waitForPlayback(p, id, true);
  await button.click();
  await waitForPlayback(p, id, false);
  await button.click();
  await waitForPlayback(p, id, true);
  await film.evaluate(v => { v.currentTime = v.duration - .25; });
  await p.waitForFunction(id => {
    const v = document.getElementById(id);
    return !v.paused && !v.seeking && v.currentTime < 2;
  }, id);
  await p.locator('footer').scrollIntoViewIfNeeded();
  await waitForPlayback(p, id, false);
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
  assert.equal(await p.locator('video').count(), films.length);
  assert.equal(await p.locator('#demos video').count(), 2);
  for (const film of films) await checkSurface(p, film);
  assert.doesNotMatch(await p.locator('#demo-description').textContent(), /crop|redact|kyoto/i);
  assert.match(await p.locator('a.download').innerText(), /download free for mac/i);
  await p.locator('a.preview-help').click();
  await p.waitForURL('**/#install');
  assert.match(await p.locator('#install ol').innerText(), /24 Mercer Street[\s\S]*4826[\s\S]*Notes[\s\S]*Mercer[\s\S]*Return[\s\S]*⌘V/);
  const grouping = p.locator('#install details').filter({ hasText: 'How do I paste both copies?' });
  await grouping.locator('summary').click();
  assert.match(await grouping.innerText(), /Clip together[\s\S]*clipboard/i);
  assert.match(await p.locator('#shortcuts').innerText(), /Clip together/i);
  assert.match(await p.locator('#shortcuts').innerText(), /Paste text and images into chat/i);
  assert.match(await p.locator('#install').innerText(), /Paste into chat[\s\S]*Copy in parts/);
  await exerciseFilm(p, 'demo');
  await p.evaluate(() => { document.activeElement.blur(); scrollTo(0, 0); });
  // WebKit's full-page snapshot helper injects inline styles blocked by this site's CSP.
  if (engine === 'chrome') await p.screenshot({ path: path.join(evidence, engine + '-' + width + '.png'), caret: 'initial', fullPage: true });
  await p.getByRole('link', {name: 'Demos', exact: true}).click();
  await p.waitForURL('**/#demos');
  for (const {id} of films.slice(1)) await exerciseFilm(p, id);
  await p.locator('a[href="#compare"]').click();
  assert.equal(await p.getByRole('table').count(), 1);
  assert(await p.locator('table').evaluate(t => t.getBoundingClientRect().right <= innerWidth &&
    [...t.querySelectorAll('th,td')].every(c => c.scrollWidth <= c.clientWidth + 1)), 'Clipped comparison');
  await p.locator('.comparison-sources summary').click();
  assert(await p.locator('.comparison-sources ul').isVisible());
  if (width === 1440) {
    await scrollToFilm(p, 'demo');
    await waitForPlayback(p, 'demo', true);
    const [download] = await Promise.all([p.waitForEvent('download'), p.locator('a.download').click()]);
    assert.equal(download.suggestedFilename(), 'PasteSlip.dmg');
    assert.equal(hash(fs.readFileSync(await download.path())), disk);
    assert.equal(new URL(await p.locator('.contribute').getAttribute('href')).hostname, 'buy.stripe.com');
    for (const [pathname, heading] of [['/help/', 'PasteSlip Help'], ['/privacy/', 'Privacy Policy']]) {
      const guide = await p.request.get(new URL(pathname, url).href);
      assert.equal(guide.status(), 200);
      const source = await guide.text();
      assert.match(source, new RegExp('<h1>' + heading + '</h1>', 'i'));
      assert.ok(source.includes('href="mailto:pablo@pabloio.com"'), pathname + ' needs a working offline email link');
      assert.ok(!source.includes('email-decode.min.js'), pathname + ' must work without JavaScript');
      assert(await p.locator('footer a[href="' + pathname + '"]').isVisible());
    }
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
    for (const {id} of films) {
      await scrollToFilm(p, id);
      assert(await p.locator('#' + id).evaluate(v => v.paused && v.currentTime === 0 && v.muted && !v.autoplay));
      await surface(p, id).press('Enter');
      await waitForPlayback(p, id, true);
      await surface(p, id).click();
      await waitForPlayback(p, id, false);
    }
    await p.close();

    // Exercise the gesture-required path even on machines that permit muted autoplay.
    const denied = await browser.newPage({ reducedMotion: 'no-preference' });
    await denied.addInitScript(() => {
      const permitted = new WeakSet();
      document.addEventListener('click', event => {
        const film = event.target.closest('button.demo-surface')?.querySelector('video');
        if (event.isTrusted && film) permitted.add(film);
      }, true);
      const play = HTMLMediaElement.prototype.play;
      HTMLMediaElement.prototype.play = function() {
        if (permitted.has(this)) return play.call(this);
        return Promise.reject(new DOMException('Gesture required', 'NotAllowedError'));
      };
    });
    await denied.goto(url);
    for (const {id} of films) {
      await scrollToFilm(denied, id);
      await denied.waitForFunction(id => {
        const v = document.getElementById(id);
        return v.paused && v.dataset.autoplay === 'blocked';
      }, id);
      await surface(denied, id).click();
      await waitForPlayback(denied, id, true);
    }
    await denied.close();

    const fallback = await browser.newPage({ javaScriptEnabled: false });
    await fallback.goto(url);
    assert.equal(await fallback.locator('video[controls]').count(), 0);
    for (const {id, media} of films) {
      const figure = fallback.locator('figure:has(video#' + id + ')');
      const link = figure.locator('noscript a[href="/media/' + media + '.mp4"]');
      assert(await link.isVisible(), 'Missing no-JavaScript film link: ' + id);
      assert((await link.innerText()).trim(), 'Missing no-JavaScript link name: ' + id);
    }
    await fallback.close();
    console.log(engine, 'reduced motion, autoplay denial and no-JavaScript links passed');
  } finally { await browser.close(); }
}

(async () => {
  fs.mkdirSync(evidence, { recursive: true });
  if (!process.argv[2]) await new Promise(resolve => server.listen(0, '127.0.0.1', resolve));
  const url = process.argv[2] || 'http://127.0.0.1:' + server.address().port;
  for (const engine of ['chrome', 'webkit']) await test(url, engine);
  console.log('Installer verified', disk);
})().catch(err => { console.error(err); process.exitCode = 1; }).finally(() => server.close());
