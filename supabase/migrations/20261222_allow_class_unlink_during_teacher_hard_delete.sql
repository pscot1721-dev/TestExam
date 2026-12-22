-- Allow classrooms to be detached from a teacher only during the
-- explicit hard-delete flow. Normal inserts/updates still require a teacher owner.
create or replace function astroexam.guard_teacher_owner()
returns trigger
language plpgsql
security definer
set search_path to 'astroexam', 'pg_temp'
as $function$
begin
  if new.teacher_id is null
     and coalesce(current_setting('app.teacher_hard_delete', true), '') = 'on' then
    return new;
  end if;

  if not exists (
    select 1
    from astroexam.profiles
    where id = new.teacher_id
      and role = 'teacher'
  ) then
    raise exception 'เจ้าของห้องเรียนหรือข้อสอบต้องเป็นครู';
  end if;

  return new;
end;
$function$;
