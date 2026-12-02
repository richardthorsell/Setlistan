-- RLS-regressionstest för Setlistan: användare A får aldrig läsa eller ändra användare B:s data,
-- utloggade når ingenting, vanliga användare når inga adminfunktioner, och registreringen är stängd.
-- Kontrollerna görs direkt i databasen (som rollen authenticated/anon med en påhittad inloggning), inte via appen.
--
-- Körs mot en databas där alla migreringar är körda, ALDRIG mot produktion:
--   psql "$DATABASE_URL" -v ON_ERROR_STOP=1 -f supabase/tests/rls_anvandare.sql
-- Allt sker i en transaktion som rullas tillbaka. Misslyckas en kontroll avbryts skriptet med
-- "RLS-TEST MISSLYCKADES: …".
begin;

create function pg_temp.login(uid uuid) returns void language plpgsql as $$
begin
  perform set_config('request.jwt.claims', json_build_object('sub', uid, 'role', 'authenticated', 'aal', 'aal1')::text, true);
  perform set_config('request.jwt.claim.sub', uid::text, true);
  execute 'set local role authenticated';
end $$;

create function pg_temp.login_anon() returns void language plpgsql as $$
begin
  perform set_config('request.jwt.claims', json_build_object('role', 'anon')::text, true);
  perform set_config('request.jwt.claim.sub', '', true);
  execute 'set local role anon';
end $$;

create function pg_temp.logout() returns void language plpgsql as $$
begin
  execute 'reset role';
end $$;

create temp table t (namn text primary key, id uuid not null) on commit drop;
insert into t values ('UA', gen_random_uuid()), ('UB', gen_random_uuid());
grant select on t to authenticated, anon;
create function pg_temp.id(n text) returns uuid language sql as $$ select id from t where namn = n $$;

-- Antal rader som syns för användaren (uid null = utloggad).
create function pg_temp.antal(uid uuid, sql text) returns bigint language plpgsql as $$
declare n bigint;
begin
  if uid is null then perform pg_temp.login_anon(); else perform pg_temp.login(uid); end if;
  begin
    execute sql into n;
  exception when insufficient_privilege then
    perform pg_temp.logout();
    return 0; -- ingen läsrätt alls är också "ser inga rader"
  end;
  perform pg_temp.logout();
  return n;
end $$;

-- Sant om skrivningen/anropet stoppas (fel) eller inte påverkar någon rad.
create function pg_temp.stoppas(uid uuid, sql text) returns boolean language plpgsql as $$
declare n bigint;
begin
  if uid is null then perform pg_temp.login_anon(); else perform pg_temp.login(uid); end if;
  begin
    execute sql;
    get diagnostics n = row_count;
  exception when others then
    perform pg_temp.logout();
    return true;
  end;
  perform pg_temp.logout();
  return n = 0;
end $$;

-- Värdet av ett sant/falskt-uttryck som den inloggade användaren.
create function pg_temp.sant(uid uuid, sql text) returns boolean language plpgsql as $$
declare b boolean;
begin
  perform pg_temp.login(uid);
  execute sql into b;
  perform pg_temp.logout();
  return b;
end $$;

create function pg_temp.krav(ok boolean, vad text) returns void language plpgsql as $$
begin
  if not coalesce(ok, false) then
    raise exception 'RLS-TEST MISSLYCKADES: %', vad;
  end if;
  raise notice 'ok: %', vad;
end $$;

-- 0. Registreringen är stängd: ett okänt e-postkonto kan inte skapas --------------

do $$
declare stoppad boolean := false;
begin
  begin
    insert into auth.users (id, email) values (gen_random_uuid(), 'ej-inbjuden@rls-test.invalid');
  exception when others then
    stoppad := sqlerrm like '%not_invited%';
  end;
  perform pg_temp.krav(stoppad, 'Ett konto som inte är inbjudet kan inte skapas');
end $$;

-- Testdata: testanvändarna bjuds in via väntelistan, precis som riktiga användare (spärren rörs inte) ---

insert into public.waitlist (name, email, invited_at)
  select namn, lower(namn) || '-' || id || '@rls-test.invalid', now() from t;
insert into auth.users (id, email) select id, lower(namn) || '-' || id || '@rls-test.invalid' from t;

do $$
declare
  u text; uid uuid; kort bigint;
begin
  insert into public.sets (id, name, created_by) values ('rls-test', 'RLS-test', null);
  insert into public.sections (set_id, code, name) values ('rls-test', 'A', 'Sektion');
  insert into public.cards (set_id, section_id, no, name)
    select 'rls-test', id, 1, 'Kort 1' from public.sections where set_id = 'rls-test' returning id into kort;
  foreach u in array array['UA', 'UB'] loop
    uid := pg_temp.id(u);
    insert into public.owned (user_id, card_id, set_id) values (uid, kort, 'rls-test');
    insert into public.favorites (user_id, set_id) values (uid, 'rls-test');
    insert into public.wishlist (user_id, card_id, set_id, note) values (uid, kort, 'rls-test', 'Hemlig anteckning ' || u);
    insert into public.user_state (user_id, onboarded_at) values (uid, now());
    insert into public.shared_lists (user_id, set_id, kind) values (uid, 'rls-test', 'missing');
  end loop;
end $$;

-- 1. Läsning mellan användare: noll rader, men egna rader syns (så att testet inte är tomt) ---

do $$
declare tab text;
begin
  foreach tab in array array['owned', 'favorites', 'wishlist', 'user_state', 'shared_lists'] loop
    perform pg_temp.krav(
      pg_temp.antal(pg_temp.id('UA'), format('select count(*) from public.%I where user_id = %L', tab, pg_temp.id('UB'))) = 0,
      format('UA ser inga rader från UB i %s', tab));
    perform pg_temp.krav(
      pg_temp.antal(pg_temp.id('UA'), format('select count(*) from public.%I where user_id = %L', tab, pg_temp.id('UA'))) = 1,
      format('UA ser sin egen rad i %s', tab));
    perform pg_temp.krav(
      pg_temp.antal(null, format('select count(*) from public.%I', tab)) = 0,
      format('Utloggade ser inga rader i %s', tab));
  end loop;
end $$;

-- 2. Skrivning mot en annan användare stoppas -----------------------------------------

select pg_temp.krav(pg_temp.stoppas(pg_temp.id('UA'),
  format('update public.wishlist set note = ''hack'' where user_id = %L', pg_temp.id('UB'))),
  'UA kan inte ändra UB:s önskelista');
select pg_temp.krav(pg_temp.stoppas(pg_temp.id('UA'),
  format('delete from public.owned where user_id = %L', pg_temp.id('UB'))),
  'UA kan inte radera UB:s samling');
select pg_temp.krav(pg_temp.stoppas(pg_temp.id('UA'),
  format('insert into public.owned (user_id, card_id, set_id) select %L, id, set_id from public.cards limit 1', pg_temp.id('UB'))),
  'UA kan inte lägga kort i UB:s samling');
select pg_temp.krav(pg_temp.stoppas(pg_temp.id('UA'),
  format('update public.user_state set onboarded_at = null where user_id = %L', pg_temp.id('UB'))),
  'UA kan inte ändra UB:s inställningar');
select pg_temp.krav(pg_temp.stoppas(pg_temp.id('UA'),
  format('update public.owned set user_id = %L where user_id = %L', pg_temp.id('UB'), pg_temp.id('UA'))),
  'UA kan inte flytta sina kort till UB');
select pg_temp.krav(pg_temp.stoppas(null, 'insert into public.favorites (user_id, set_id) values (gen_random_uuid(), ''rls-test'')'),
  'Utloggade kan inte skriva i favoriter');
select pg_temp.krav(
  (select count(*) from public.wishlist where user_id = pg_temp.id('UB') and note = 'Hemlig anteckning UB') = 1,
  'UB:s data är oförändrad');

-- 3. Vanliga användare når inga adminfunktioner ------------------------------------------

select pg_temp.krav(pg_temp.stoppas(pg_temp.id('UA'), 'select public.admin_overview()'), 'En vanlig användare kan inte köra admin_overview');
select pg_temp.krav(pg_temp.stoppas(pg_temp.id('UA'), 'select public.admin_accounts()'), 'En vanlig användare kan inte köra admin_accounts');
select pg_temp.krav(pg_temp.stoppas(pg_temp.id('UA'), 'select public.admin_usage()'), 'En vanlig användare kan inte köra admin_usage');
select pg_temp.krav(pg_temp.sant(pg_temp.id('UA'), 'select public.is_admin()') is false, 'En vanlig användare är inte admin');
select pg_temp.krav(pg_temp.stoppas(pg_temp.id('UA'),
  format('insert into public.admins (email, role) values (%L, ''superuser'')', 'ua@rls-test.invalid')),
  'En vanlig användare kan inte göra sig själv till admin');

-- 4. Utloggade (anon): bara de tre avsedda funktionerna ----------------------------------

select pg_temp.krav(
  not exists (
    select 1 from pg_proc p join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'public' and p.prokind = 'f' and p.prosecdef
      and has_function_privilege('anon', p.oid, 'execute')
      and p.proname not in ('public_stats', 'shared_list', 'waitlist_join')
  ),
  'Utloggade kan bara köra public_stats, shared_list och waitlist_join');

-- 5. Strukturkontroller som fångar framtida misstag ----------------------------------------

select pg_temp.krav(
  not exists (select 1 from pg_class c join pg_namespace n on n.oid = c.relnamespace
              where n.nspname = 'public' and c.relkind = 'r' and not c.relrowsecurity),
  'Alla tabeller i public har RLS påslaget');

select pg_temp.krav(
  not exists (
    select 1 from pg_proc p join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'public' and p.prosecdef
      and not exists (select 1 from unnest(coalesce(p.proconfig, '{}')) c where c like 'search_path=%')
  ),
  'Alla SECURITY DEFINER-funktioner har fast search_path');

select pg_temp.krav(
  not exists (
    select 1 from pg_policy pol join pg_class c on c.oid = pol.polrelid join pg_namespace n on n.oid = c.relnamespace
    where n.nspname = 'public' and pol.polcmd in ('a', 'w', 'd', '*')
      and (pg_get_expr(pol.polqual, pol.polrelid) = 'true' or (pol.polcmd = 'a' and pg_get_expr(pol.polwithcheck, pol.polrelid) = 'true'))
  ),
  'Ingen skrivpolicy är öppen för alla (using true)');

select pg_temp.krav(
  not exists (
    select 1 from pg_policy pol join pg_class c on c.oid = pol.polrelid join pg_namespace n on n.oid = c.relnamespace
    where n.nspname = 'public'
      and (0 = any(pol.polroles) or exists (select 1 from pg_roles r where r.oid = any(pol.polroles) and r.rolname = 'anon'))
      and c.relname <> 'favorite_players' -- bunden till auth.uid(), alltså inget för utloggade
  ),
  'Inga policyer gäller utloggade (utom favorite_players, som kräver inloggad användare)');

\echo 'RLS-TEST: ALLA KONTROLLER GICK IGENOM'
rollback;
