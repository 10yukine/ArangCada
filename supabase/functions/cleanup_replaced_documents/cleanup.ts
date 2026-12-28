// Deletes replaced driver document files that were never approved.
//
// A replacement queues the old file in the database (20261228120000), in the
// same transaction that saves the new one. This function, run on a schedule,
// takes queued files that are not in use and were never approved, removes
// them through the Storage API, and reports each result back: a deletion is
// recorded once in the audit log; a failure is kept for admins and retried
// later with a back-off. Approved files are never handed out.
//
// Kept free of Deno-only APIs so Node can test it (cleanup_test.ts).

export type Config = { supabaseUrl: string; serviceRoleKey: string; secret: string };

const BUCKET = "driver-documents";

const json = (status: number, body: unknown) =>
  new Response(JSON.stringify(body), {
    status,
    headers: { "Content-Type": "application/json", "Cache-Control": "no-store" },
  });

// Compares without stopping at the first different character.
export function sameSecret(given: string, expected: string): boolean {
  const a = new TextEncoder().encode(given);
  const b = new TextEncoder().encode(expected);
  let diff = a.length ^ b.length;
  for (let i = 0; i < Math.max(a.length, b.length); i++) {
    diff |= (a[i] ?? 0) ^ (b[i] ?? 0);
  }
  return diff === 0 && expected.length > 0;
}

export async function handle(req: Request, config: Config): Promise<Response> {
  if (req.method !== "POST") return json(405, { error: "POST only" });
  if (!sameSecret(req.headers.get("x-cleanup-secret") ?? "", config.secret)) {
    return json(401, { error: "unauthorized" });
  }
  const headers = {
    apikey: config.serviceRoleKey,
    Authorization: `Bearer ${config.serviceRoleKey}`,
    "Content-Type": "application/json",
  };
  const rpc = (name: string, body: unknown) =>
    fetch(`${config.supabaseUrl}/rest/v1/rpc/${name}`, {
      method: "POST", headers, body: JSON.stringify(body),
    });

  const claimed = await rpc("claim_document_file_cleanup", { p_limit: 50 });
  if (!claimed.ok) return json(502, { error: "could not read the queue" });
  const rows = (await claimed.json()) as { id: string; storage_path: string }[];

  let deleted = 0, failed = 0;
  for (const row of rows) {
    let error: string | null = null;
    try {
      const removed = await fetch(`${config.supabaseUrl}/storage/v1/object/${BUCKET}`, {
        method: "DELETE", headers, body: JSON.stringify({ prefixes: [row.storage_path] }),
      });
      // A file already gone comes back as an empty list; that counts as done.
      if (!removed.ok) error = `Storage: ${removed.status}`;
    } catch (_) {
      error = "Storage: unreachable";
    }
    const finished = await rpc("finish_document_file_cleanup", { p_id: row.id, p_error: error });
    if (error || !finished.ok) failed++; else deleted++;
  }
  return json(200, { deleted, failed });
}
