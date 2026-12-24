// Pruebas SQL sin tocar ningún proyecto de Supabase: Postgres temporal en memoria (PGlite) con lo
// mínimo de Supabase simulado. No sustituye una prueba en Supabase real ni cubre concurrencia.
//   cd supabase/tests/local && npm ci && npm test
import { PGlite } from '@electric-sql/pglite';
import { pgcrypto } from '@electric-sql/pglite/contrib/pgcrypto';
import { pg_trgm } from '@electric-sql/pglite/contrib/pg_trgm';
import { readFileSync, readdirSync } from 'node:fs';
import { dirname, resolve } from 'node:path';
import { fileURLToPath } from 'node:url';

const root = resolve(dirname(fileURLToPath(import.meta.url)), '../..');
// 14_status_audit_trial.sql es histórica: la reemplazan las reglas de las migraciones 17 y 18.
const tests = readdirSync(`${root}/tests`).filter(f => f.endsWith('.sql') && !f.startsWith('14_')).sort();

const db = new PGlite({ extensions: { pgcrypto, pg_trgm } });
await db.exec(`
  create role anon nologin; create role authenticated nologin; create role service_role nologin bypassrls;
  create schema extensions; create schema auth; create schema cron;
  grant usage on schema public, extensions, auth to anon, authenticated, service_role;
  alter default privileges in schema public grant all on tables to anon, authenticated, service_role;
  alter default privileges in schema public grant all on sequences to anon, authenticated, service_role;
  alter default privileges in schema public grant execute on functions to anon, authenticated, service_role;
  create table auth.users (id uuid primary key, aud text, role text, email text, phone text,
    raw_app_meta_data jsonb, raw_user_meta_data jsonb, is_anonymous boolean default false,
    created_at timestamptz default now(), email_confirmed_at timestamptz, last_sign_in_at timestamptz);
  create table auth.sessions (id uuid primary key default gen_random_uuid(),
    user_id uuid references auth.users(id) on delete cascade, aal text,
    created_at timestamptz default now(), updated_at timestamptz, not_after timestamptz);
  create table auth.mfa_factors (id uuid primary key default gen_random_uuid(),
    user_id uuid references auth.users(id) on delete cascade, friendly_name text, secret text,
    factor_type text, status text, created_at timestamptz default now(), updated_at timestamptz);
  create function auth.jwt() returns jsonb language sql stable as
    $$ select coalesce(nullif(current_setting('request.jwt.claims', true), ''), '{}')::jsonb $$;
  create function auth.uid() returns uuid language sql stable as
    $$ select nullif(auth.jwt() ->> 'sub', '')::uuid $$;
  create table cron.job (jobid bigserial, jobname text unique, schedule text, command text, active boolean default true);
  create function cron.schedule(n text, s text, c text) returns bigint language sql as
    $$ insert into cron.job (jobname, schedule, command) values (n, s, c) returning jobid $$;
  create publication supabase_realtime;
`);

for (const file of readdirSync(`${root}/migrations`).filter(f => f.endsWith('.sql')).sort()) {
  const sql = readFileSync(`${root}/migrations/${file}`, 'utf8').replace(/create extension if not exists pg_cron;/g, '');
  try { await db.exec(sql); } catch (error) { console.error(`MIGRACIÓN ${file}: ${error.message}`); process.exit(1); }
}

let failed = 0;
for (const file of tests) {
  let message = 'terminó sin RESULTS';
  try { await db.exec(readFileSync(`${root}/tests/${file}`, 'utf8')); } catch (error) {
    message = error.message;
    await db.exec('rollback; reset role;').catch(() => {});
  }
  const ok = /^RESULTS: [1-9]\d* PASS, 0 FAIL/.test(message);
  if (!ok) failed++;
  console.log(`${ok ? 'PASS' : 'FAIL'} ${file}: ${message}`);
}
process.exit(failed ? 1 : 0);
