-- Secure self-service password change for the existing SmartExam admin account.
-- The RPC is callable only by service_role (the server-side Edge Function).
-- It verifies the active admin's staff session and current bcrypt hash,
-- enforces a minimum password length, updates the hash, and revokes all staff sessions.

create or replace function public.admin_change_own_password(
  p_token text,
  p_current_password text,
  p_new_password text
)
returns jsonb
language plpgsql
security definer
set search_path = astroexam, extensions, pg_temp
as $$
declare
  v_admin astroexam.profiles;
  v_token text := coalesce(p_token, '');
  v_current text := coalesce(p_current_password, '');
  v_new text := coalesce(p_new_password, '');
  v_hash text;
begin
  if octet_length(v_token) <> 64 then
    raise exception 'เซสชันไม่ถูกต้อง กรุณาเข้าสู่ระบบใหม่';
  end if;

  select p.* into v_admin
  from astroexam.staff_sessions s
  join astroexam.profiles p on p.id = s.staff_id
  where s.token_hash = encode(extensions.digest(v_token, 'sha256'), 'hex')
    and s.expires_at > now()
    and p.role = 'admin'
    and p.active
  for update of p;

  if v_admin.id is null then
    raise exception 'เซสชันหมดอายุหรือไม่มีสิทธิ์ กรุณาเข้าสู่ระบบใหม่';
  end if;

  if v_admin.pin_hash is null
     or octet_length(v_current) < 1
     or octet_length(v_current) > 72
     or extensions.crypt(v_current, v_admin.pin_hash) is distinct from v_admin.pin_hash then
    raise exception 'รหัสผ่านปัจจุบันไม่ถูกต้อง';
  end if;

  if char_length(v_new) < 12 or octet_length(v_new) > 72 then
    raise exception 'รหัสผ่านใหม่ต้องมีอย่างน้อย 12 ตัว และไม่เกิน 72 ไบต์';
  end if;

  if extensions.crypt(v_new, v_admin.pin_hash) = v_admin.pin_hash then
    raise exception 'รหัสผ่านใหม่ต้องไม่ซ้ำกับรหัสผ่านเดิม';
  end if;

  v_hash := extensions.crypt(v_new, extensions.gen_salt('bf', 12));

  update astroexam.profiles
  set pin_hash = v_hash, updated_at = now()
  where id = v_admin.id and role = 'admin';

  delete from astroexam.staff_sessions where staff_id = v_admin.id;

  if to_regclass('astroexam.admin_audit') is not null then
    insert into astroexam.admin_audit(actor_id, target_id, action)
    values (v_admin.id, v_admin.id, 'admin-own-password-change');
  end if;

  return jsonb_build_object('ok', true, 'reauthentication_required', true);
end;
$$;

revoke all on function public.admin_change_own_password(text, text, text) from public, anon, authenticated;
grant execute on function public.admin_change_own_password(text, text, text) to service_role;
