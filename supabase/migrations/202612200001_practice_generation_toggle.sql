begin;

alter table public.practice_settings
 add column generation_enabled boolean not null default true;

create or replace function public.practice_cycle(p_owner uuid) returns uuid
language plpgsql set search_path='' as $$
declare settings public.practice_settings; start_date date; result uuid;
begin
 insert into public.practice_settings(owner_id) values(p_owner) on conflict do nothing;
 select * into settings from public.practice_settings where owner_id=p_owner for update;
 if not settings.generation_enabled then
  select id into result from public.practice_cycles where owner_id=p_owner order by starts_on desc limit 1;
  return result;
 end if;
 start_date := settings.anchor_date+(((now() at time zone 'Asia/Taipei')::date-settings.anchor_date)/14)*14;
 insert into public.practice_cycles(owner_id,starts_on,ends_on) values(p_owner,start_date,start_date+13) on conflict do nothing;
 select id into result from public.practice_cycles where owner_id=p_owner and starts_on=start_date;
 return result;
end $$;

-- Serialize publication with the toggle update. An AI request already in flight
-- may finish, but cannot publish exercises after pausing has been acknowledged.
create function public.practice_publish_batch(p_owner uuid,p_cycle uuid,p_exercises jsonb)
returns boolean language plpgsql set search_path='' as $$
declare enabled boolean;
begin
 select generation_enabled into enabled from public.practice_settings where owner_id=p_owner for update;
 if not coalesce(enabled,false) then return false; end if;
 if not exists(select 1 from public.practice_cycles where id=p_cycle and owner_id=p_owner) then
  raise exception 'Cycle unavailable';
 end if;
 if jsonb_typeof(p_exercises)<>'array' or jsonb_array_length(p_exercises)<>5 then
  raise exception 'Expected five exercises';
 end if;
 insert into public.practice_exercises(cycle_id,position,content)
 select p_cycle,(item->>'position')::integer,item->'content' from jsonb_array_elements(p_exercises) item
 on conflict(cycle_id,position) do nothing;
 update public.practice_cycles
 set status=case when (select count(*) from public.practice_exercises where cycle_id=p_cycle)=60 then 'ready' else 'generating' end,
     error=null,failures=0
 where id=p_cycle;
 return true;
end $$;

revoke all on function public.practice_publish_batch(uuid,uuid,jsonb) from public,anon,authenticated;
grant execute on function public.practice_publish_batch(uuid,uuid,jsonb) to service_role;
commit;
