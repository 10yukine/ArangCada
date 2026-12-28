const { test } = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');

// The loader is a plain function in the page script, between two markers.
const source = fs.readFileSync(path.join(__dirname, 'public/blue-line-ride.js'), 'utf8');
const body = source.split('// turn-loader:start')[1].split('// turn-loader:end')[0];
const makeTurnLoader = new Function(`${body}; return makeTurnLoader;`)();

function setup(concurrent = 2) {
  const frames = Array.from({ length: 36 }, (_, i) => `f${i}`);
  const images = [];
  const ready = [];
  const loader = makeTurnLoader(frames, i => ready.push(i), {
    concurrent,
    makeImage: () => { const im = { src: '' }; images.push(im); return im; },
  });
  const done = new Set();
  const loading = () => images
    .filter(im => im.src && im.onload && !done.has(im))
    .map(im => Number(im.src.slice(1)));
  const finish = i => {
    const im = images.find(x => x.src === `f${i}` && x.onload && !done.has(x));
    done.add(im);
    im.onload();
  };
  return { loader, loading, finish, ready, images };
}

test('nothing loads until the control is reached, then nearest first, two at a time', () => {
  const t = setup();
  assert.deepEqual(t.loading(), []);
  t.loader.start();
  assert.deepEqual(t.loading(), [0, 1]);
  t.finish(0);
  assert.deepEqual(t.loading(), [1, 35]);
});

test('a drag moves the queue to the frame it needs and drops frames far behind', () => {
  const t = setup();
  t.loader.start();
  t.finish(0);
  t.loader.aim(9);
  assert.deepEqual(t.loading().sort((a, b) => a - b), [9, 10]);
  // The far frames were cut off, not left holding the link.
  assert.ok(t.images.some(im => im.src === '' && im.onload === null));
  t.finish(9);
  assert.deepEqual(t.ready, [0, 9]);
});

test('a frame still loading shows the nearest loaded one, never nothing once one is in', () => {
  const t = setup();
  assert.equal(t.loader.nearest(5), null);
  t.loader.start();
  t.finish(0);
  t.finish(1);
  assert.equal(t.loader.get(5), null);
  assert.equal(t.loader.nearest(5).index, 1);
  assert.equal(t.loader.nearest(34).index, 0);
});

test('every frame loads in the end, each once', () => {
  const t = setup();
  t.loader.start();
  for (let guard = 0; guard < 100 && t.loading().length; guard++) t.finish(t.loading()[0]);
  assert.equal(new Set(t.ready).size, 36);
  assert.equal(t.ready.length, 36);
});
