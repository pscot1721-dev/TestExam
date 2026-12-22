
-- Admin username lookup and flexible-length application password support.
-- Password hashes use bcrypt; bcrypt accepts at most 72 input bytes.
-- Public clients cannot execute these functions; the manage-student Edge Function uses service_role.

create or replace function public.admin_auth_lookup(p_username text)
returns jsonb
language plpgsql
security definer
set search_path = astroexam, auth, pg_temp
as $$
declare v_email text;
begin
  select u.email into v_email
  from astroexam.profiles p
  join auth.users u on u.id=p.auth_user_id
  where lower(p.username)=lower(trim(coalesce(p_username,'')))
    and p.role='admin' and p.active
  limit 1;
  if v_email is null then raise exception 'ไม่พบบัญชีผู้ดูแลระบบ'; end if;
  return jsonb_build_object('email',v_email);
end;
$$;
revoke all on function public.admin_auth_lookup(text) from public, anon, authenticated;
grant execute on function public.admin_auth_lookup(text) to service_role;

create or replace function public.admin_set_own_password(p_actor uuid,p_new_password text)
returns jsonb
language plpgsql
security definer
set search_path = astroexam, extensions, pg_temp
as $$
declare v_admin astroexam.profiles; v_hash text; v_new text := coalesce(p_new_password,'');
begin
  if p_actor is null then raise exception 'เซสชันไม่ถูกต้อง กรุณาเข้าสู่ระบบใหม่'; end if;
  if char_length(v_new)<1 or octet_length(v_new)>72 then
    raise exception 'รหัสผ่านต้องมีอย่างน้อย 1 ตัวอักษร และไม่เกิน 72 ไบต์';
  end if;
  select * into v_admin from astroexam.profiles
  where auth_user_id=p_actor and role='admin' and active for update;
  if v_admin.id is null then raise exception 'ไม่มีสิทธิ์เปลี่ยนรหัสผ่านบัญชีนี้'; end if;
  v_hash:=extensions.crypt(v_new,extensions.gen_salt('bf',12));
  update astroexam.profiles set pin_hash=v_hash,updated_at=now()
  where id=v_admin.id and role='admin';
  delete from astroexam.staff_sessions where staff_id=v_admin.id;
  if to_regclass('astroexam.admin_audit') is not null then
    insert into astroexam.admin_audit(actor_id,target_id,action)
    values(v_admin.id,v_admin.id,'admin-own-password-change');
  end if;
  return jsonb_build_object('ok',true,'username',v_admin.username);
end;
$$;
revoke all on function public.admin_set_own_password(uuid,text) from public, anon, authenticated;
grant execute on function public.admin_set_own_password(uuid,text) to service_role;

create or replace function public.admin_change_own_password(p_token text,p_current_password text,p_new_password text)
returns jsonb
language plpgsql
security definer
set search_path = astroexam, extensions, pg_temp
as $$
declare
  v_admin astroexam.profiles;
  v_token text := coalesce(p_token,'');
  v_current text := coalesce(p_current_password,'');
  v_new text := coalesce(p_new_password,'');
  v_hash text;
begin
  if octet_length(v_token)<>64 then raise exception 'เซสชันไม่ถูกต้อง กรุณาเข้าสู่ระบบใหม่'; end if;
  select p.* into v_admin
  from astroexam.staff_sessions s join astroexam.profiles p on p.id=s.staff_id
  where s.token_hash=encode(extensions.digest(v_token,'sha256'),'hex')
    and s.expires_at>now() and p.role='admin' and p.active
  for update of p;
  if v_admin.id is null then raise exception 'เซสชันหมดอายุหรือไม่มีสิทธิ์ กรุณาเข้าสู่ระบบใหม่'; end if;
  if v_admin.pin_hash is null or octet_length(v_current)<1 or octet_length(v_current)>72
     or extensions.crypt(v_current,v_admin.pin_hash) is distinct from v_admin.pin_hash then
    raise exception 'รหัสผ่านปัจจุบันไม่ถูกต้อง';
  end if;
  if char_length(v_new)<1 or octet_length(v_new)>72 then
    raise exception 'รหัสผ่านต้องมีอย่างน้อย 1 ตัวอักษร และไม่เกิน 72 ไบต์';
  end if;
  if extensions.crypt(v_new,v_admin.pin_hash)=v_admin.pin_hash then
    raise exception 'รหัสผ่านใหม่ต้องไม่ซ้ำกับรหัสผ่านเดิม';
  end if;
  v_hash:=extensions.crypt(v_new,extensions.gen_salt('bf',12));
  update astroexam.profiles set pin_hash=v_hash,updated_at=now() where id=v_admin.id and role='admin';
  delete from astroexam.staff_sessions where staff_id=v_admin.id;
  if to_regclass('astroexam.admin_audit') is not null then
    insert into astroexam.admin_audit(actor_id,target_id,action)
    values(v_admin.id,v_admin.id,'admin-own-password-change');
  end if;
  return jsonb_build_object('ok',true,'reauthentication_required',true);
end;
$$;
revoke all on function public.admin_change_own_password(text,text,text) from public, anon, authenticated;
grant execute on function public.admin_change_own_password(text,text,text) to service_role;
