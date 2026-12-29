import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { stripTypeScriptTypes } from 'node:module';
import { test } from 'node:test';
import vm from 'node:vm';

// Runs the real handler with the database, Google sign-in and FCM mocked.
const source = stripTypeScriptTypes(
  readFileSync(new URL('./index.ts', import.meta.url), 'utf8')
    .replace(/^import .*from .*;\s*$/gm, ''),
);

async function send(record, secret = 'shared') {
  const pushed = [];
  let handler;
  const env = {
    WEBHOOK_SECRET: 'shared',
    FIREBASE_SERVICE_ACCOUNT_KEY: JSON.stringify({ project_id: 'p' }),
  };
  const tokens = {
    select: () => tokens,
    eq: (_, id) => ((tokens.asked = id), tokens),
    order: () => tokens,
    limit: async () => ({ data: [{ fcm_token: 't' }] }),
  };
  vm.runInNewContext(source, {
    console: { log() {}, error() {} },
    Response,
    AbortSignal,
    Deno: { env: { get: (name) => env[name] } },
    JWT: class { authorize = async () => ({ access_token: 'a' }); },
    createClient: () => ({ from: () => tokens }),
    fetch: async (_, options) => {
      pushed.push(JSON.parse(options.body).message);
      return new Response('{}');
    },
    serve: (fn) => { handler = fn; },
  });
  const response = await handler(new Request('https://x.test', {
    method: 'POST',
    headers: { 'x-webhook-secret': secret },
    body: JSON.stringify({ record }),
  }));
  return { status: response.status, push: pushed[0], asked: tokens.asked };
}

const paper = (days_left, document_type = 'drivers_license') =>
  ({ status: 'document_expiring', driver_id: 'd1', document_type, days_left });

test('a paper about to run out tells its driver', async () => {
  const { push, asked } = await send(paper(7));
  assert.equal(asked, 'd1');
  assert.equal(push.notification.title, "Your driver's license expires in 7 days");
  // FCM refuses a message whose data holds anything but text.
  assert.deepEqual({ ...push.data }, {
    type: 'document_expiring', document_type: 'drivers_license', target_role: 'driver',
  });
  assert.match((await send(paper(0))).push.notification.title, /expires today$/);
  assert.match((await send(paper(1, 'or_cr'))).push.notification.title, /^Your OR\/CR expires tomorrow$/);
  assert.match((await send(paper(-2))).push.notification.body, /can't get bookings/);
  // Build 4063 can't open an upload screen from the push, so the text names no tap.
  assert.doesNotMatch((await send(paper(-2))).push.notification.body, /Tap/);
  assert.match((await send({ ...paper(1), waiting: true })).push.notification.body, /still waiting for review/);
});

test('trips still say which trip', async () => {
  const { push } = await send({ status: 'arrived', id: 'trip-1', rider_id: 'r1' });
  assert.deepEqual({ ...push.data }, { type: 'ride_updated', trip_id: 'trip-1', target_role: 'commuter' });
});

test('nothing goes out without the shared secret', async () => {
  const { status, push } = await send(paper(7), 'wrong');
  assert.equal(status, 401);
  assert.equal(push, undefined);
});

test('a secret that only starts or ends like the real one is refused', async () => {
  for (const secret of ['shar', 'shared!', '', 'sharee']) {
    const { status, push } = await send(paper(7), secret);
    assert.equal(status, 401, secret);
    assert.equal(push, undefined);
  }
});
