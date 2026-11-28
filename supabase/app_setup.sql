-- =====================================================================
-- OsteoCare AI app - OPTIONAL extra Supabase setup
-- Run AFTER supabase_setup.sql and website_setup.sql.
-- Supabase Dashboard -> SQL Editor -> New query -> paste -> Run
--
-- Adds daily_steps(), used by the Home screen "Steps" card. Without it the
-- app still works: it counts today's steps on the phone and shows "–" for
-- earlier days. Nothing is renamed and no table is changed.
-- =====================================================================

-- Counts heel strikes per local day from public.sensor_readings.
-- A heel strike is the heel pressure rising through the midpoint between
-- that day's quiet level (5th percentile) and its loaded level (95th
-- percentile). Using the device's own levels means a constant heel preload
-- is not counted. The insole is on one foot, so steps = strikes * 2.
create or replace function public.daily_steps(
  p_device             text,
  p_from               timestamptz,
  p_to                 timestamptz default now(),
  p_utc_offset_minutes int         default 330   -- India Standard Time
)
returns table (day date, steps bigint)
language sql
stable
security invoker
as $$
  with r as (
    select
      (recorded_at + make_interval(mins => p_utc_offset_minutes))::date as d,
      recorded_at,
      heel_kpa
    from public.sensor_readings
    where device_id = p_device
      and recorded_at >= p_from
      and recorded_at <  p_to
      and heel_kpa is not null
  ),
  lv as (
    select d,
           percentile_cont(0.05) within group (order by heel_kpa) as lo,
           percentile_cont(0.95) within group (order by heel_kpa) as hi
    from r group by d
  ),
  x as (
    select r.d, r.heel_kpa, lv.lo, lv.hi,
           lag(r.heel_kpa) over (partition by r.d order by r.recorded_at) as prev
    from r join lv using (d)
  )
  select d as day,
         2 * count(*) filter (
           where hi - lo >= 15                          -- heel signal actually moves
             and heel_kpa >= lo + 0.5 * (hi - lo)
             and coalesce(prev, lo) < lo + 0.5 * (hi - lo)
         ) as steps
  from x
  group by d
  order by d;
$$;

grant execute on function public.daily_steps(text, timestamptz, timestamptz, int)
  to anon, authenticated;
