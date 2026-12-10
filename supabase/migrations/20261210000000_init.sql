-- Esquema de Calles de Granada (sustituye a Google Sheets).
-- Se puede pegar tal cual en el SQL Editor de Supabase.

-- ------------------------------------------------------------
-- Tablas
-- ------------------------------------------------------------

-- Usuarios con permiso de administración (solo Álvaro).
create table public.admins (
  user_id uuid primary key references auth.users (id) on delete cascade
);

-- Callejero oficial (antes hoja "Calles"), se refresca desde granada.org.
create table public.streets (
  name text primary key
);

-- Distritos y barrios (antes la hoja con gid 252475818).
create table public.neighborhoods (
  district text not null,
  neighborhood text not null,
  primary key (district, neighborhood)
);

-- Calles visitadas (antes hoja "Calles visitadas").
create table public.visited_streets (
  id bigint generated always as identity primary key,
  visited_on date not null default current_date,
  street text not null unique,
  district text not null,
  neighborhood text not null,
  lat double precision,
  lon double precision,
  created_at timestamptz not null default now()
);

create index visited_streets_visited_on_idx
  on public.visited_streets (visited_on desc);

-- ------------------------------------------------------------
-- Permisos
-- ------------------------------------------------------------

create or replace function public.is_admin()
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select exists (
    select 1 from public.admins where user_id = (select auth.uid())
  );
$$;

alter table public.admins enable row level security;
alter table public.streets enable row level security;
alter table public.neighborhoods enable row level security;
alter table public.visited_streets enable row level security;

-- admins: nadie lo lee ni lo modifica desde la API (se gestiona en el SQL Editor).

-- Lectura pública de lo que ya mostraba la web.
create policy "Lectura pública" on public.visited_streets
  for select to anon, authenticated using (true);
create policy "Lectura pública" on public.neighborhoods
  for select to anon, authenticated using (true);
create policy "Lectura pública" on public.streets
  for select to anon, authenticated using (true);

-- Escritura solo para administradores.
create policy "Escritura admin" on public.visited_streets
  for all to authenticated
  using ((select public.is_admin())) with check ((select public.is_admin()));
create policy "Escritura admin" on public.neighborhoods
  for all to authenticated
  using ((select public.is_admin())) with check ((select public.is_admin()));
create policy "Escritura admin" on public.streets
  for all to authenticated
  using ((select public.is_admin())) with check ((select public.is_admin()));

-- ------------------------------------------------------------
-- Funciones de administración
-- ------------------------------------------------------------

-- Calle aleatoria no visitada (antes la casilla de la fila 6).
create or replace function public.random_unvisited_street()
returns text
language plpgsql
stable
set search_path = ''
as $$
begin
  if not public.is_admin() then
    raise exception 'No autorizado' using errcode = '42501';
  end if;

  return (
    select s.name
    from public.streets s
    where not exists (
      select 1 from public.visited_streets v where v.street = s.name
    )
    order by random()
    limit 1
  );
end;
$$;

-- Sustituye el callejero completo en una sola transacción
-- (antes la casilla de la fila 8; la llama la Edge Function refresh-streets).
create or replace function public.replace_streets(names text[])
returns integer
language plpgsql
set search_path = ''
as $$
declare
  inserted integer;
begin
  if not public.is_admin() then
    raise exception 'No autorizado' using errcode = '42501';
  end if;

  if coalesce(array_length(names, 1), 0) = 0 then
    raise exception 'Lista de calles vacía';
  end if;

  delete from public.streets where true;

  insert into public.streets (name)
  select distinct trim(n) from unnest(names) as n where trim(n) <> '';

  get diagnostics inserted = row_count;
  return inserted;
end;
$$;

revoke execute on function public.random_unvisited_street() from public, anon;
revoke execute on function public.replace_streets(text[]) from public, anon;
grant execute on function public.random_unvisited_street() to authenticated;
grant execute on function public.replace_streets(text[]) to authenticated;
