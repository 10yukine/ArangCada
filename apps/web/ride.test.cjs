const { test } = require('node:test');
const assert = require('node:assert/strict');

// Browser check against Wrangler's extensionless routes. With Playwright and
// Chrome installed, set ARANGCADA_WEB_URL to the running site's origin.
const origin = process.env.ARANGCADA_WEB_URL;
test('the ride releases scrolling at Drivers and keeps Pickup behind the map', {
  skip: !origin && 'Set ARANGCADA_WEB_URL to run the browser check',
}, async (t) => {
  const { chromium } = require('playwright');
  const browser = await chromium.launch({ channel: 'chrome' });
  t.after(() => browser.close());
  for (const viewport of [{ width: 1440, height: 900 }, { width: 390, height: 844 }]) {
    const page = await browser.newPage({ viewport, reducedMotion: 'no-preference' });
    page.setDefaultTimeout(5000);
    await page.goto(new URL('/ph#drivers', origin).href);
    await page.locator('[data-person-art="0"]:enabled').waitFor();
    await page.evaluate(() => document.fonts.ready.then(() => true));
    const terminal = await page.evaluate(() => scrollY);
    // A decaying trackpad gesture still counts, even without a large first tick.
    await page.evaluate(() => {
      for (const deltaY of [-18, -16, -14, -12]) {
        document.body.dispatchEvent(new WheelEvent('wheel', { deltaY, bubbles: true, cancelable: true }));
      }
    });
    await page.waitForFunction(y => Math.abs(scrollY - y * .75) < 2, terminal);
    await page.mouse.wheel(0, 85);
    await page.waitForFunction(y => Math.abs(scrollY - y) < 2, terminal);
    // One ordinary wheel tick is below the ride's chapter-change threshold.
    await page.mouse.wheel(0, 40);
    await page.waitForFunction(y => scrollY > y + 20, terminal);
    await page.locator('.site-nav .download-jump').click();
    await page.waitForFunction(() => {
      const box = document.querySelector('.download-actions .cta').getBoundingClientRect();
      return box.top >= 0 && box.bottom <= innerHeight;
    });

    await page.evaluate(() => scrollTo({ top: document.body.scrollHeight, behavior: 'instant' }));
    const bottom = await page.evaluate(() => scrollY);
    const appearance = page.locator('.site-header select[data-appearance]');
    await appearance.focus();
    await appearance.selectOption('dark');
    assert.equal(await page.evaluate(() => scrollY), bottom);

    await page.goto(new URL('/ph#how-it-works', origin).href);
    const pickup = page.locator('.panel [data-open-map]');
    await pickup.waitFor();
    const before = await page.locator('.hold').boundingBox();
    await pickup.click();
    const modal = page.locator('#interactive-map[open]');
    await modal.waitFor();
    assert.deepEqual(await page.locator('.hold').boundingBox(), before);
    assert.ok(await modal.locator('.atlas-viewport').evaluate(el => el.scrollHeight === el.clientHeight));
    await page.keyboard.press('Escape');
    await modal.waitFor({ state: 'hidden' });
    assert.deepEqual(await page.locator('.hold').boundingBox(), before);
    await page.close();
  }
});
