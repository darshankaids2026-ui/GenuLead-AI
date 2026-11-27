-- =====================================================================
-- OsteoCare AI - gait pipeline migration (P0)
-- Run AFTER supabase_setup.sql and website_setup.sql.
-- Supabase Dashboard -> SQL Editor -> New query -> paste -> Run.
-- Safe to run twice (everything is "if not exists" / "or replace").
--
-- What it adds (nothing existing is renamed or dropped):
--   sensor_batches   1 row per ESP32 upload (~1 s, ~50 samples @ 50 Hz), realtime ON
--   gait_sessions    one recording / guided test per row (named gait_sessions because the
--                    FastAPI backend already owns a table called "sessions" in this database)
--   session_metrics  computed per-session results (JSON)
--   calibration      FSR zero offsets, body-weight reference, gyro offsets, standing pose
-- and a trigger that copies every 10th batch sample into the old sensor_readings table,
-- so live_view.html and readings_buckets() keep working.
-- =====================================================================

-- ---------------------------------------------------------------------
-- 1) sensor_batches
-- ---------------------------------------------------------------------
-- samples: JSON array of arrays, one per sample, fixed column order (see `fields`):
--   [t_ms, heel, ball, toe,
--    thigh_ax, thigh_ay, thigh_az, thigh_gx, thigh_gy, thigh_gz,
--    shank_ax, shank_ay, shank_az, shank_gx, shank_gy, shank_gz]
--   t_ms  = ESP32 millis() when the sample was taken
--   heel/ball/toe = FSR force estimate in N, NOT tared (the app subtracts its calibrated
--                   zero offset and normalises to % body weight)
--   accel in g, gyro in deg/s (firmware already removed its boot-time gyro bias)
create table if not exists public.sensor_batches (
  id           bigint generated always as identity primary key,
  device_id    text        not null default 'esp32-leg-01',
  seq          bigint      not null,              -- increments by 1 per batch (gap = lost batch)
  recorded_at  timestamptz,                       -- NTP time of the first sample (null if not synced)
  received_at  timestamptz not null default now(),
  t0_ms        bigint      not null,              -- device millis() of the first sample
  sample_hz    real        not null default 50,
  n            int         not null,              -- number of samples in this batch
  thigh_ok     boolean     not null default true,
  shank_ok     boolean     not null default true,
  fsr_sat      int[]       default '{0,0,0}',     -- samples with saturated ADC per zone (heel, ball, toe)
  dropped      int         default 0,             -- samples the ESP32 had to drop (queue full)
  fields       text[]      default array['t_ms','heel','ball','toe',
                                         'thigh_ax','thigh_ay','thigh_az','thigh_gx','thigh_gy','thigh_gz',
                                         'shank_ax','shank_ay','shank_az','shank_gx','shank_gy','shank_gz'],
  samples      jsonb       not null
);

create index if not exists sensor_batches_dev_time_idx
  on public.sensor_batches (device_id, received_at desc);

alter table public.sensor_batches enable row level security;

drop policy if exists "device can insert batches" on public.sensor_batches;
create policy "device can insert batches"
  on public.sensor_batches for insert to anon, authenticated with check (true);

drop policy if exists "app can read batches" on public.sensor_batches;
create policy "app can read batches"
  on public.sensor_batches for select to anon, authenticated using (true);

do $$
begin
  if not exists (select 1 from pg_publication_tables
                 where pubname = 'supabase_realtime' and schemaname = 'public'
                   and tablename = 'sensor_batches') then
    alter publication supabase_realtime add table public.sensor_batches;
  end if;
end $$;

-- ---------------------------------------------------------------------
-- 2) Backward compatibility: fan out every 10th sample (5 Hz) into sensor_readings
-- ---------------------------------------------------------------------
-- Old columns are kPa / N. Batches carry untared N, so kPa is computed with the
-- FSR402 area (1.70e-4 m^2) as in the firmware. Knee angle uses the old single-MPU
-- style estimate only as a placeholder (the app computes the real one).
create or replace function public.sensor_batches_fanout()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
declare
  s jsonb;
  i int := 0;
  base timestamptz := coalesce(new.recorded_at, new.received_at);
  t0 bigint := new.t0_ms;
begin
  for s in select * from jsonb_array_elements(new.samples) loop
    if i % 10 = 0 then
      insert into public.sensor_readings (
        recorded_at, device_id,
        heel_n, ball_n, toe_n, heel_kpa, ball_kpa, toe_kpa,
        thigh_ax, thigh_ay, thigh_az, thigh_gx, thigh_gy, thigh_gz,
        shank_ax, shank_ay, shank_az, shank_gx, shank_gy, shank_gz,
        knee_angle, single_mpu)
      values (
        base + make_interval(secs => ((s->>0)::bigint - t0) / 1000.0),
        new.device_id,
        (s->>1)::real, (s->>2)::real, (s->>3)::real,
        (s->>1)::real / 1.70e-4 / 1000, (s->>2)::real / 1.70e-4 / 1000, (s->>3)::real / 1.70e-4 / 1000,
        (s->>4)::real, (s->>5)::real, (s->>6)::real, (s->>7)::real, (s->>8)::real, (s->>9)::real,
        (s->>10)::real, (s->>11)::real, (s->>12)::real, (s->>13)::real, (s->>14)::real, (s->>15)::real,
        null,
        not (new.thigh_ok and new.shank_ok));
    end if;
    i := i + 1;
  end loop;
  return new;
end $$;

drop trigger if exists sensor_batches_fanout_trg on public.sensor_batches;
create trigger sensor_batches_fanout_trg
  after insert on public.sensor_batches
  for each row execute function public.sensor_batches_fanout();

-- ---------------------------------------------------------------------
-- 3) gait_sessions
-- ---------------------------------------------------------------------
create table if not exists public.gait_sessions (
  id          uuid primary key default gen_random_uuid(),
  user_id     uuid not null default auth.uid() references auth.users (id) on delete cascade,
  device_id   text,
  type        text not null default 'free'
              check (type in ('walk', 'chair_stand', 'tug', 'rom_test', 'balance', 'free')),
  started_at  timestamptz not null default now(),
  ended_at    timestamptz,
  is_demo     boolean not null default false,       -- recorded from demo/replay mode
  notes       text
);
create index if not exists gait_sessions_user_idx on public.gait_sessions (user_id, started_at desc);

-- ---------------------------------------------------------------------
-- 4) session_metrics (one row per session, JSON so metrics can grow without migrations)
-- ---------------------------------------------------------------------
create table if not exists public.session_metrics (
  session_id    uuid primary key references public.gait_sessions (id) on delete cascade,
  user_id       uuid not null default auth.uid() references auth.users (id) on delete cascade,
  computed_at   timestamptz not null default now(),
  app_version   text,
  metrics       jsonb not null,                   -- {steps, cadence, knee:{...}, pressure:{...}, ...}
  flags         jsonb not null default '[]',      -- [{code, severity, message}]
  score         real,                             -- gait quality 0-100 (P1)
  ai_advice     jsonb                             -- last AI response for this session (P1)
);

-- ---------------------------------------------------------------------
-- 5) calibration (history kept; the app uses the newest row per user+device)
-- ---------------------------------------------------------------------
create table if not exists public.calibration (
  id              uuid primary key default gen_random_uuid(),
  user_id         uuid not null default auth.uid() references auth.users (id) on delete cascade,
  device_id       text not null,
  created_at      timestamptz not null default now(),
  fsr_zero        jsonb not null,   -- {"heel": N, "ball": N, "toe": N}  foot lifted
  fsr_body_ref    real  not null,   -- summed (zeroed) FSR signal standing on the sensor foot = 100 %
  gyro_offset     jsonb not null,   -- {"thigh":[gx,gy,gz], "shank":[gx,gy,gz]} deg/s
  standing_pose   jsonb not null,   -- {"thigh_pitch":deg, "shank_pitch":deg, "thigh_roll":deg, "shank_roll":deg}
  quality         jsonb             -- {"sample_hz":.., "noise_dps":.., ...}
);
create index if not exists calibration_user_dev_idx
  on public.calibration (user_id, device_id, created_at desc);

-- ---------------------------------------------------------------------
-- 6) RLS: each signed-in user sees only their own sessions / metrics / calibration
-- ---------------------------------------------------------------------
alter table public.gait_sessions   enable row level security;
alter table public.session_metrics enable row level security;
alter table public.calibration     enable row level security;

do $$
declare t text;
begin
  foreach t in array array['gait_sessions', 'session_metrics', 'calibration'] loop
    execute format('drop policy if exists "own rows" on public.%I', t);
    execute format(
      'create policy "own rows" on public.%I for all to authenticated
         using (user_id = auth.uid()) with check (user_id = auth.uid())', t);
  end loop;
end $$;

-- ---------------------------------------------------------------------
-- Handy queries
-- ---------------------------------------------------------------------
--   select device_id, seq, n, received_at from public.sensor_batches order by id desc limit 10;
--   delete from public.sensor_batches where received_at < now() - interval '7 days';
