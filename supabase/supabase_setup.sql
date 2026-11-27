-- =====================================================================
-- Knee Tracker - Supabase setup
-- Run once: Supabase Dashboard -> SQL Editor -> New query -> paste -> Run
-- =====================================================================

-- 1) Table for the ESP32 readings (column names match knee_tracker.ino)
create table if not exists public.sensor_readings (
  id           bigint generated always as identity primary key,
  recorded_at  timestamptz not null default now(),   -- time on the ESP32 (UTC, via NTP)
  device_id    text        not null default 'esp32-leg-01',

  -- foot pressure (kPa) and force (Newtons)
  heel_kpa real, ball_kpa real, toe_kpa real,
  heel_n   real, ball_n   real, toe_n   real,

  -- thigh MPU6050: accel X/Y/Z (g), gyro X/Y/Z (deg/s)
  thigh_ax real, thigh_ay real, thigh_az real,
  thigh_gx real, thigh_gy real, thigh_gz real,

  -- shank MPU6050
  shank_ax real, shank_ay real, shank_az real,
  shank_gx real, shank_gy real, shank_gz real,

  knee_angle  real,                 -- degrees
  single_mpu  boolean default false -- true = only one MPU working (thigh mirrors shank)
);

create index if not exists sensor_readings_time_idx
  on public.sensor_readings (device_id, recorded_at desc);

-- 2) Security: the ESP32 / app use the publishable (anon) key
alter table public.sensor_readings enable row level security;

drop policy if exists "device can insert readings" on public.sensor_readings;
create policy "device can insert readings"
  on public.sensor_readings for insert
  to anon, authenticated
  with check (true);

drop policy if exists "app can read readings" on public.sensor_readings;
create policy "app can read readings"
  on public.sensor_readings for select
  to anon, authenticated
  using (true);

-- 3) Turn on Realtime for this table (so apps get every new row instantly)
do $$
begin
  if not exists (
    select 1 from pg_publication_tables
    where pubname = 'supabase_realtime'
      and schemaname = 'public' and tablename = 'sensor_readings'
  ) then
    alter publication supabase_realtime add table public.sensor_readings;
  end if;
end $$;

-- ---------------------------------------------------------------------
-- Handy queries (run separately when needed)
-- ---------------------------------------------------------------------
-- Latest 20 readings:
--   select * from public.sensor_readings order by recorded_at desc limit 20;
--
-- Delete test data older than 1 day:
--   delete from public.sensor_readings where recorded_at < now() - interval '1 day';
