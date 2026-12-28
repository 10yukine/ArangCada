// Run: node --test supabase/functions/cleanup_replaced_documents/cleanup_test.ts
import { test } from "node:test";
import { strict as assert } from "node:assert";
import { handle } from "./cleanup.ts";

const config = { supabaseUrl: "https://db.example.test", serviceRoleKey: "service", secret: "s3cret" };

function mockFetch(storageStatus: (path: string) => number) {
  const finished: { id: string; error: string | null }[] = [];
  const removed: string[] = [];
  globalThis.fetch = (async (input: string | URL, init: RequestInit = {}) => {
    const url = String(input);
    const body = init.body ? JSON.parse(String(init.body)) : null;
    if (url.endsWith("/rpc/claim_document_file_cleanup")) {
      return new Response(JSON.stringify([
        { id: "q1", storage_path: "d/mtop-1.jpg" },
        { id: "q2", storage_path: "d/toda-2.jpg" },
      ]), { status: 200 });
    }
    if (url.endsWith("/rpc/finish_document_file_cleanup")) {
      finished.push({ id: body.p_id, error: body.p_error });
      return new Response(null, { status: 204 });
    }
    if (url.endsWith("/storage/v1/object/driver-documents")) {
      assert.equal(init.method, "DELETE");
      removed.push(...body.prefixes);
      const status = storageStatus(body.prefixes[0]);
      return new Response(status === 200 ? "[]" : "{}", { status });
    }
    throw new Error(`unexpected ${url}`);
  }) as typeof fetch;
  return { finished, removed };
}

const post = (secret?: string) =>
  new Request("https://fn.example.test", {
    method: "POST",
    headers: secret === undefined ? {} : { "x-cleanup-secret": secret },
  });

test("without the secret nothing is read or deleted", async () => {
  const calls = mockFetch(() => 200);
  assert.equal((await handle(post("s3cres"), config)).status, 401);
  assert.equal((await handle(post(), config)).status, 401);
  assert.equal((await handle(post(""), { ...config, secret: "" })).status, 401);
  assert.deepEqual(calls.removed, []);
});

test("each claimed file is removed and reported, a failure kept for a retry", async () => {
  const calls = mockFetch((path) => (path === "d/toda-2.jpg" ? 503 : 200));
  const res = await handle(post("s3cret"), config);
  assert.equal(res.status, 200);
  assert.deepEqual(await res.json(), { deleted: 1, failed: 1 });
  assert.deepEqual(calls.removed, ["d/mtop-1.jpg", "d/toda-2.jpg"]);
  assert.deepEqual(calls.finished, [
    { id: "q1", error: null },
    { id: "q2", error: "Storage: 503" },
  ]);
});
