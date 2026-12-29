-- Build 4065 asks for trips.receipt_ref in its trip summaries (older
-- receipts by id, history pages), but no migration ever made that column,
-- so PostgREST would refuse the whole query. Found by the app contract test
-- (123). A nullable column with no default is added without rewriting the
-- table; the app already falls back to "TRIP-<first part of id>" when it is
-- empty. Nothing writes it yet.
alter table public.trips add column if not exists receipt_ref text;
comment on column public.trips.receipt_ref is
  'Printed receipt reference. Empty until one is issued; the apps show TRIP-<id prefix> meanwhile.';
