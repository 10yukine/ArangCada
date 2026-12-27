-- Explicit grants for tables the apps read that earlier migrations left to
-- Supabase's old default privileges.
--
-- Supabase stopped granting new public tables to anon, authenticated and
-- service_role by default (new projects from May 30, 2026; existing projects
-- from Oct 30, 2026). Projects created before that keep the grants their
-- tables already had, so live is unaffected, but a fresh database built from
-- these migrations (local stack, a new project, a branch) gave signed-in users
-- "permission denied" on these tables.
--
-- Grants follow what the code does and nothing more. Row level security and
-- the earlier revokes stay as they are; these grants only let the policies
-- decide.

-- Signed-in users: select only. Every write to these tables goes through a
-- security definer function.
--   driver_documents   mobile driver checklist and photo path; admin review
--   complaints         admin safety and reviews pages; also read by the
--                      complaint_answers and commuter_strikes admin policies
--   trip_ratings       admin reviews; driver_average_ratings (security invoker)
--   fare_class_claims  mobile discount claim; admin claims page; storage policy
--                      discount_id_delete_rejected_by_admin
--   driver_invites     admin drivers page
--   admin_invites      admin admins page
--   admin_audit_logs   admin audit log and SOS acknowledgment
grant select on public.driver_documents  to authenticated;
grant select on public.complaints        to authenticated;
grant select on public.trip_ratings      to authenticated;
grant select on public.fare_class_claims to authenticated;
grant select on public.driver_invites    to authenticated;
grant select on public.admin_invites     to authenticated;
grant select on public.admin_audit_logs  to authenticated;

-- Edge Functions that use the service role key.
--   dispatch_fcm reads a user's push tokens.
grant select on public.push_tokens to service_role;
--   inbound-email stores reply routes with an upsert (Prefer:
--   resolution=merge-duplicates), which needs update as well as insert.
grant update on public.contact_email_reply_routes to service_role;
