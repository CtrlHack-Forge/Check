-- 25 · Envío por correo de los avisos de vencimiento de la prueba (7, 3, 1 días y al vencer).
-- La cola `trial_notifications` y su tarea ya existían (19). Esto permite que la Edge Function
-- `send-notices` tome los avisos de a uno y anote el resultado. No envía nada por sí sola.
--   · Un aviso reemplazado por otro más nuevo, o con más de 3 días, ya no se envía.
--   · Un fallo se reintenta con espera creciente (1 h, 2 h, 3 h…) hasta que deja de ser oportuno.

alter table public.trial_notifications add column next_attempt_at timestamptz not null default now();

create function public.claim_trial_notice() returns jsonb
language plpgsql security definer set search_path = '' as $$
declare n public.trial_notifications;
begin
  -- Pone la cola al día: agrega lo que venció recién y anula lo de locales que ya tienen plan.
  perform private.enqueue_trial_notifications();
  update public.trial_notifications x
     set email_status = case when x.attempts > 0 then 'failed' else 'skipped' end
   where x.email_status = 'pending'
     and (x.due_at < now() - interval '3 days'
          or exists (select 1 from public.trial_notifications y where y.venue_id = x.venue_id and y.due_at > x.due_at));

  -- Queda reservado 15 minutos: si la función se corta a mitad, otra corrida lo retoma.
  update public.trial_notifications x
     set attempts = x.attempts + 1, next_attempt_at = now() + interval '15 minutes'
   where (x.venue_id, x.kind) = (
     select q.venue_id, q.kind
     from public.trial_notifications q
     join public.venues v on v.id = q.venue_id
     join public.profiles p on p.id = v.owner_id and p.status = 'active'
     join auth.users u on u.id = v.owner_id and u.email <> '' and u.email_confirmed_at is not null
     where q.email_status = 'pending' and q.next_attempt_at <= now()
     order by q.due_at limit 1
     for update of q skip locked)
  returning x.* into n;
  if n.venue_id is null then return null; end if;

  return (select jsonb_build_object('venue_id', v.id, 'kind', n.kind, 'email', u.email,
            'venue_name', v.name, 'ends_at', t.ends_at,
            'gate', coalesce((select commercial_gate from public.platform_settings where id), false))
          from public.venues v
          join public.venue_trials t on t.venue_id = v.id
          join auth.users u on u.id = v.owner_id
          where v.id = n.venue_id);
end $$;

-- `p_error` nulo = enviado.
create function public.finish_trial_notice(p_venue_id uuid, p_kind text, p_error text default null) returns void
language sql security definer set search_path = '' as $$
  update public.trial_notifications
     set email_status = case when p_error is null then 'sent' else email_status end,
         sent_at = case when p_error is null then now() end,
         last_error = left(p_error, 500),
         next_attempt_at = now() + attempts * interval '1 hour'
   where venue_id = p_venue_id and kind = p_kind and email_status <> 'sent'
$$;

-- Entregan correos de los administradores: solo para la Edge Function.
revoke all on function public.claim_trial_notice(), public.finish_trial_notice(uuid, text, text)
  from public, anon, authenticated;
grant execute on function public.claim_trial_notice(), public.finish_trial_notice(uuid, text, text) to service_role;
