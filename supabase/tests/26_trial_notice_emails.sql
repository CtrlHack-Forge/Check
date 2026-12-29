-- Avisos de vencimiento por correo (migración 25). NUNCA en producción: ver supabase/tests/local.
-- El resultado llega como excepción 'RESULTS: N PASS, M FAIL' y revierte todo.
do $t$
declare
  a uuid := gen_random_uuid(); b uuid := gen_random_uuid(); s uuid := gen_random_uuid();
  va uuid; vb uuid; j jsonb; msg text;
begin
  create schema testkit;
  create table testkit.r (n serial, name text, ok boolean, got text);
  grant usage on schema testkit to anon, authenticated, service_role;
  grant insert, select on testkit.r to anon, authenticated, service_role;
  grant usage on sequence testkit.r_n_seq to anon, authenticated, service_role;
  create function testkit.t(p_name text, p_sql text, p_expect text) returns void language plpgsql as $f$
  declare v text;
  begin
    begin execute p_sql into v; v := 'OK:' || coalesce(v, 'null');
    exception when others then v := sqlerrm; end;
    insert into testkit.r (name, ok, got) values (p_name, v like p_expect, left(v, 160));
  end $f$;
  -- Fija cuánto falta para el fin de la prueba de un local.
  create function testkit.ends_in(p_venue uuid, p_left interval) returns void language plpgsql as $f$
  begin
    alter table public.venue_trials disable trigger venue_trials_immutable;
    update public.venue_trials set started_at = now() + p_left - interval '14 days', ends_at = now() + p_left where venue_id = p_venue;
    alter table public.venue_trials enable trigger venue_trials_immutable;
  end $f$;
  create function testkit.state(p_venue uuid) returns text language sql as
    $f$ select string_agg(kind || '=' || email_status, ',' order by due_at) from public.trial_notifications where venue_id = p_venue $f$;

  insert into auth.users (id, aud, role, email, raw_app_meta_data, raw_user_meta_data, email_confirmed_at) values
    (a, 'authenticated', 'authenticated', 'a@example.invalid', '{}', '{}', now()),
    (b, 'authenticated', 'authenticated', 'b@example.invalid', '{}', '{}', now()),
    (s, 'authenticated', 'authenticated', 's@example.invalid', '{}', '{}', now());
  update public.profiles set role = 'super_admin' where id = s;
  insert into public.venues (owner_id, name) values (a, 'Local A') returning id into va;
  insert into public.venues (owner_id, name) values (b, 'Local B') returning id into vb;
  insert into public.venue_trials (venue_id, owner_id, started_at, ends_at) values
    (va, a, now(), now() + interval '14 days'), (vb, b, now(), now() + interval '14 days');

  -- Permisos: las funciones entregan correos
  perform set_config('request.jwt.claims', format('{"sub":"%s","role":"authenticated"}', a), true);
  set local role anon;
  perform testkit.t('anon no toma avisos', 'select public.claim_trial_notice()', '%permission denied%');
  perform testkit.t('anon no marca avisos', format('select public.finish_trial_notice(%L, ''d7'')', va), '%permission denied%');
  set local role authenticated;
  perform testkit.t('un administrador no toma avisos', 'select public.claim_trial_notice()', '%permission denied%');
  perform testkit.t('un administrador no marca avisos', format('select public.finish_trial_notice(%L, ''d7'')', va), '%permission denied%');

  set local role service_role;
  perform testkit.t('con 14 días no hay avisos', 'select public.claim_trial_notice()::text', 'OK:null');

  -- 7 días: se toma una vez, con los datos del local
  reset role; perform testkit.ends_in(va, interval '6 days 23 hours');
  set local role service_role;
  j := public.claim_trial_notice();
  perform testkit.t('7 días: datos del aviso', format('select %L', concat_ws('|', j ->> 'kind', j ->> 'email', j ->> 'venue_name', j ->> 'gate')), 'OK:d7|a@example.invalid|Local A|false');
  perform testkit.t('fecha de fin correcta', format('select (%L::timestamptz = ends_at)::text from public.venue_trials where venue_id = %L', j ->> 'ends_at', va), 'OK:true');
  perform testkit.t('reservado: no se toma dos veces', 'select public.claim_trial_notice()::text', 'OK:null');

  -- Fallo y reintento
  perform public.finish_trial_notice(va, 'd7', 'resend: HTTP 500');
  perform testkit.t('fallo: queda pendiente con su error', format('select email_status || ''|'' || attempts || ''|'' || last_error || ''|'' || (sent_at is null) from public.trial_notifications where venue_id = %L', va), 'OK:pending|1|resend: HTTP 500|true');
  perform testkit.t('fallo: espera una hora', format('select (next_attempt_at = now() + interval ''1 hour'')::text from public.trial_notifications where venue_id = %L', va), 'OK:true');
  perform testkit.t('fallo: no se reintenta antes', 'select public.claim_trial_notice()::text', 'OK:null');
  reset role; update public.trial_notifications set next_attempt_at = now();
  set local role service_role;
  perform testkit.t('se reintenta al cumplirse la espera', 'select public.claim_trial_notice() ->> ''kind''', 'OK:d7');
  perform public.finish_trial_notice(va, 'd7', 'x');
  perform testkit.t('la espera crece', format('select (next_attempt_at = now() + interval ''2 hours'')::text from public.trial_notifications where venue_id = %L', va), 'OK:true');

  -- 3 días: reemplaza al de 7 que no salió
  reset role; perform testkit.ends_in(va, interval '2 days 23 hours');
  update public.trial_notifications set due_at = now() - interval '1 day' where kind = 'd7';
  set local role service_role;
  perform testkit.t('3 días: reemplaza al anterior', 'select public.claim_trial_notice() ->> ''kind''', 'OK:d3');
  perform testkit.t('el anterior queda fallido', format('select testkit.state(%L)', va), 'OK:d7=failed,d3=pending');
  perform public.finish_trial_notice(va, 'd3');
  perform testkit.t('enviado', format('select email_status || ''|'' || (sent_at is not null) || ''|'' || (last_error is null) from public.trial_notifications where venue_id = %L and kind = ''d3''', va), 'OK:sent|true|true');
  perform public.finish_trial_notice(va, 'd3', 'tarde');
  perform testkit.t('un error tardío no deshace un envío', format('select email_status || coalesce(last_error, '''') from public.trial_notifications where venue_id = %L and kind = ''d3''', va), 'OK:sent');
  perform testkit.t('enviado: no se repite', 'select public.claim_trial_notice()::text', 'OK:null');

  -- Cuentas que no reciben correo
  reset role; perform testkit.ends_in(vb, interval '20 hours');
  update public.profiles set status = 'suspended' where id = b;
  set local role service_role;
  perform testkit.t('local suspendido: no se envía', 'select public.claim_trial_notice()::text', 'OK:null');
  reset role; update public.profiles set status = 'active' where id = b;
  update auth.users set email_confirmed_at = null where id = b;
  set local role service_role;
  perform testkit.t('correo sin confirmar: no se envía', 'select public.claim_trial_notice()::text', 'OK:null');
  reset role; update auth.users set email_confirmed_at = now() where id = b;
  update public.platform_settings set commercial_gate = true where id;
  set local role service_role;
  j := public.claim_trial_notice();
  perform testkit.t('1 día: avisa si habrá bloqueo', format('select %L', concat_ws('|', j ->> 'kind', j ->> 'email', j ->> 'gate')), 'OK:d1|b@example.invalid|true');

  -- Contratar un plan cancela lo pendiente
  reset role;
  insert into public.venue_subscriptions (venue_id, plan, payment_note, activated_by) values (vb, 'pro', 'pagado', s);
  update public.trial_notifications set next_attempt_at = now() where venue_id = vb;
  set local role service_role;
  perform testkit.t('con plan no se avisa', 'select public.claim_trial_notice()::text', 'OK:null');
  perform testkit.t('con plan queda omitido', format('select testkit.state(%L)', vb), 'OK:d7=skipped,d3=skipped,d1=skipped');

  -- Vencida
  reset role; perform testkit.ends_in(va, interval '-1 hour');
  set local role service_role;
  perform testkit.t('al vencer', 'select public.claim_trial_notice() ->> ''kind''', 'OK:expired');
  reset role;
  update public.trial_notifications set due_at = now() - interval '4 days', next_attempt_at = now(), attempts = 0 where venue_id = va and kind = 'expired';
  update public.trial_notifications set due_at = now() - interval '5 days' where venue_id = va and kind <> 'expired';
  set local role service_role;
  perform testkit.t('un aviso de hace más de 3 días ya no sale', 'select public.claim_trial_notice()::text', 'OK:null');
  perform testkit.t('y queda omitido', format('select email_status from public.trial_notifications where venue_id = %L and kind = ''expired''', va), 'OK:skipped');

  reset role;
  select format('RESULTS: %s PASS, %s FAIL', count(*) filter (where ok), count(*) filter (where not ok))
         || coalesce(E'\n' || string_agg(format('%s: %s', name, got), E'\n' order by n) filter (where not ok), '')
    into msg from testkit.r;
  raise exception '%', msg;
end $t$;
