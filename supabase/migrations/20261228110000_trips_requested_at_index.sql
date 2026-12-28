-- The hourly purge_trip_places job (20261002160000) filters trips by
-- requested_at alone, which no index covered, so every run read the whole
-- table. Audit finding F17; cheap now, and the table grows with every ride.
create index if not exists trips_requested_at_idx on public.trips (requested_at);
