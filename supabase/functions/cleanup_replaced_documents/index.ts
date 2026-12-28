// Scheduled clean-up of replaced, never-approved driver document files.
// See cleanup.ts for the flow; the schedule sends x-cleanup-secret.
import { handle } from "./cleanup.ts";

Deno.serve((req) =>
  handle(req, {
    supabaseUrl: Deno.env.get("SUPABASE_URL") ?? "",
    serviceRoleKey: Deno.env.get("SUPABASE_SERVICE_ROLE_KEY") ?? "",
    secret: Deno.env.get("DOCUMENT_CLEANUP_SECRET") ?? "",
  })
);
