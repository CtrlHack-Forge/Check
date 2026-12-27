-- 24 · Ventas presenciales por staff y cierre de caja.
--   · Vende el staff asignado al evento con permiso `createTickets`, o el administrador.
--   · Cada venta exige una caja abierta por quien vende; el precio lo pone la base.
--   · Los cobros en puerta (entrada «por cobrar» que ingresa) entran a la caja abierta.
--   · Al cerrar se cuenta el efectivo; una diferencia exige justificación.
-- No cambia las funciones existentes: sin cajas abiertas, todo sigue como antes.

create table public.cash_sessions (
  id                uuid primary key default gen_random_uuid(),
  event_id          uuid not null references public.events(id) on delete restrict,
  seller_id         uuid not null references public.profiles(id) on delete restrict,
  opening_amount    numeric(10,2) not null check (opening_amount >= 0),
  opened_at         timestamptz not null default now(),
  closed_at         timestamptz,
  closed_by         uuid references public.profiles(id) on delete restrict,
  expected_cash     numeric(10,2),
  counted_cash      numeric(10,2) check (counted_cash >= 0),
  difference_reason text check (char_length(difference_reason) <= 300),
  constraint cash_sessions_closed_chk check (
    (closed_at is null and closed_by is null and expected_cash is null and counted_cash is null)
    or (closed_at is not null and closed_by is not null and expected_cash is not null and counted_cash is not null)),
  constraint cash_sessions_reason_chk check (
    counted_cash is null or counted_cash = expected_cash or coalesce(btrim(difference_reason), '') <> '')
);
create unique index cash_sessions_one_open on public.cash_sessions (event_id, seller_id) where closed_at is null;
create index cash_sessions_event_idx on public.cash_sessions (event_id, opened_at desc);
create index cash_sessions_seller_idx on public.cash_sessions (seller_id);

create table public.cash_movements (
  id         bigint generated always as identity primary key,
  session_id uuid not null references public.cash_sessions(id) on delete restrict,
  ticket_id  uuid not null unique references public.tickets(id) on delete restrict,
  method     text not null check (method in ('cash', 'transfer')),
  amount     numeric(10,2) not null check (amount >= 0),
  created_at timestamptz not null default now()
);
create index cash_movements_session_idx on public.cash_movements (session_id);

-- Solo se leen y escriben con las funciones de abajo.
alter table public.cash_sessions enable row level security;
alter table public.cash_movements enable row level security;
revoke all on public.cash_sessions, public.cash_movements from public, anon, authenticated;
-- Igual que en las demás tablas (migración 20), por si algún día se concede lectura.
create policy mfa_restrict on public.cash_sessions as restrictive for all to authenticated
  using ((select private.mfa_ok())) with check ((select private.mfa_ok()));
create policy mfa_restrict on public.cash_movements as restrictive for all to authenticated
  using ((select private.mfa_ok())) with check ((select private.mfa_ok()));

create function private.guard_cash_history() returns trigger
language plpgsql set search_path = '' as $$
begin
  if tg_op = 'UPDATE' and tg_table_name = 'cash_sessions' then
    if old.closed_at is null then return new; end if;
  end if;
  raise exception 'cash_history_immutable' using errcode = 'P0001';
end $$;
create trigger cash_sessions_immutable before update or delete on public.cash_sessions
  for each row execute function private.guard_cash_history();
create trigger cash_movements_immutable before update or delete on public.cash_movements
  for each row execute function private.guard_cash_history();

alter table public.audit_log drop constraint audit_log_action_check;
alter table public.audit_log add constraint audit_log_action_check check (action = any (array[
  'order_approved','order_rejected','payment_conflict','verifier_granted','verifier_revoked',
  'staff_created','staff_updated','staff_activated','staff_deactivated','staff_deleted',
  'staff_password_reset','staff_events_changed','ticket_issued','cash_opened','cash_closed']));
alter table public.audit_log drop constraint audit_log_actor_permission_check;
alter table public.audit_log add constraint audit_log_actor_permission_check
  check (actor_permission in ('admin','verifier','seller'));

create function private.can_sell_at_door(p_event_id uuid) returns boolean
language sql stable security definer set search_path = '' as $$
  select (private.is_event_staff(p_event_id)
          and exists (select 1 from public.staff_accounts sa
                      where sa.staff_id = (select auth.uid()) and sa.active
                        and 'createTickets' = any (sa.permissions)))
      or (private.owns_event(p_event_id)
          and exists (select 1 from public.events e where e.id = p_event_id and e.status in ('active', 'live')))
$$;

create function private.cash_summary(p_session_id uuid) returns jsonb
language sql stable security definer set search_path = '' as $$
  select jsonb_build_object(
    'id', s.id, 'event_id', s.event_id, 'opening_amount', s.opening_amount, 'opened_at', s.opened_at,
    'tickets', count(m.id),
    'cash', coalesce(sum(m.amount) filter (where m.method = 'cash'), 0),
    'transfer', coalesce(sum(m.amount) filter (where m.method = 'transfer'), 0),
    'expected_cash', coalesce(s.expected_cash, s.opening_amount + coalesce(sum(m.amount) filter (where m.method = 'cash'), 0)),
    'counted_cash', s.counted_cash, 'closed_at', s.closed_at, 'difference_reason', s.difference_reason)
  from public.cash_sessions s left join public.cash_movements m on m.session_id = s.id
  where s.id = p_session_id group by s.id
$$;

-- Lo que necesita la pantalla de venta: la caja abierta de quien pregunta y qué puede vender.
create function public.door_sale_status(p_event_id uuid) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare e public.events; v_session uuid; v_left int;
begin
  -- Quien tiene una caja abierta la ve aunque ya no pueda vender: debe poder cerrarla.
  select id into v_session from public.cash_sessions
   where event_id = p_event_id and seller_id = auth.uid() and closed_at is null;
  if auth.uid() is null or private.current_user_role() is null
     or (v_session is null and not private.can_sell_at_door(p_event_id)) then
    raise exception 'forbidden' using errcode = '42501';
  end if;
  select * into e from public.events where id = p_event_id;
  v_left := e.capacity - private.event_committed(p_event_id);
  return jsonb_build_object(
    'can_sell', private.can_sell_at_door(p_event_id) and e.ends_at > now(),
    'session', case when v_session is not null then private.cash_summary(v_session) end,
    'types', (select coalesce(jsonb_agg(jsonb_build_object(
                 'id', t.id, 'name', t.name,
                 'price', case when e.access_type = 'free' then 0 else t.price end,
                 'available', greatest(least(t.capacity - private.held_seats(t.id), v_left), 0))
               order by t.position, t.price), '[]'::jsonb)
              from public.ticket_types t where t.event_id = p_event_id and t.active));
end $$;

create function public.open_cash(p_event_id uuid, p_opening_amount numeric) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare v_uid uuid := auth.uid(); v_owner uuid; v_id uuid;
begin
  if v_uid is null or not private.can_sell_at_door(p_event_id) then
    raise exception 'forbidden' using errcode = '42501';
  end if;
  if p_opening_amount is null or p_opening_amount not between 0 and 99999999
     or p_opening_amount <> round(p_opening_amount, 2) then
    raise exception 'invalid_amount' using errcode = 'P0001';
  end if;
  insert into public.cash_sessions (event_id, seller_id, opening_amount)
  values (p_event_id, v_uid, p_opening_amount)
  on conflict (event_id, seller_id) where closed_at is null do nothing
  returning id into v_id;
  if v_id is null then raise exception 'cash_already_open' using errcode = 'P0001'; end if;

  select owner_id into v_owner from public.events where id = p_event_id;
  insert into public.audit_log (owner_id, actor_id, actor_permission, action, result)
  values (v_owner, v_uid, case when v_uid = v_owner then 'admin' else 'seller' end, 'cash_opened', 'ok');
  return private.cash_summary(v_id);
end $$;

-- `p_ticket_id` lo genera la app: si se corta la conexión y reintenta, no vende dos veces.
-- `p_amount` es el precio que se mostró y cobró; si el administrador lo cambió, se rechaza.
create function public.sell_ticket(
  p_ticket_id uuid, p_event_id uuid, p_ticket_type_id uuid, p_guest_name text, p_guest_phone text,
  p_method text, p_amount numeric, p_admit boolean
) returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  v_uid uuid := auth.uid(); e public.events; t public.tickets; v_session uuid;
  v_max int; v_count int; v_token text := encode(extensions.gen_random_bytes(32), 'hex');
begin
  if v_uid is null or not private.can_sell_at_door(p_event_id) then
    raise exception 'forbidden' using errcode = '42501';
  end if;
  if p_admit and not private.can_operate_door(p_event_id) then
    raise exception 'forbidden' using errcode = '42501';
  end if;
  if p_ticket_id is null or p_method is null or p_method not in ('cash', 'transfer') then
    raise exception 'invalid_sale' using errcode = 'P0001';
  end if;
  if coalesce(btrim(p_guest_name), '') = '' or char_length(p_guest_name) > 120 then
    raise exception 'invalid_guest_name' using errcode = 'P0001';
  end if;

  -- La caja se bloquea primero: no se puede cerrar a mitad de una venta.
  select id into v_session from public.cash_sessions
   where event_id = p_event_id and seller_id = v_uid and closed_at is null for update;
  if v_session is null then raise exception 'cash_not_open' using errcode = 'P0001'; end if;

  select tk.* into t from public.tickets tk
    join public.cash_movements m on m.ticket_id = tk.id and m.session_id = v_session
   where tk.id = p_ticket_id for update of tk;
  if found then
    -- Reintento de una venta ya hecha: mismo ticket, con un QR nuevo (la base no guarda el anterior).
    if t.status = 'issued' then
      update public.tickets set qr_token_hash = encode(extensions.digest(v_token, 'sha256'), 'hex') where id = t.id;
    end if;
    return jsonb_build_object('ticket_id', t.id, 'amount', t.unit_price, 'admitted', t.status = 'used',
                              'qr_token', case when t.status = 'issued' then v_token end);
  end if;

  select * into e from public.events where id = p_event_id;
  if e.ends_at <= now() then raise exception 'event_closed' using errcode = 'P0001'; end if;

  -- Mismo orden de bloqueos y mismo límite del plan que create_ticket.
  perform 1 from public.profiles where id = e.owner_id for update;
  select pl.max_tickets_month into v_max
  from public.profiles p join public.plan_limits pl on pl.plan = p.plan where p.id = e.owner_id;
  if v_max is not null then
    select count(*) into v_count
    from public.tickets tk join public.events ev on ev.id = tk.event_id
    where ev.owner_id = e.owner_id and tk.status <> 'cancelled'
      and date_trunc('month', tk.created_at at time zone 'America/La_Paz')
        = date_trunc('month', now() at time zone 'America/La_Paz');
    if v_count >= v_max then
      raise exception 'plan_limit_tickets' using errcode = 'P0001',
        hint = 'El plan permite ' || v_max || ' QR por mes.';
    end if;
  end if;

  insert into public.tickets (id, event_id, ticket_type_id, guest_name, guest_phone, qr_token_hash, payment_status,
                              payment_confirmed_at, payment_confirmed_by, created_by)
  values (p_ticket_id, p_event_id, p_ticket_type_id, btrim(p_guest_name), nullif(btrim(p_guest_phone), ''),
          encode(extensions.digest(v_token, 'sha256'), 'hex'), 'paid', now(), v_uid, v_uid)
  returning * into t;
  if p_amount is distinct from t.unit_price then
    raise exception 'price_changed' using errcode = 'P0001', hint = 'El precio actual es ' || t.unit_price;
  end if;
  insert into public.cash_movements (session_id, ticket_id, method, amount)
  values (v_session, t.id, p_method, t.unit_price);
  insert into public.audit_log (owner_id, actor_id, actor_permission, action, result)
  values (e.owner_id, v_uid, case when v_uid = e.owner_id then 'admin' else 'seller' end, 'ticket_issued', 'ok');

  if p_admit then
    update public.tickets set status = 'used', checked_in_at = now(), checked_in_by = v_uid where id = t.id;
    insert into public.scan_logs (event_id, ticket_id, scanned_by, result)
    values (p_event_id, t.id, v_uid, 'manual_checkin');
  end if;
  return jsonb_build_object('ticket_id', t.id, 'amount', t.unit_price, 'admitted', coalesce(p_admit, false),
                            'qr_token', case when p_admit then null else v_token end);
end $$;

-- Cobro en puerta: `confirm_checkin` marca pagada e ingresada una entrada «por cobrar». Si quien
-- cobra tiene caja abierta en ese evento, el dinero cuenta en su cierre (como efectivo).
create function private.record_door_payment() returns trigger
language plpgsql security definer set search_path = '' as $$
declare v_session uuid;
begin
  select id into v_session from public.cash_sessions
   where event_id = new.event_id and seller_id = auth.uid() and closed_at is null for update;
  if v_session is not null then
    insert into public.cash_movements (session_id, ticket_id, method, amount)
    values (v_session, new.id, 'cash', coalesce(new.unit_price,
      (select price from public.ticket_types where id = new.ticket_type_id),
      (select ticket_price from public.events where id = new.event_id), 0));
  end if;
  return null;
end $$;
create trigger tickets_door_payment after update of payment_status on public.tickets
  for each row when (old.payment_status = 'pending' and new.payment_status = 'paid'
                     and old.status = 'issued' and new.status = 'used')
  execute function private.record_door_payment();

-- La cierra quien la abrió, o el administrador si quedó abandonada.
create function public.close_cash(p_session_id uuid, p_counted_cash numeric, p_reason text default null) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare v_uid uuid := auth.uid(); s public.cash_sessions; v_owner uuid; v_expected numeric(10,2);
begin
  select * into s from public.cash_sessions where id = p_session_id for update;
  select owner_id into v_owner from public.events where id = s.event_id;
  if s.id is null or v_uid is null or private.current_user_role() is null
     or not (s.seller_id = v_uid or private.owns_event(s.event_id)) then
    raise exception 'forbidden' using errcode = '42501';
  end if;
  if s.closed_at is not null then raise exception 'cash_already_closed' using errcode = 'P0001'; end if;
  if p_counted_cash is null or p_counted_cash not between 0 and 99999999
     or p_counted_cash <> round(p_counted_cash, 2) then
    raise exception 'invalid_amount' using errcode = 'P0001';
  end if;
  select s.opening_amount + coalesce(sum(amount) filter (where method = 'cash'), 0) into v_expected
  from public.cash_movements where session_id = s.id;
  if p_counted_cash <> v_expected and coalesce(btrim(p_reason), '') = '' then
    raise exception 'difference_reason_required' using errcode = 'P0001', hint = (p_counted_cash - v_expected)::text;
  end if;
  update public.cash_sessions
     set closed_at = now(), closed_by = v_uid, expected_cash = v_expected, counted_cash = p_counted_cash,
         difference_reason = nullif(btrim(p_reason), '')
   where id = s.id;
  insert into public.audit_log (owner_id, actor_id, actor_permission, action, result, reason)
  values (v_owner, v_uid, case when v_uid = v_owner then 'admin' else 'seller' end, 'cash_closed',
          case when p_counted_cash = v_expected then 'ok' else 'difference' end, nullif(btrim(p_reason), ''));
  return private.cash_summary(s.id);
end $$;

-- Cajas del evento, para el administrador.
create function public.event_cash_report(p_event_id uuid) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
begin
  if auth.uid() is null or not private.owns_event(p_event_id) then
    raise exception 'forbidden' using errcode = '42501';
  end if;
  return (select coalesce(jsonb_agg(private.cash_summary(s.id) || jsonb_build_object('seller_name', p.full_name)
                                    order by s.opened_at desc), '[]'::jsonb)
          from public.cash_sessions s join public.profiles p on p.id = s.seller_id where s.event_id = p_event_id);
end $$;

revoke all on function private.guard_cash_history(), private.can_sell_at_door(uuid), private.cash_summary(uuid),
  private.record_door_payment() from public, anon, authenticated;
revoke all on function public.door_sale_status(uuid), public.open_cash(uuid, numeric),
  public.sell_ticket(uuid, uuid, uuid, text, text, text, numeric, boolean),
  public.close_cash(uuid, numeric, text), public.event_cash_report(uuid) from public, anon;
grant execute on function public.door_sale_status(uuid), public.open_cash(uuid, numeric),
  public.sell_ticket(uuid, uuid, uuid, text, text, text, numeric, boolean),
  public.close_cash(uuid, numeric, text), public.event_cash_report(uuid) to authenticated;
