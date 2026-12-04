-- Own page-view counter (no cookies, no personal data) so the Hub can show page views.
-- Only a count per day and page. Never who looked, no IP address, no query parameters.
-- Written only by the server (service role) through the function below. No policy = no ordinary user can read or write it.

create table if not exists public.page_views (
  day   date    not null,
  path  text    not null check (char_length(path) <= 120),
  views integer not null default 0,
  primary key (day, path)
);

alter table public.page_views enable row level security;
revoke all on public.page_views from anon, authenticated;

-- Adds one view to a page. More than 200 different pages per day are merged into "/annat", so nobody can fill
-- the table by sending made-up addresses.
create or replace function public.track_page_view(p_path text)
returns void language plpgsql security definer set search_path = '' as $$
declare
  d date := (now() at time zone 'Europe/Stockholm')::date;
  target text := left(p_path, 120);
begin
  if not exists (select 1 from public.page_views where day = d and path = target)
     and (select count(*) from public.page_views where day = d) >= 200 then
    target := '/annat';
  end if;
  insert into public.page_views as pv (day, path, views) values (d, target, 1)
  on conflict (day, path) do update set views = pv.views + 1;
end $$;

revoke all on function public.track_page_view(text) from public, anon, authenticated;
grant execute on function public.track_page_view(text) to service_role;

notify pgrst, 'reload schema';
