-- VANTHEX update: None violation, referrals, referral bonus approval, clan membership date.
-- Run this AFTER the original supabase/schema.sql in Supabase SQL Editor.

-- Existing account creation time is used as the initial clan join date.
alter table public.profiles
  add column if not exists clan_joined_at timestamptz;
update public.profiles
set clan_joined_at = created_at
where clan_joined_at is null;
alter table public.profiles
  alter column clan_joined_at set default now();
alter table public.profiles
  alter column clan_joined_at set not null;

create table if not exists public.referrals (
  id uuid primary key default gen_random_uuid(),
  referrer_id uuid not null references public.profiles(id) on delete cascade,
  referred_ign text not null check (length(trim(referred_ign)) between 1 and 60),
  referred_uid text not null check (length(trim(referred_uid)) between 1 and 60),
  status text not null default 'pending' check (status in ('pending','approved','rejected')),
  bonus_points integer not null default 0 check (bonus_points >= 0),
  admin_note text,
  created_at timestamptz not null default now(),
  reviewed_at timestamptz,
  reviewed_by uuid references public.profiles(id)
);

-- Prevent the same ROS Origin UID from being submitted more than once.
create unique index if not exists referrals_referred_uid_unique
  on public.referrals (lower(trim(referred_uid)));
create index if not exists referrals_referrer_created_idx
  on public.referrals (referrer_id, created_at desc);

alter table public.referrals enable row level security;
grant select, insert on public.referrals to authenticated;

drop policy if exists referrals_read_own_or_admin on public.referrals;
create policy referrals_read_own_or_admin
  on public.referrals for select to authenticated
  using (referrer_id = auth.uid() or public.is_vtx_admin());

drop policy if exists referrals_insert_own on public.referrals;
create policy referrals_insert_own
  on public.referrals for insert to authenticated
  with check (
    referrer_id = auth.uid()
    and status = 'pending'
    and bonus_points = 0
    and reviewed_at is null
    and reviewed_by is null
    and exists (select 1 from public.profiles p where p.id = auth.uid() and p.kicked = false)
  );

-- Admin-only review; approved referral bonus points are credited to the referrer's reward balance.
create or replace function public.admin_review_referral(
  p_referral_id uuid,
  p_status text,
  p_bonus_points integer default 0,
  p_admin_note text default null
) returns void
language plpgsql security definer set search_path = public as $$
declare r public.referrals;
begin
  if not public.is_vtx_admin() then raise exception 'Admin access required'; end if;
  if p_status not in ('approved','rejected') then raise exception 'Invalid referral status'; end if;
  if p_bonus_points < 0 or p_bonus_points > 100000 then raise exception 'Invalid referral bonus'; end if;
  if p_status = 'rejected' and p_bonus_points <> 0 then raise exception 'Rejected referrals cannot receive bonus points'; end if;
  select * into r from public.referrals where id = p_referral_id for update;
  if not found or r.status <> 'pending' then raise exception 'Referral not found or already reviewed'; end if;
  update public.referrals
    set status = p_status,
        bonus_points = case when p_status = 'approved' then p_bonus_points else 0 end,
        admin_note = nullif(trim(coalesce(p_admin_note,'')),''),
        reviewed_at = now(),
        reviewed_by = auth.uid()
    where id = p_referral_id;
  if p_status = 'approved' and p_bonus_points > 0 then
    update public.profiles set points_balance = points_balance + p_bonus_points where id = r.referrer_id;
  end if;
  insert into public.moderation_logs(user_id,admin_id,action,details)
  values(r.referrer_id,auth.uid(),'referral_' || p_status,
         'Referral ' || r.referred_ign || ' (UID ' || r.referred_uid || '); bonus points: ' || case when p_status='approved' then p_bonus_points else 0 end);
end;
$$;
revoke all on function public.admin_review_referral(uuid,text,integer,text) from public, anon;
grant execute on function public.admin_review_referral(uuid,text,integer,text) to authenticated;

-- Updated moderation function: selecting None clears the violation and suspension.
-- Remove the previous four-argument version so calls cannot resolve ambiguously.
drop function if exists public.admin_moderate_player(uuid,text,text,text);
create or replace function public.admin_moderate_player(
  p_user_id uuid,
  p_violation text,
  p_player_tag text,
  p_vip_level text,
  p_clan_joined_at timestamptz default null
) returns void
language plpgsql security definer set search_path = public as $$
declare months integer;
begin
  if not public.is_vtx_admin() then raise exception 'Admin access required'; end if;
  if p_player_tag not in ('Competitive Player','Clan Officer','Recruitment Head','Content Creator','Clan Live Caster','Casual Player') then raise exception 'Invalid player tag'; end if;
  if p_vip_level not in ('Recruit','VIP 1','VIP 2','VIP 3','VIP 4','VIP 5','VIP 6','VIP 7','VIP 8','VIP 9','VIP 10') then raise exception 'Invalid VIP level'; end if;
  if p_violation not in ('None','Sexual Behaviour','Attitude Behaviour','Cheating Behaviour') then raise exception 'Invalid violation'; end if;
  months := case p_violation when 'Sexual Behaviour' then 3 when 'Attitude Behaviour' then 1 when 'Cheating Behaviour' then 6 else null end;
  update public.profiles
    set violation_type = case when p_violation='None' then null else p_violation end,
        suspended_until = case when p_violation='None' then null else now()+make_interval(months=>months) end,
        player_tag = p_player_tag,
        vip_level = p_vip_level,
        clan_joined_at = coalesce(p_clan_joined_at,clan_joined_at)
    where id = p_user_id;
  insert into public.moderation_logs(user_id,admin_id,action,details)
  values(p_user_id,auth.uid(),'player_record_updated',
    'Violation: ' || p_violation || '; classification: ' || p_player_tag || '; loyalty: ' || p_vip_level);
end;
$$;
revoke all on function public.admin_moderate_player(uuid,text,text,text,timestamptz) from public, anon;
grant execute on function public.admin_moderate_player(uuid,text,text,text,timestamptz) to authenticated;

-- Add referrals to realtime publication where supported.
do $$ begin
  alter publication supabase_realtime add table public.referrals;
exception when duplicate_object then null; when undefined_object then null; end $$;
