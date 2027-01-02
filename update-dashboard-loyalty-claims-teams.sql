-- VANTHEX dashboard, VIP loyalty, team roster dropdown and diamond-claim balance update
-- Run ONCE in the EXISTING VANTHEX Supabase project, after the existing schema,
-- diamond/teams/merch migration and team-roster migration have been installed.
-- This migration does not create a new project or replace existing member data.

-- 1) Lifetime VIP points. One VIP point is awarded for each DIAS actually released.
alter table public.profiles
  add column if not exists vip_points bigint not null default 0;

-- Backfill the current lifetime released-DIAS total so existing released claims count.
update public.profiles p
set vip_points = coalesce((
  select sum(c.dias)::bigint
  from public.claims c
  where c.user_id = p.id and c.status = 'released'
), 0);

-- 2) Protect VIP points and VIP rank from direct member edits.
-- Admins continue to change vip_level using the existing admin moderation RPC.
create or replace function public.vtx_protect_vip_fields()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  if auth.uid() is not null
     and not public.is_vtx_admin()
     and (new.vip_level is distinct from old.vip_level
          or new.vip_points is distinct from old.vip_points) then
    raise exception 'Only VANTHEX administrators can change VIP rank or VIP points';
  end if;
  return new;
end;
$$;

drop trigger if exists protect_vtx_vip_fields on public.profiles;
create trigger protect_vtx_vip_fields
before update on public.profiles
for each row execute function public.vtx_protect_vip_fields();

-- 3) Diamond reward claims deduct only the selected tier cost.
-- Remaining points stay in points_balance and can be used toward a later claim.
create or replace function public.request_reward_claim(
  p_points integer,
  p_dias integer,
  p_method text,
  p_account_name text,
  p_account_number text,
  p_notes text default null
) returns uuid
language plpgsql
security definer
set search_path = public
as $$
declare
  bal integer;
  expected integer;
  new_id uuid;
begin
  if auth.uid() is null then raise exception 'Sign in required'; end if;
  if not public.is_reward_eligible(auth.uid()) then raise exception 'Account is not eligible for rewards'; end if;
  -- Regular milestones: 3,000, 5,000, ... 49,000 points.
  -- The final capped milestone is exactly 50,000 points.
  if not (
    p_points = 50000
    or (p_points >= 3000 and p_points <= 49000 and mod(p_points - 3000, 2000) = 0)
  ) then
    raise exception 'Invalid reward level. Choose a listed 2,000-point milestone or the final 50,000-point tier.';
  end if;
  expected := case
    when p_points = 50000 then 7500
    else 300 + ((p_points - 3000) / 2000) * 300
  end;
  if expected <> p_dias then raise exception 'Invalid diamond reward for this level'; end if;
  if coalesce(trim(p_account_name), '') = '' or coalesce(trim(p_account_number), '') = '' then
    raise exception 'Payout details are required';
  end if;

  select points_balance into bal
  from public.profiles
  where id = auth.uid()
  for update;

  if bal is null or bal < p_points then raise exception 'Not enough verified points for this level'; end if;
  if exists (
    select 1 from public.claims
    where user_id = auth.uid() and status in ('pending','approved')
  ) then
    raise exception 'You already have an active claim awaiting admin processing';
  end if;

  insert into public.claims(
    user_id, points, dias, payout_method, payout_account_name,
    payout_account_number, payout_notes
  )
  values(
    auth.uid(), p_points, p_dias, trim(p_method), trim(p_account_name),
    trim(p_account_number), p_notes
  )
  returning id into new_id;

  update public.profiles
  set points_balance = bal - p_points
  where id = auth.uid();

  return new_id;
end;
$$;

revoke all on function public.request_reward_claim(integer,integer,text,text,text,text) from public, anon;
grant execute on function public.request_reward_claim(integer,integer,text,text,text,text) to authenticated;

-- 4) Award VIP points only when an approved diamond claim is marked RELEASED.
-- Each released DIAS = one VIP point. Pending/rejected claims earn no VIP points.
create or replace function public.admin_release_claim(p_claim_id uuid)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  released_user uuid;
  released_dias integer;
begin
  if not public.is_vtx_admin() then raise exception 'Admin access required'; end if;

  update public.claims
  set status = 'released', released_at = now()
  where id = p_claim_id and status = 'approved'
  returning user_id, dias into released_user, released_dias;

  if not found then raise exception 'Only approved claims can be released'; end if;

  update public.profiles
  set vip_points = vip_points + released_dias
  where id = released_user;
end;
$$;

revoke all on function public.admin_release_claim(uuid) from public, anon;
grant execute on function public.admin_release_claim(uuid) to authenticated;

-- 5) Team roster registration: validate selected profile IDs server-side.
-- The signed-in account is the leader; the leader dropdown must submit their own ID.
-- Duo = 2 teammates, Squad = 4 teammates, Fireteam = 5 teammates, plus the leader.
alter table public.team_registrations
  add column if not exists members jsonb not null default '[]'::jsonb;

drop policy if exists team_registrations_read_own_or_admin on public.team_registrations;
drop policy if exists team_registrations_read_approved_own_or_admin on public.team_registrations;
create policy team_registrations_read_approved_own_or_admin
on public.team_registrations for select to authenticated
using (status = 'approved' or leader_id = auth.uid() or public.is_vtx_admin());
grant select on public.team_registrations to authenticated;

create or replace function public.register_vtx_team_with_roster(
  p_team_type text,
  p_members jsonb
) returns uuid
language plpgsql
security definer
set search_path = public
as $$
declare
  expected_count integer;
  member_count integer;
  team_no integer;
  generated_name text;
  new_team_id uuid;
  member jsonb;
  member_id uuid;
  member_username text;
  member_ign text;
  member_uid text;
  leader_uid text;
  seen_ids uuid[] := array[]::uuid[];
  seen_uids text[] := array[]::text[];
  normalized_members jsonb := '[]'::jsonb;
begin
  if auth.uid() is null then raise exception 'Sign in required'; end if;
  if p_team_type not in ('Duo','Squad','Fireteam') then raise exception 'Invalid team format'; end if;
  if not public.is_reward_eligible(auth.uid()) then raise exception 'Account is not eligible to register a team'; end if;

  expected_count := case p_team_type when 'Duo' then 2 when 'Squad' then 4 when 'Fireteam' then 5 end;
  if p_members is null or jsonb_typeof(p_members) <> 'array' then raise exception 'Team member list is required'; end if;
  member_count := jsonb_array_length(p_members);
  if member_count <> expected_count then
    raise exception '% registration requires exactly % registered teammates, in addition to the team leader', p_team_type, expected_count;
  end if;

  select coalesce(trim(uid), '') into leader_uid
  from public.profiles where id = auth.uid() and kicked = false;
  if not found then raise exception 'Your active VANTHEX leader profile was not found'; end if;

  for member in select value from jsonb_array_elements(p_members) as roster(value)
  loop
    begin
      member_id := (member->>'member_id')::uuid;
    exception when others then
      raise exception 'Select a valid registered VANTHEX member for every roster slot';
    end;

    if member_id = auth.uid() then raise exception 'The team leader cannot also be selected as a teammate'; end if;
    if member_id = any(seen_ids) then raise exception 'A registered member cannot be selected more than once'; end if;

    select username, trim(ign), trim(uid)
    into member_username, member_ign, member_uid
    from public.profiles
    where id = member_id and kicked = false;

    if not found then raise exception 'A selected member is not an active registered VANTHEX member'; end if;
    if coalesce(member_ign, '') = '' or coalesce(member_uid, '') = '' then
      raise exception 'Every selected member must complete their IGN and UID in My Profile';
    end if;
    if member_uid = leader_uid then raise exception 'The team leader UID cannot be entered again as a teammate'; end if;
    if member_uid = any(seen_uids) then raise exception 'Each teammate must have a unique ROS Origin UID'; end if;

    seen_ids := array_append(seen_ids, member_id);
    seen_uids := array_append(seen_uids, member_uid);
    normalized_members := normalized_members || jsonb_build_array(jsonb_build_object(
      'member_id', member_id,
      'username', member_username,
      'ign', member_ign,
      'uid', member_uid
    ));
  end loop;

  if exists (
    select 1 from public.team_registrations
    where leader_id = auth.uid() and team_type = p_team_type and status in ('pending','approved')
  ) then
    raise exception 'You already have a pending or approved team of this format';
  end if;

  perform pg_advisory_xact_lock(hashtext('vtx-team-' || upper(p_team_type)));
  select coalesce(max(team_number),0)+1 into team_no
  from public.team_registrations where team_type = p_team_type;

  generated_name := 'VANTHEX ' || upper(p_team_type) || ' ' || lpad(team_no::text,3,'0');

  insert into public.team_registrations(team_type,team_number,team_name,leader_id,members)
  values(p_team_type,team_no,generated_name,auth.uid(),normalized_members)
  returning id into new_team_id;

  return new_team_id;
end;
$$;

revoke all on function public.register_vtx_team_with_roster(text,jsonb) from public, anon;
grant execute on function public.register_vtx_team_with_roster(text,jsonb) to authenticated;
