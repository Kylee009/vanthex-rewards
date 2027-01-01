-- VANTHEX ESPORTS [VTX] | Supabase schema
-- Run once in Supabase SQL Editor as project owner.
create extension if not exists pgcrypto;

create table if not exists public.profiles (
 id uuid primary key references auth.users(id) on delete cascade,
 username text not null default 'VTX Player',
 ign text not null default '', uid text not null default '', avatar_url text,
 player_tag text not null default 'Casual Player' check (player_tag in ('Competitive Player','Clan Officer','Recruitment Head','Content Creator','Clan Live Caster','Casual Player')),
 vip_level text not null default 'Recruit' check (vip_level in ('Recruit','VIP 1','VIP 2','VIP 3','VIP 4','VIP 5','VIP 6','VIP 7','VIP 8','VIP 9','VIP 10')),
 role text not null default 'player' check (role in ('player','admin')),
 points_balance integer not null default 0 check(points_balance>=0),
 violation_type text, suspended_until timestamptz, kicked boolean not null default false,
 created_at timestamptz not null default now()
);
create table if not exists public.point_logs (
 id uuid primary key default gen_random_uuid(), user_id uuid not null references public.profiles(id), points integer not null check(points>0), screenshot_path text not null,
 status text not null default 'pending' check(status in ('pending','approved','rejected')), created_at timestamptz not null default now(), reviewed_at timestamptz, reviewed_by uuid references public.profiles(id)
);
create table if not exists public.claims (
 id uuid primary key default gen_random_uuid(), user_id uuid not null references public.profiles(id), points integer not null, dias integer not null,
 payout_method text not null, payout_account_name text not null, payout_account_number text not null, payout_notes text,
 status text not null default 'pending' check(status in ('pending','approved','rejected','released')),
 created_at timestamptz not null default now(), reviewed_at timestamptz, reviewed_by uuid references public.profiles(id), released_at timestamptz, admin_note text
);
create table if not exists public.announcements (
 id uuid primary key default gen_random_uuid(), title text not null, body text not null, media_url text, created_at timestamptz not null default now(), created_by uuid references public.profiles(id)
);
create table if not exists public.chat_messages (
 id uuid primary key default gen_random_uuid(), user_id uuid not null default auth.uid() references public.profiles(id), message text not null check(length(message) between 1 and 1000), created_at timestamptz not null default now()
);
create table if not exists public.moderation_logs (
 id uuid primary key default gen_random_uuid(), user_id uuid not null references public.profiles(id), admin_id uuid not null references public.profiles(id), action text not null, details text, created_at timestamptz not null default now()
);

create or replace function public.is_vtx_admin() returns boolean language sql stable security definer set search_path=public as $$ select exists(select 1 from public.profiles where id=auth.uid() and role='admin' and kicked=false); $$;
create or replace function public.is_reward_eligible(p_id uuid) returns boolean language sql stable security definer set search_path=public as $$ select exists(select 1 from public.profiles where id=p_id and kicked=false and (suspended_until is null or suspended_until<=now())); $$;

create or replace function public.handle_new_user() returns trigger language plpgsql security definer set search_path=public as $$
begin insert into public.profiles(id,username,ign,uid) values(new.id,coalesce(new.raw_user_meta_data->>'username','VTX Player'),coalesce(new.raw_user_meta_data->>'ign',''),coalesce(new.raw_user_meta_data->>'uid','')); return new; end; $$;
drop trigger if exists on_auth_user_created_vtx on auth.users;
create trigger on_auth_user_created_vtx after insert on auth.users for each row execute procedure public.handle_new_user();

-- Players submit a pending proof. Points are credited only after admin approval.
create or replace function public.record_victory_points(p_points integer,p_screenshot_path text) returns uuid language plpgsql security definer set search_path=public as $$
declare new_id uuid;
begin
 if auth.uid() is null then raise exception 'Sign in required'; end if;
 if p_points<=0 or p_points>1000000 then raise exception 'Invalid points amount'; end if;
 if not public.is_reward_eligible(auth.uid()) then raise exception 'Account is not eligible for rewards'; end if;
 if p_screenshot_path not like auth.uid()::text||'/victory-proof-%' then raise exception 'Invalid screenshot path'; end if;
 insert into public.point_logs(user_id,points,screenshot_path) values(auth.uid(),p_points,p_screenshot_path) returning id into new_id;
 return new_id;
end; $$;

create or replace function public.admin_review_point_entry(p_log_id uuid,p_status text) returns void language plpgsql security definer set search_path=public as $$
declare r public.point_logs;
begin
 if not public.is_vtx_admin() then raise exception 'Admin access required'; end if;
 if p_status not in ('approved','rejected') then raise exception 'Invalid review status'; end if;
 select * into r from public.point_logs where id=p_log_id for update;
 if not found or r.status<>'pending' then raise exception 'Entry not found or already reviewed'; end if;
 update public.point_logs set status=p_status,reviewed_at=now(),reviewed_by=auth.uid() where id=p_log_id;
 if p_status='approved' and public.is_reward_eligible(r.user_id) then update public.profiles set points_balance=points_balance+r.points where id=r.user_id; end if;
end; $$;

-- Exact reward values and additional milestones. Full balance resets on successful claim request.
create or replace function public.request_reward_claim(p_points integer,p_dias integer,p_method text,p_account_name text,p_account_number text,p_notes text default null) returns uuid language plpgsql security definer set search_path=public as $$
declare bal integer; expected integer; new_id uuid;
begin
 if auth.uid() is null then raise exception 'Sign in required'; end if;
 if not public.is_reward_eligible(auth.uid()) then raise exception 'Account is not eligible for rewards'; end if;
 expected:=case p_points when 1000 then 300 when 2000 then 500 when 2500 then 700 when 3000 then 900 when 4000 then 1000 when 4500 then 1200 when 5000 then 1500 when 6000 then 2000 when 7000 then 2300 when 8000 then 2600 when 9000 then 2900 when 10000 then 3300 when 12000 then 4000 when 15000 then 5200 when 20000 then 7000 else null end;
 if expected is null or expected<>p_dias then raise exception 'Invalid reward tier'; end if;
 if coalesce(trim(p_account_name),'')='' or coalesce(trim(p_account_number),'')='' then raise exception 'Payout details are required'; end if;
 select points_balance into bal from public.profiles where id=auth.uid() for update;
 if bal<p_points then raise exception 'Not enough verified points for this tier'; end if;
 if exists(select 1 from public.claims where user_id=auth.uid() and status in ('pending','approved')) then raise exception 'You already have an active claim'; end if;
 insert into public.claims(user_id,points,dias,payout_method,payout_account_name,payout_account_number,payout_notes) values(auth.uid(),p_points,p_dias,p_method,trim(p_account_name),trim(p_account_number),p_notes) returning id into new_id;
 update public.profiles set points_balance=0 where id=auth.uid();
 return new_id;
end; $$;

create or replace function public.admin_decide_claim(p_claim_id uuid,p_status text) returns void language plpgsql security definer set search_path=public as $$
declare r_user uuid; r_points integer;
begin
 if not public.is_vtx_admin() then raise exception 'Admin access required'; end if;
 if p_status not in ('approved','rejected') then raise exception 'Invalid status'; end if;
 update public.claims set status=p_status,reviewed_at=now(),reviewed_by=auth.uid() where id=p_claim_id and status='pending' returning user_id,points into strict r_user,r_points;
 if p_status='rejected' then update public.profiles set points_balance=points_balance+r_points where id=r_user; end if;
end; $$;
create or replace function public.admin_release_claim(p_claim_id uuid) returns void language plpgsql security definer set search_path=public as $$
begin if not public.is_vtx_admin() then raise exception 'Admin access required'; end if; update public.claims set status='released',released_at=now() where id=p_claim_id and status='approved'; if not found then raise exception 'Only approved claims can be released'; end if; end; $$;

create or replace function public.admin_moderate_player(p_user_id uuid,p_violation text,p_player_tag text,p_vip_level text) returns void language plpgsql security definer set search_path=public as $$
declare months integer;
begin
 if not public.is_vtx_admin() then raise exception 'Admin access required'; end if;
 if p_player_tag not in ('Competitive Player','Clan Officer','Recruitment Head','Content Creator','Clan Live Caster','Casual Player') then raise exception 'Invalid player tag'; end if;
 if p_vip_level not in ('Recruit','VIP 1','VIP 2','VIP 3','VIP 4','VIP 5','VIP 6','VIP 7','VIP 8','VIP 9','VIP 10') then raise exception 'Invalid VIP level'; end if;
 months:=case p_violation when 'Sexual Behaviour' then 3 when 'Attitude Behaviour' then 1 when 'Cheating Behaviour' then 6 else null end;
 if months is null then raise exception 'Invalid violation'; end if;
 update public.profiles set violation_type=p_violation,suspended_until=now()+make_interval(months=>months),player_tag=p_player_tag,vip_level=p_vip_level where id=p_user_id;
 insert into public.moderation_logs(user_id,admin_id,action,details) values(p_user_id,auth.uid(),'violation',p_violation||' — ineligible for rewards for '||months||' month(s)');
end; $$;
create or replace function public.admin_set_kicked(p_user_id uuid,p_kicked boolean) returns void language plpgsql security definer set search_path=public as $$
begin if not public.is_vtx_admin() then raise exception 'Admin access required'; end if; if p_user_id=auth.uid() then raise exception 'You cannot deactivate your own admin account'; end if; update public.profiles set kicked=p_kicked where id=p_user_id; end; $$;
create or replace function public.admin_delete_announcement(p_announcement_id uuid) returns void language plpgsql security definer set search_path=public as $$ begin if not public.is_vtx_admin() then raise exception 'Admin access required'; end if; delete from public.announcements where id=p_announcement_id; end; $$;

alter table public.profiles enable row level security;
alter table public.point_logs enable row level security;
alter table public.claims enable row level security;
alter table public.announcements enable row level security;
alter table public.chat_messages enable row level security;
alter table public.moderation_logs enable row level security;

-- Column-level grants prevent players from self-assigning admin/VIP/violations or editing point balances.
revoke all on public.profiles from anon,authenticated;
grant select on public.profiles to authenticated;
grant update(username,ign,uid,avatar_url) on public.profiles to authenticated;
grant select,insert on public.point_logs to authenticated;
grant select on public.claims to authenticated;
grant select,insert on public.announcements to authenticated;
grant select,insert on public.chat_messages to authenticated;
grant select on public.moderation_logs to authenticated;

create policy profiles_read on public.profiles for select to authenticated using (id=auth.uid() or kicked=false or public.is_vtx_admin());
create policy profiles_update_self on public.profiles for update to authenticated using(id=auth.uid() and kicked=false) with check(id=auth.uid() and kicked=false);
create policy point_read on public.point_logs for select to authenticated using(user_id=auth.uid() or public.is_vtx_admin());
create policy point_insert on public.point_logs for insert to authenticated with check(false); -- inserts only through secure RPC
create policy claims_read on public.claims for select to authenticated using(user_id=auth.uid() or public.is_vtx_admin());
create policy announcement_read on public.announcements for select to authenticated using(true);
create policy announcement_insert on public.announcements for insert to authenticated with check(public.is_vtx_admin());
create policy chat_read on public.chat_messages for select to authenticated using(true);
create policy chat_insert on public.chat_messages for insert to authenticated with check(user_id=auth.uid() and exists(select 1 from public.profiles where id=auth.uid() and kicked=false));
create policy moderation_read on public.moderation_logs for select to authenticated using(public.is_vtx_admin());

-- Functions are callable only by signed-in users; each performs its own role checks.
revoke all on function public.record_victory_points(integer,text) from public,anon; grant execute on function public.record_victory_points(integer,text) to authenticated;
revoke all on function public.admin_review_point_entry(uuid,text) from public,anon; grant execute on function public.admin_review_point_entry(uuid,text) to authenticated;
revoke all on function public.request_reward_claim(integer,integer,text,text,text,text) from public,anon; grant execute on function public.request_reward_claim(integer,integer,text,text,text,text) to authenticated;
revoke all on function public.admin_decide_claim(uuid,text) from public,anon; grant execute on function public.admin_decide_claim(uuid,text) to authenticated;
revoke all on function public.admin_release_claim(uuid) from public,anon; grant execute on function public.admin_release_claim(uuid) to authenticated;
revoke all on function public.admin_moderate_player(uuid,text,text,text) from public,anon; grant execute on function public.admin_moderate_player(uuid,text,text,text) to authenticated;
revoke all on function public.admin_set_kicked(uuid,boolean) from public,anon; grant execute on function public.admin_set_kicked(uuid,boolean) to authenticated;
revoke all on function public.admin_delete_announcement(uuid) from public,anon; grant execute on function public.admin_delete_announcement(uuid) to authenticated;

-- Storage buckets. Public bucket for avatars/announcement media; private bucket for sensitive proof screenshots.
insert into storage.buckets(id,name,public,file_size_limit,allowed_mime_types) values('portal-media','portal-media',true,10485760,array['image/jpeg','image/png','image/webp','image/gif','video/mp4','video/webm']) on conflict(id) do nothing;
insert into storage.buckets(id,name,public,file_size_limit,allowed_mime_types) values('victory-proofs','victory-proofs',false,10485760,array['image/jpeg','image/png','image/webp']) on conflict(id) do nothing;
create policy portal_media_upload_own on storage.objects for insert to authenticated with check(bucket_id='portal-media' and (storage.foldername(name))[1]=auth.uid()::text);
create policy portal_media_public_read on storage.objects for select to public using(bucket_id='portal-media');
create policy victory_proof_upload_own on storage.objects for insert to authenticated with check(bucket_id='victory-proofs' and (storage.foldername(name))[1]=auth.uid()::text);
create policy victory_proof_read_owner_or_admin on storage.objects for select to authenticated using(bucket_id='victory-proofs' and ((storage.foldername(name))[1]=auth.uid()::text or public.is_vtx_admin()));

-- Enable realtime updates for chat and announcements (safe to run repeatedly).
do $$ begin alter publication supabase_realtime add table public.chat_messages; exception when duplicate_object then null; when undefined_object then null; end $$;
do $$ begin alter publication supabase_realtime add table public.announcements; exception when duplicate_object then null; when undefined_object then null; end $$;

-- IMPORTANT: after signing up your own account, promote it manually in SQL Editor:
-- update public.profiles set role='admin' where id=(select id from auth.users where email='YOUR-EMAIL-HERE');
