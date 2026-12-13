// Deliberately overlap real browser requests to check that the latest choice wins.
const assert = require('node:assert/strict');
const { mkdtempSync, readFileSync, rmSync } = require('node:fs');
const { tmpdir } = require('node:os');
const path = require('node:path');
const { once } = require('node:events');
const net = require('node:net');
const browserType = require('playwright')[process.env.TEST_BROWSER || 'chromium'];
const { start } = require('./charts.cjs');
const { record } = require('./record.cjs');

const deferred = () => { let resolve; const promise = new Promise(r => { resolve = r; }); return { promise, resolve }; };
async function run() {
  const project = path.resolve(__dirname, '..');
  const data = mkdtempSync(path.join(tmpdir(), 'typer-navigation-'));
  const probe = net.createServer().listen(0, '127.0.0.1');
  await once(probe, 'listening');
  const port = probe.address().port;
  await new Promise(resolve => probe.close(resolve));
  const { server, base } = await start(path.join(project, 'build/typer'), path.join(project, 'build/packs'), data, port);
  const browser = process.env.BROWSER_WS_ENDPOINT ? await browserType.connect(process.env.BROWSER_WS_ENDPOINT) : await browserType.launch({ headless: true });
  const failures = [];
  async function check(name, test) {
    const context = await browser.newContext();
    const release = deferred();
    try { await test(context, release); console.log(`PASS ${name}`); }
    catch (error) { failures.push(name); console.error(`FAIL ${name}: ${error.message}`); }
    finally { release.resolve(); await context.close(); }
  }
  try {
    await check('an interrupted rename keeps the form and can be retried', async context => {
      const saved = await context.request.post(base + '/results', {
        headers: {origin: base, 'content-type': 'application/octet-stream'}, data: record(201),
      });
      assert.equal(saved.status(), 201);
      const page = await context.newPage();
      await page.goto(base + '/me');
      const form = page.locator('form[action="/me/name"]');
      const input = form.locator('input[name="name"]');
      await input.fill('Fresh name');
      await page.route('**/me/name', route => route.abort('internetdisconnected'));
      await form.getByRole('button').click();
      await page.getByRole('alert').waitFor();
      assert.equal(page.url(), base + '/me');
      assert.equal(await input.inputValue(), 'Fresh name');
      await page.unroute('**/me/name');
      await form.getByRole('button').click();
      await page.getByRole('link', { name: 'Fresh name' }).waitFor();
      await page.reload();
      assert.equal(await input.inputValue(), 'Fresh name');
    });
    await check('book search, exact link, Unicode result and ordered continuation', async context => {
      const page = await context.newPage();
      await page.goto(base + '/books');
      const search = page.locator('[data-filter]');
      await search.fill('povesti');
      assert.equal(await page.locator('.shelf li:visible').count(), 1);
      await search.press('Enter');
      const text = page.locator('#words-text');
      await page.waitForFunction(() => document.getElementById('words-text')?.textContent.length);
      const first = await text.textContent();
      assert.match(first, /^Dacă mergeau voinicii/);
      assert.equal(new URL(page.url()).searchParams.get('id'), '62916001');
      const saved = page.waitForResponse(r => r.url() === base + '/results');
      await page.keyboard.type(first, {delay: 55});
      const response = await saved;
      assert.equal(response.status(), 201);
      const tampered = Buffer.from(response.request().postDataBuffer());
      tampered.writeInt32LE(62916002, 12);
      const rejected = await context.request.post(base + '/results', {
        headers: {origin: base, 'content-type': 'application/octet-stream'}, data: tampered,
      });
      assert.equal(rejected.status(), 400);
      const next = page.getByRole('link', {name: 'next excerpt'});
      const href = '/?mode=quote&lang=romanian_books&id=62916002';
      assert.equal(await next.getAttribute('href'), href);
      await page.locator('[data-result-link]:visible').click();
      await page.waitForURL(/\/results\/\d+$/);
      assert.equal(await next.getAttribute('href'), href);
      await next.click();
      await page.waitForURL(base + href);
      await page.waitForFunction(() => document.getElementById('words-text')?.textContent.length);
      assert.notEqual(await text.textContent(), first);
      await page.keyboard.press('Tab');
      await page.waitForFunction(() => !location.search.includes('id='));
      assert.equal((await context.request.get(base + href + '000')).status(), 404);
    });
    await check('an old queue continues across length and language switches', async context => {
      await context.addCookies([
        { name: 'typer_queue', value: '12ab.51', url: base },
        { name: 'typer_setup', value: encodeURIComponent('mode=quote&lang=english_1k&q=2'), url: base, httpOnly: true },
      ]);
      const page = await context.newPage();
      const open = async setup => {
        await page.goto(base + '/?mode=quote&' + setup);
        await page.waitForFunction(() => document.getElementById('words-text')?.textContent.length);
        return page.locator('#typer-config').evaluate(el => JSON.parse(el.textContent));
      };
      const first = await open('lang=romanian_books&q=2');
      assert.equal(first.queue.from, 0);
      const old = await open('lang=english_1k&q=2');
      assert.deepEqual(old.queue, {seed: '12ab', from: 51});
      await open('lang=english&q=4');
      const book = await open('lang=romanian_books&q=8');
      assert.equal(book.queue.from, 0);
      assert.equal(new Set(book.quotes.map(q => q.id)).size, 20);
      const back = await open('lang=english&q=2');
      assert.deepEqual(back.queue, {seed: '12ab', from: 52});
      assert.deepEqual(back.quotes[0], old.quotes[1]);
      await page.goto(base + '/?mode=quote&lang=greek');
      assert.equal(new URL(page.url()).pathname, '/languages');
      assert.match(await page.locator('main').innerText(), /No quote collection for greek/);
    });
    await check('a language without medium quotes opens an available quote and remembers it', async context => {
      const page = await context.newPage();
      await page.goto(base + '/?mode=quote&q=2&lang=slovak');
      await page.waitForFunction(() => document.getElementById('words-text')?.textContent.trim());
      assert.equal(new URL(page.url()).searchParams.get('q'), '15');
      const lengths = page.locator('nav.bar .set:not([inert]) a');
      assert.deepEqual(await lengths.allTextContents(), ['all', 'short']);
      await page.goto(base + '/');
      await page.waitForFunction(() => document.getElementById('words-text')?.textContent.trim());
      const config = await page.locator('#typer-config').evaluate(node => JSON.parse(node.textContent));
      assert.equal(config.language, 'slovak');
      assert.equal(config.quoteGroups, 15);
    });
    await check('last settings change survives reordered request delivery', async (context, release) => {
      const first = deferred();
      let posts = 0;
      await context.route('**/settings', async route => {
        if (route.request().method() === 'POST' && ++posts === 1) { first.resolve(); await release.promise; }
        await route.continue();
      });
      const page = await context.newPage();
      await page.goto(base + '/settings');
      await page.locator('input[name="caret"][value="fast"]').check();
      await first.promise;
      await page.locator('input[name="caret"][value="slow"]').check();
      // The old implementation sends the second request immediately. Give it
      // time to overtake; the fixed implementation queues it behind the first.
      await page.waitForTimeout(250);
      const completed = page.waitForResponse(res => res.url() === base + '/settings' && res.request().method() === 'POST' && res.request().postData().includes('caret=fast'));
      release.resolve();
      await (await completed).finished();
      await page.waitForFunction(() => !document.querySelector('[data-saved]').hidden);
      await page.waitForTimeout(100);
      await page.reload();
      assert.equal(await page.locator('input[name="caret"][value="slow"]').isChecked(), true);
    });
    await check('cancelled language load cannot replace the current language', async (context, release) => {
      const started = deferred();
      const drained = deferred();
      await context.route('**/packs/japanese_hiragana.bin', async route => {
        started.resolve(); await release.promise; await route.continue(); drained.resolve();
      });
      const page = await context.newPage();
      const errors = [];
      page.on('pageerror', error => errors.push(error.message));
      await page.goto(base + '/languages?mode=words&n=10');
      await page.locator('a[href="/?mode=words&n=10&lang=japanese_hiragana"]').click();
      await started.promise;
      await page.locator('a[href="/?mode=words&n=10&lang=russian"]').click();
      await page.waitForURL(/lang=russian/);
      await page.waitForFunction(() => document.getElementById('words-text')?.textContent.length > 0);
      const loaded = page.waitForResponse('**/packs/japanese_hiragana.bin');
      release.resolve(); await drained.promise; await (await loaded).finished();
      await page.waitForTimeout(100);
      const before = await page.locator('#words-text').textContent();
      await page.keyboard.press('Tab');
      await page.waitForFunction(old => document.getElementById('words-text').textContent !== old, before);
      const words = await page.locator('#words-text').textContent();
      const bytes = readFileSync(path.join(project, 'build/packs/lang/russian.bin'));
      const count = bytes.readUInt32LE(8), at = (16 + bytes.readUInt32LE(12) + 3) & ~3;
      const blob = at + (count + 1) * 4;
      const allowed = new Set(Array.from({ length: count }, (_, i) => bytes.subarray(blob + bytes.readUInt32LE(at + i * 4), blob + bytes.readUInt32LE(at + (i + 1) * 4)).toString()));
      assert(words.trim().split(/\s+/).every(word => allowed.has(word)), 'text changed to the cancelled language');
      assert.deepEqual(errors, []);
    });
    await check('leaving an exhausted quote queue cancels its pending restart', async (context, release) => {
      const started = deferred();
      await context.route('**/quotes?**', async route => { started.resolve(); await release.promise; await route.continue(); });
      const page = await context.newPage();
      const errors = [];
      page.on('pageerror', error => errors.push(error.message));
      await page.goto(base + '/?mode=quote&q=1');
      await page.waitForFunction(() => document.getElementById('words-text')?.textContent.length > 0);
      for (let i = 1; i < 20; i++) {
        const before = await page.locator('#words-text').textContent();
        await page.keyboard.press('Tab');
        await page.waitForFunction(old => document.getElementById('words-text').textContent !== old, before);
      }
      await started.promise;
      await page.keyboard.press('Tab');
      await page.locator('a[href="/settings"]').click();
      await page.waitForURL(base + '/settings');
      const loaded = page.waitForResponse('**/quotes?**');
      release.resolve(); await (await loaded).finished();
      await page.waitForTimeout(100);
      assert.deepEqual(errors, []);
      assert.equal(await page.locator('main').getAttribute('data-page'), 'settings');
    });
    await check('a failed quote refill keeps the stage and retries at the same position', async context => {
      let online = false;
      const positions = [];
      await context.route('**/quotes?**', async route => {
        positions.push(new URL(route.request().url()).searchParams.get('from'));
        if (online) await route.continue();
        else await route.abort('internetdisconnected');
      });
      const page = await context.newPage();
      await page.goto(base + '/?mode=quote&q=1');
      const config = await page.locator('#typer-config').evaluate(node => JSON.parse(node.textContent));
      const position = async () => page.evaluate(() => document.cookie.match(/typer_queue=[^.]+\.(\d+)/)?.[1]);
      for (let i = 1; i <= config.quotes.length; i++) {
        await page.waitForFunction(expected => document.cookie.includes('typer_queue=' + expected),
          config.queue.seed + '.' + (config.queue.from + i));
        await page.locator('#typer-input').press('Tab');
      }
      const retry = page.getByRole('button', { name: 'Try again' });
      await retry.waitFor({ timeout: 3000 });
      const last = Number(await position());
      assert.equal(last, config.queue.from + config.quotes.length);
      assert((await page.locator('#words-text').textContent()).trim().length > 0);
      online = true;
      await retry.click();
      await page.waitForFunction(expected => document.cookie.includes('typer_queue=' + expected), config.queue.seed + '.' + (last + 1));
      assert(positions.every(value => Number(value) === last));
      assert.equal(await retry.count(), 0);
      await page.keyboard.type('a');
      assert.equal(await page.locator('#typer-input').inputValue(), ' a');
    });
    assert.deepEqual(failures, []);
  } finally {
    await browser.close();
    const exited = once(server, 'exit'); server.kill('SIGTERM'); await exited;
    rmSync(data, { recursive: true, force: true });
  }
}
run().catch(error => { console.error(error); process.exitCode = 1; });
