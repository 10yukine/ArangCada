-- pgTAP: trips.updated_at never moves backwards (20261229180000).
begin;
select plan(4);
insert into auth.users (id, email, raw_user_meta_data)
values ('00000000-0000-0000-0000-0000000134a1', 'uf-a1@example.test',
        '{"display_name": "UF a1", "mobile_number": "+639170013401"}');
update public.profiles set phone_verified_at = now() where id = '00000000-0000-0000-0000-0000000134a1';
insert into public.trips (rider_id, toda_zone_id, status, ride_type, pickup, dropoff, idempotency_key, updated_at)
select '00000000-0000-0000-0000-0000000134a1', z.id, 'searching_driver', 'special',
       z.terminal_point, z.terminal_point, 'uf-t1', '2026-12-29 10:00:00+00'
  from public.toda_zones z where z.code = 'CAL-POB-01';
-- A write whose transaction started earlier (the late-committing cancel).
update public.trips set status = 'cancelled_by_rider', updated_at = '2026-12-29 09:59:59.8+00'
 where idempotency_key = 'uf-t1';
select is((select updated_at from public.trips where idempotency_key = 'uf-t1'),
          '2026-12-29 10:00:00.000001+00'::timestamptz, 'an earlier time becomes the stored time plus 1 microsecond');
update public.trips set pickup_label = 'Pickup' where idempotency_key = 'uf-t1';
select is((select updated_at from public.trips where idempotency_key = 'uf-t1'),
          '2026-12-29 10:00:00.000001+00'::timestamptz, 'an edit that keeps the time leaves it exactly as it was');
update public.trips set updated_at = '2026-12-29 10:05:00+00' where idempotency_key = 'uf-t1';
select is((select updated_at from public.trips where idempotency_key = 'uf-t1'),
          '2026-12-29 10:05:00+00'::timestamptz, 'a later time is kept as written');
select is((select status::text from public.trips where idempotency_key = 'uf-t1'), 'cancelled_by_rider',
          'the change itself goes through');
select * from finish();
rollback;
