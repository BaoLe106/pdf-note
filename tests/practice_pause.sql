-- Integration check against a migrated database with an app_owner.
-- Every change, including settings and fixture answers, is rolled back.
begin;
do $$
declare owner uuid; cycle uuid:=gen_random_uuid(); exercise uuid; before_count bigint; selected uuid; batch jsonb;
begin
 select user_id into strict owner from public.app_owner;
 update public.practice_settings set generation_enabled=true where owner_id=owner;
 insert into public.practice_cycles(id,owner_id,starts_on,ends_on)
 values(cycle,owner,'1900-01-01','1900-01-14');
 select jsonb_agg(jsonb_build_object('position',n,'content',jsonb_build_object('title_zh','測試練習'))) into batch from generate_series(1,5)n;
 if not public.practice_publish_batch(owner,cycle,batch) then raise exception 'Enabled publication failed'; end if;
 update public.practice_settings set generation_enabled=false,anchor_date=current_date-1 where owner_id=owner;
 select count(*) into before_count from public.practice_cycles where owner_id=owner;
 selected:=public.practice_cycle(owner);
 if (select count(*) from public.practice_cycles where owner_id=owner)<>before_count then raise exception 'Paused cycle creation'; end if;
 if selected is distinct from (select id from public.practice_cycles where owner_id=owner order by starts_on desc limit 1) then raise exception 'Paused dashboard must retain latest course'; end if;
 select jsonb_agg(jsonb_build_object('position',n,'content','{}'::jsonb)) into batch from generate_series(6,10)n;
 if public.practice_publish_batch(owner,cycle,batch) then raise exception 'Published a batch after pausing'; end if;
 if (select count(*) from public.practice_exercises where cycle_id=cycle)<>5 then raise exception 'Paused publication changed exercises'; end if;
 select id into exercise from public.practice_exercises where cycle_id=cycle and position=1;
 perform public.practice_save(owner,exercise,'暫停時仍可練習。',0,true);
 if not exists(select 1 from public.practice_drafts where exercise_id=exercise and completed_at is not null) then raise exception 'Paused draft or completion failed'; end if;
 update public.practice_settings set generation_enabled=true where owner_id=owner;
 if not public.practice_publish_batch(owner,cycle,batch) then raise exception 'Resumed publication failed'; end if;
 selected:=public.practice_cycle(owner);
 if not exists(select 1 from public.practice_cycles where id=selected and starts_on=current_date-1) then raise exception 'Resume did not select current fortnight'; end if;
 if (select count(*) from public.practice_exercises where cycle_id=cycle)<>10 then raise exception 'Resume lost exercises'; end if;
end $$;
rollback;
