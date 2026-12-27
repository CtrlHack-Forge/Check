-- 33 casos. Ejecutar SOLO en un proyecto de desarrollo (nunca en producción):
-- el resultado llega como excepción 'RESULTS: N PASS, M FAIL' y revierte todo.
-- Prueba: validación en línea del escáner de puerta vista por el STAFF (F2-01a):
-- primer ingreso, reingreso, borrador, ingreso manual, rechazos y permisos.
do $t$
declare
  a uuid := gen_random_uuid(); s uuid := gen_random_uuid(); s2 uuid := gen_random_uuid();
  e1 uuid; e2 uuid; g1 uuid; g2 uuid; m jsonb; q1 text; q2 text; q3 text; qp text; qx text;
  t1 uuid; t3 uuid; msg text;
  c text := '{"sub":"%s","role":"authenticated"}';
begin
  create schema testkit;
  create table testkit.r (n serial, name text, ok boolean, got text);
  grant usage on schema testkit to anon, authenticated;
  grant insert, select on testkit.r to anon, authenticated;
  grant usage on sequence testkit.r_n_seq to anon, authenticated;
  create function testkit.t(p_name text, p_sql text, p_expect text) returns void language plpgsql as $f$
  declare v text; n bigint;
  begin
    begin
      if p_sql ~* '^\s*select' then execute p_sql into v; v := 'OK:' || coalesce(v, 'null');
      else execute p_sql; get diagnostics n = row_count; v := 'OK:' || n; end if;
    exception when others then v := sqlerrm; end;
    insert into testkit.r (name, ok, got) values (p_name, v like p_expect, left(v, 160));
  end $f$;

  insert into auth.users (id, aud, role, email, raw_app_meta_data, raw_user_meta_data) values
    (a,  'authenticated', 'authenticated', 'a@example.invalid',  '{}', '{"full_name":"Admin A"}'),
    (s,  'authenticated', 'authenticated', 's@example.invalid',  '{}', '{"full_name":"Staff S"}'),
    (s2, 'authenticated', 'authenticated', 's2@example.invalid', '{}', '{"full_name":"Staff Dos"}');
  update public.profiles set plan = 'pro' where id = a;
  update public.profiles set role = 'staff' where id in (s, s2);
  insert into public.staff_accounts (staff_id, owner_id, permissions)
  values (s, a, array['scanQr','viewEvents']), (s2, a, array['scanQr']);

  -- Administrador: dos eventos activos, staff S asignado a ambos, S2 a ninguno
  perform set_config('request.jwt.claims', format(c, a), true);
  set local role authenticated;
  insert into public.venues (owner_id, name) values (a, 'Local A');
  insert into public.events (owner_id, name, starts_at, ends_at, capacity, access_type, ticket_price)
  values (a, 'E1', now() + interval '1 hour', now() + interval '1 day', 100, 'paid', 50) returning id into e1;
  insert into public.events (owner_id, name, starts_at, ends_at, capacity, access_type, ticket_price)
  values (a, 'E2', now() + interval '1 hour', now() + interval '1 day', 100, 'paid', 50) returning id into e2;
  select id into g1 from public.ticket_types where event_id = e1;
  select id into g2 from public.ticket_types where event_id = e2;
  perform public.set_event_status(e1, 'active');
  perform public.set_event_status(e2, 'active');
  perform public.staff_set_events(s, array[e1, e2]);

  -- Entradas "por cobrar" (no cuentan como venta, así el evento puede volver a borrador)
  m := public.create_ticket(e1, 'Uno', g1, null, 'paid');    q1 := m ->> 'qr_token'; t1 := (m ->> 'ticket_id')::uuid;
  m := public.create_ticket(e1, 'Dos', g1, null, 'paid');    q2 := m ->> 'qr_token';
  m := public.create_ticket(e1, 'Anulada', g1, null, 'paid'); qx := m ->> 'qr_token';
  perform public.cancel_ticket((m ->> 'ticket_id')::uuid);
  m := public.create_ticket(e1, 'Debe', g1, null, 'pending'); qp := m ->> 'qr_token';
  m := public.create_ticket(e2, 'Tres', g2, null, 'pending'); q3 := m ->> 'qr_token'; t3 := (m ->> 'ticket_id')::uuid;

  -- Primer ingreso y reingreso, como staff
  perform set_config('request.jwt.claims', format(c, s), true);
  perform testkit.t('primer escaneo válido', format('select public.validate_qr(%L,%L)->>''result''', q1, e1), 'OK:valid');
  reset role;
  update public.tickets set checked_in_at = now() - interval '10 minutes' where id = t1;
  set local role authenticated;
  perform testkit.t('reingreso rechazado', format('select public.validate_qr(%L,%L)->>''result''', q1, e1), 'OK:already_used');
  perform testkit.t('reingreso informa la hora del primer ingreso', format('select ((public.validate_qr(%L,%L)->>''checked_in_at'')::timestamptz < now() - interval ''9 minutes'')::text', q1, e1), 'OK:true');
  perform testkit.t('ingreso manual tras escanear', format('select public.confirm_checkin(%L)->>''result''', t1), 'OK:already_used');
  reset role;
  perform testkit.t('reingreso no cambia la hora ni el estado', format('select (status = ''used'' and checked_in_at < now() - interval ''9 minutes'' and checked_in_by = %L)::text from public.tickets where id = %L', s, t1), 'OK:true');
  perform testkit.t('cada intento queda registrado', format('select string_agg(result::text, '','' order by result::text) from public.scan_logs where ticket_id = %L', t1), 'OK:already_used,already_used,already_used,valid');
  set local role authenticated;

  -- Rechazos
  perform testkit.t('token mal formado', format('select public.validate_qr(''no'',%L)->>''result''', e1), 'OK:invalid');
  perform testkit.t('token nulo', format('select public.validate_qr(null,%L)->>''result''', e1), 'OK:invalid');
  perform testkit.t('token inexistente', format('select public.validate_qr(%L,%L)->>''result''', repeat('0', 64), e1), 'OK:invalid');
  perform testkit.t('QR de otro evento', format('select public.validate_qr(%L,%L)->>''result''', q2, e2), 'OK:wrong_event');
  perform testkit.t('otro evento no filtra el nombre', format('select coalesce(public.validate_qr(%L,%L)->>''guest_name'', ''-'')', q2, e2), 'OK:-');
  perform testkit.t('entrada anulada', format('select public.validate_qr(%L,%L)->>''result''', qx, e1), 'OK:cancelled');
  perform testkit.t('sin pagar no ingresa', format('select public.validate_qr(%L,%L)->>''result''', qp, e1), 'OK:pending_payment');
  perform testkit.t('sin pagar informa el importe', format('select public.validate_qr(%L,%L)->>''amount_due''', qp, e1), 'OK:50%');
  perform testkit.t('el QR visto en otro evento sigue sirviendo', format('select public.validate_qr(%L,%L)->>''result''', q2, e1), 'OK:valid');

  -- Borrador
  perform set_config('request.jwt.claims', format(c, a), true);
  perform testkit.t('E2 vuelve a borrador', format('select public.set_event_status(%L, ''draft'', ''corregir'')->>''status''', e2), 'OK:draft');
  perform set_config('request.jwt.claims', format(c, s), true);
  perform testkit.t('borrador: escaneo no admitido', format('select public.validate_qr(%L,%L)->>''result''', q3, e2), 'OK:event_inactive');
  perform testkit.t('borrador: no filtra datos', format('select coalesce(public.validate_qr(%L,%L)->>''guest_name'', ''-'')', q3, e2), 'OK:-');
  perform testkit.t('borrador: ingreso manual bloqueado', format('select public.confirm_checkin(%L)', t3), 'event_inactive');
  reset role;
  perform testkit.t('borrador: la entrada no se marca usada', format('select status::text || ''|'' || payment_status::text from public.tickets where id = %L', t3), 'OK:issued|pending');
  set local role authenticated;
  perform set_config('request.jwt.claims', format(c, a), true);
  perform public.set_event_status(e2, 'active');
  perform set_config('request.jwt.claims', format(c, s), true);
  perform testkit.t('reactivado: cobro en puerta', format('select public.confirm_checkin(%L)->>''result''', t3), 'OK:payment_collected');
  perform testkit.t('tras el cobro, escanear es reingreso', format('select public.validate_qr(%L,%L)->>''result''', q3, e2), 'OK:already_used');

  -- Búsqueda para el ingreso manual (F5-04)
  perform testkit.t('búsqueda por parte del nombre, sin distinguir mayúsculas', format('select string_agg(guest_name || ''|'' || payment_status || ''|'' || status, '','' order by guest_name) from public.search_tickets(%L, ''DE'')', e1), 'OK:Debe|pending|issued');
  perform testkit.t('la búsqueda no trae otro evento', format('select count(*)::text from public.search_tickets(%L, ''Tres'')', e1), 'OK:0');
  perform testkit.t('un comodín no lista a todos', format('select count(*)::text from public.search_tickets(%L, ''%%%%'')', e1), 'OK:0');
  perform testkit.t('la búsqueda exige dos letras', format('select count(*) from public.search_tickets(%L, ''D'')', e1), 'query_too_short');

  -- Permisos
  perform set_config('request.jwt.claims', format(c, s2), true);
  perform testkit.t('staff no asignado no busca', format('select count(*) from public.search_tickets(%L, ''Uno'')', e1), 'forbidden');
  perform set_config('request.jwt.claims', format(c, s2), true);
  perform testkit.t('staff no asignado', format('select public.validate_qr(%L,%L)', q1, e1), 'forbidden');
  set local role anon;
  perform testkit.t('anónimo no puede escanear', format('select public.validate_qr(%L,%L)', q1, e1), '%permission denied%');
  reset role;
  update public.staff_accounts set permissions = array['viewEvents'] where staff_id = s;
  set local role authenticated;
  perform set_config('request.jwt.claims', format(c, s), true);
  perform testkit.t('staff sin permiso scanQr', format('select public.validate_qr(%L,%L)', q1, e1), 'forbidden');
  reset role;
  update public.staff_accounts set permissions = array['scanQr'], active = false where staff_id = s;
  set local role authenticated;
  perform testkit.t('staff desactivado', format('select public.validate_qr(%L,%L)', q1, e1), 'forbidden');
  reset role;
  update public.staff_accounts set active = true where staff_id = s;
  update public.event_staff set revoked_at = now() where staff_id = s and event_id = e1;
  set local role authenticated;
  perform testkit.t('asignación revocada', format('select public.validate_qr(%L,%L)', q1, e1), 'forbidden');
  reset role;
  update public.events set status = 'finished' where id = e2;
  set local role authenticated;
  perform testkit.t('evento finalizado', format('select public.validate_qr(%L,%L)', q3, e2), 'forbidden');

  reset role;
  select count(*) filter (where ok) || ' PASS, ' || count(*) filter (where not ok) || ' FAIL. ' ||
         coalesce(string_agg(name || ' => ' || got, ' ;; ' order by n) filter (where not ok), '') into msg from testkit.r;
  raise exception 'RESULTS: %', msg;
end $t$;
