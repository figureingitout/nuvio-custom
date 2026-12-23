// Runs the YouTube tab's script in a real browser against stand-in pages.
// Usage: node scripts/tests/youtube-adblock.test.js
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const { chromium } = require('playwright');

const folder = path.join(__dirname, '../../iosApp/iosApp/YouTube');
const script = fs.readFileSync(path.join(folder, 'youtube-adblock.js'), 'utf8');
const rules = JSON.parse(fs.readFileSync(path.join(folder, 'youtube-content-rules.json'), 'utf8'));

const player = { adPlacements: [1], adSlots: [2], playerAds: [3], videoDetails: { title: 'Kept' } };
const page = `<!doctype html><head><script>var ytInitialPlayerResponse = ${JSON.stringify(player)};</script></head>
<body><ad-slot-renderer>ad</ad-slot-renderer><p id="kept">video</p>
<div class="html5-video-player" id="p"><button class="ytp-skip-ad-button" onclick="window.skipped=true">Skip</button></div></body>`;

(async () => {
    const browser = await chromium.launch();
    try {
        const context = await browser.newContext();
        await context.addInitScript({ content: script });
        await context.route('**/*', (route) => route.request().url().endsWith('/player')
            ? route.fulfill({ json: player })
            : route.fulfill({ contentType: 'text/html', body: page }));

        const tab = await context.newPage();
        const errors = [];
        tab.on('pageerror', (error) => errors.push(error.message));
        await tab.goto('https://m.youtube.com/');
        const clean = { videoDetails: { title: 'Kept' } };
        assert.deepEqual(await tab.evaluate(() => window.ytInitialPlayerResponse), clean);
        assert.deepEqual(await tab.evaluate(async () => (await fetch('/player')).json()), clean);
        assert.deepEqual(await tab.evaluate(async () => JSON.parse(await (await fetch('/player')).text())), clean);
        assert.deepEqual(await tab.evaluate((p) => JSON.parse(JSON.stringify([{ playerResponse: p }])), player), [{ playerResponse: clean }]);
        assert.deepEqual(await tab.evaluate(() => [JSON.parse('null'), JSON.parse('3'), JSON.parse('"a"'), JSON.parse('{"a":1}', (k, v) => v === 1 ? 2 : v)]), [null, 3, 'a', { a: 2 }]);
        assert.equal(await tab.locator('ad-slot-renderer').isVisible(), false);
        assert.equal(await tab.locator('#kept').isVisible(), true);
        await tab.waitForTimeout(700);
        assert.equal(await tab.evaluate(() => window.skipped), undefined);
        await tab.evaluate(() => document.getElementById('p').classList.add('ad-showing'));
        await tab.waitForFunction(() => window.skipped === true, null, { timeout: 2000 });
        assert.deepEqual(errors, []);

        await tab.goto('https://accounts.google.com/');
        assert.deepEqual(await tab.evaluate(() => window.ytInitialPlayerResponse), player);

        const blocked = (url) => rules.some((rule) => new RegExp(rule.trigger['url-filter']).test(url));
        for (const url of ['https://googleads.g.doubleclick.net/x', 'https://www.youtube.com/pagead/id', 'https://m.youtube.com/api/stats/ads?a=1']) assert.ok(blocked(url), url);
        for (const url of ['https://m.youtube.com/watch?v=1', 'https://rr1.googlevideo.com/videoplayback', 'https://m.youtube.com/api/stats/watchtime', 'https://accounts.google.com/']) assert.ok(!blocked(url), url);
        console.log('YouTube ad blocking: all checks passed');
    } finally {
        await browser.close();
    }
})().catch((error) => { console.error(error); process.exit(1); });
