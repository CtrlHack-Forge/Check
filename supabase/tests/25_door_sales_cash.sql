-- 37 casos. Ejecutar SOLO en un proyecto de desarrollo (nunca en producción):
-- el resultado llega como excepción 'RESULTS: N PASS, M FAIL' y revierte todo.
-- Prueba: ventas presenciales por staff y cierre de caja (F5-03, migración 24).
do $t$
declare
  a uuid := gen_random_uuid(); b uuid := gen_random_uuid(); s uuid := gen_random_uuid(); s2 uuid := gen_random_uuid();
  e1 uuid; e2 uuid; g1 uuid; g2 uuid; k1 uuid := gen_random_uuid(); k2 uuid := gen_random_uuid(); k3 uuid := gen_random_uuid();
  m jsonb; q1 text; q1b text; box uuid; debt uuid; debt2 uuid; msg text;
  c text := '{"sub":"%s","role":"authenticated"}';
  sell text := 'select public.sell_ticket(%L,%L,%L,%L,null,%L,%s,%L)->>''amount''';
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
    (b,  'authenticated', 'authenticated', 'b@example.invalid',  '{}', '{"full_name":"Admin B"}'),
    (s,  'authenticated', 'authenticated', 's@example.invalid',  '{}', '{"full_name":"Staff S"}'),
    (s2, 'authenticated', 'authenticated', 's2@example.invalid', '{}', '{"full_name":"Staff Dos"}');
  update public.profiles set plan = 'pro' where id in (a, b);
  update public.profiles set role = 'staff' where id in (s, s2);
  insert into public.staff_accounts (staff_id, owner_id, permissions)
  values (s, a, array['createTickets','scanQr']), (s2, a, array['scanQr']);

  perform set_config('request.jwt.claims', format(c, a), true);
  set local role authenticated;
  insert into public.venues (owner_id, name) values (a, 'Local A');
  insert into public.events (owner_id, name, starts_at, ends_at, capacity, access_type, ticket_price)
  values (a, 'E1', now() + interval '1 hour', now() + interval '1 day', 5, 'paid', 50) returning id into e1;
  insert into public.events (owner_id, name, starts_at, ends_at, capacity, access_type, ticket_price)
  values (a, 'E2', now() + interval '1 hour', now() + interval '1 day', 10, 'paid', 30) returning id into e2;
  select id into g1 from public.ticket_types where event_id = e1;
  select id into g2 from public.ticket_types where event_id = e2;
  perform public.set_event_status(e1, 'active');
  perform public.set_event_status(e2, 'active');
  perform public.staff_set_events(s, array[e1]);
  perform public.staff_set_events(s2, array[e1]);
  debt  := (public.create_ticket(e1, 'Debe', g1, null, 'pending') ->> 'ticket_id')::uuid;
  debt2 := (public.create_ticket(e1, 'Debe Dos', g1, null, 'pending') ->> 'ticket_id')::uuid;

  -- Permisos
  perform set_config('request.jwt.claims', format(c, s2), true);
  perform testkit.t('sin permiso de vender no abre caja', format('select public.open_cash(%L, 0)', e1), 'forbidden');
  perform testkit.t('ni ve la venta', format('select public.door_sale_status(%L)', e1), 'forbidden');
  perform testkit.t('cobrar en puerta sin caja sigue funcionando', format('select public.confirm_checkin(%L)->>''result''', debt2), 'OK:payment_collected');
  perform set_config('request.jwt.claims', format(c, s), true);
  perform testkit.t('no vende en un evento no asignado', format('select public.open_cash(%L, 0)', e2), 'forbidden');

  -- Apertura
  perform testkit.t('vender exige caja abierta', format(sell, k1, e1, g1, 'Ana', 'cash', 50, false), 'cash_not_open');
  perform testkit.t('monto inicial negativo', format('select public.open_cash(%L, -1)', e1), 'invalid_amount');
  perform testkit.t('monto con más de dos decimales', format('select public.open_cash(%L, 1.005)', e1), 'invalid_amount');
  box := (public.open_cash(e1, 100) ->> 'id')::uuid;
  perform testkit.t('no se abren dos cajas a la vez', format('select public.open_cash(%L, 0)', e1), 'cash_already_open');
  perform testkit.t('estado: precio y disponibles', format('select x->>''price'' || ''/'' || (x->>''available'') from jsonb_array_elements(public.door_sale_status(%L)->''types'') x', e1), 'OK:50.00/3');

  -- Ventas
  m := public.sell_ticket(k1, e1, g1, ' Ana ', '70012345', 'cash', 50, false); q1 := m ->> 'qr_token';
  reset role;
  perform testkit.t('la venta queda pagada', format('select payment_status || ''|'' || status || ''|'' || guest_name || ''|'' || unit_price from public.tickets where id = %L', k1), 'OK:paid|issued|Ana|50.00');
  set local role authenticated;
  m := public.sell_ticket(k1, e1, g1, 'Ana', '70012345', 'cash', 50, false); q1b := m ->> 'qr_token';
  perform testkit.t('reintentar no vende dos veces', format('select public.door_sale_status(%L)->''session''->>''tickets''', e1), 'OK:1');
  perform testkit.t('tras el reintento vale el QR nuevo', format('select public.validate_qr(%L,%L)->>''result''', q1, e1), 'OK:invalid');
  perform testkit.t('el QR vendido permite ingresar', format('select public.validate_qr(%L,%L)->>''result''', q1b, e1), 'OK:valid');
  perform testkit.t('precio distinto al vigente', format(sell, k2, e1, g1, 'Luis', 'cash', 40, false), 'price_changed');
  reset role;
  perform testkit.t('el rechazo no deja entrada', format('select count(*)::text from public.tickets where id = %L', k2), 'OK:0');
  set local role authenticated;
  perform testkit.t('método no admitido', format(sell, k2, e1, g1, 'Luis', 'card', 50, false), 'invalid_sale');
  perform testkit.t('nombre obligatorio', format(sell, k2, e1, g1, ' ', 'cash', 50, false), 'invalid_guest_name');
  perform testkit.t('categoría de otro evento', format(sell, k2, e1, g2, 'Luis', 'cash', 30, false), 'invalid_ticket_type');
  perform testkit.t('vender e ingresar de una vez', format('select (x->>''admitted'') || ''|'' || coalesce(x->>''qr_token'', ''sin qr'') from public.sell_ticket(%L,%L,%L,''Luis'',null,''transfer'',50,true) x', k2, e1, g1), 'OK:true|sin qr');
  reset role;
  perform testkit.t('queda como ingresada', format('select status::text from public.tickets where id = %L', k2), 'OK:used');
  set local role authenticated;
  perform testkit.t('cobro en puerta con caja abierta', format('select public.confirm_checkin(%L)->>''result''', debt), 'OK:payment_collected');
  perform testkit.t('cuentas: efectivo, transferencia y esperado', format('select concat_ws(''/'', x->>''tickets'', x->>''cash'', x->>''transfer'', x->>''expected_cash'') from (select public.door_sale_status(%L)->''session'' x) q', e1), 'OK:3/100.00/50.00/200.00');
  perform public.sell_ticket(k3, e1, g1, 'Eva', null, 'cash', 50, false);
  perform testkit.t('respeta el aforo', format(sell, gen_random_uuid(), e1, g1, 'Tarde', 'cash', 50, false), 'sold_out');

  -- Las tablas no se tocan directamente
  perform testkit.t('no se leen las cajas directamente', 'select count(*) from public.cash_sessions', '%permission denied%');
  perform testkit.t('no se insertan movimientos', format('insert into public.cash_movements (session_id, ticket_id, method, amount) values (%L,%L,''cash'',1)', box, k1), '%permission denied%');

  -- Cierre
  perform set_config('request.jwt.claims', format(c, s2), true);
  perform testkit.t('otra persona no cierra la caja', format('select public.close_cash(%L, 250)', box), 'forbidden');
  perform set_config('request.jwt.claims', format(c, b), true);
  perform testkit.t('otro administrador tampoco', format('select public.close_cash(%L, 250)', box), 'forbidden');
  perform testkit.t('ni ve el informe', format('select public.event_cash_report(%L)', e1), 'forbidden');
  perform set_config('request.jwt.claims', format(c, s), true);
  perform testkit.t('una diferencia exige justificación', format('select public.close_cash(%L, 240, '' '')', box), 'difference_reason_required');
  reset role;
  update public.staff_accounts set permissions = array['scanQr'] where staff_id = s;
  set local role authenticated;
  perform testkit.t('sin permiso ya no vende', format(sell, gen_random_uuid(), e1, g1, 'X', 'cash', 50, false), 'forbidden');
  perform testkit.t('pero cierra su caja', format('select concat_ws(''/'', x->>''expected_cash'', x->>''counted_cash'', x->>''difference_reason'') from public.close_cash(%L, 240, ''Cambio mal dado'') x', box), 'OK:250.00/240.00/Cambio mal dado');
  perform testkit.t('no se cierra dos veces', format('select public.close_cash(%L, 250)', box), 'cash_already_closed');

  perform set_config('request.jwt.claims', format(c, a), true);
  perform testkit.t('el administrador ve el informe', format('select concat_ws(''/'', x->0->>''seller_name'', x->0->>''tickets'', x->0->>''counted_cash'') from public.event_cash_report(%L) x', e1), 'OK:Staff S/4/240.00');
  perform testkit.t('queda en la auditoría', format('select string_agg(action || '':'' || result, '','' order by id) from public.audit_log where actor_id = %L and action like ''cash%%''', s), 'OK:cash_opened:ok,cash_closed:difference');
  perform public.open_cash(e2, 0);
  perform testkit.t('el administrador también vende', format(sell, gen_random_uuid(), e2, g2, 'Caja', 'cash', 30, false), 'OK:30.00');
  set local role anon;
  perform testkit.t('anónimo no vende', format(sell, gen_random_uuid(), e1, g1, 'X', 'cash', 50, false), '%permission denied%');
  reset role;
  perform testkit.t('una caja cerrada no se modifica', format('update public.cash_sessions set counted_cash = 250 where id = %L', box), 'cash_history_immutable');

  select count(*) filter (where ok) || ' PASS, ' || count(*) filter (where not ok) || ' FAIL. ' ||
         coalesce(string_agg(name || ' => ' || got, ' ;; ' order by n) filter (where not ok), '') into msg from testkit.r;
  raise exception 'RESULTS: %', msg;
end $t$;
