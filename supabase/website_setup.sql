-- =====================================================================
-- OsteoCare website - extra Supabase setup
-- Run AFTER supabase_setup.sql (the one that created sensor_readings).
-- Supabase Dashboard -> SQL Editor -> New query -> paste -> Run
-- =====================================================================

-- Summarises readings into time buckets so the History and Advice pages
-- don't have to download hundreds of thousands of rows.
create or replace function public.readings_buckets(
  p_device         text,
  p_from           timestamptz,
  p_to             timestamptz default now(),
  p_bucket_seconds int         default 60
)
returns table (
  bucket      timestamptz,
  n           bigint,
  heel        real,  ball      real,  toe      real,   -- average kPa
  heel_peak   real,  ball_peak real,  toe_peak real,   -- highest kPa
  knee_avg    real,  knee_min  real,  knee_max real,   -- degrees
  gyro_peak   real,                                    -- fastest shank rotation, deg/s
  any_single  boolean                                  -- true if only one MPU was working
)
language sql
stable
security invoker
as $$
  select
    date_bin(make_interval(secs => greatest(p_bucket_seconds, 1)),
             recorded_at, timestamptz '2000-01-01')          as bucket,
    count(*)                                                 as n,
    avg(heel_kpa)::real, avg(ball_kpa)::real, avg(toe_kpa)::real,
    max(heel_kpa)::real, max(ball_kpa)::real, max(toe_kpa)::real,
    avg(knee_angle)::real, min(knee_angle)::real, max(knee_angle)::real,
    max(greatest(abs(shank_gx), abs(shank_gy), abs(shank_gz)))::real,
    bool_or(single_mpu)
  from public.sensor_readings
  where device_id = p_device
    and recorded_at >= p_from
    and recorded_at <  p_to
  group by 1
  order by 1;
$$;

grant execute on function public.readings_buckets(text, timestamptz, timestamptz, int)
  to anon, authenticated;

-- List of devices that have sent data (for the device picker)
create or replace view public.sensor_devices
with (security_invoker = true) as
  select device_id, max(recorded_at) as last_seen, count(*) as readings
  from public.sensor_readings
  group by device_id;

grant select on public.sensor_devices to anon, authenticated;
