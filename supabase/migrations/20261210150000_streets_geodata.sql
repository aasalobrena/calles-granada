-- Callejero con código oficial y ubicación por calle.
-- Se puede pegar tal cual en el SQL Editor de Supabase.

-- El callejero se identifica ahora por el código de granada.org, que no
-- cambia aunque la calle se renombre. Se vacía: el próximo "Actualizar
-- desde granada.org" lo vuelve a cargar con códigos.
delete from public.streets where true;

alter table public.streets drop constraint streets_pkey;

alter table public.streets
  add column code text primary key,
  add column lat double precision,
  add column lon double precision,
  -- null = pendiente de geolocalizar (calle nueva o renombrada).
  add column geocoded_at timestamptz;

create index streets_name_idx on public.streets (name);
create index streets_pending_idx on public.streets (code) where geocoded_at is null;

drop function public.replace_streets(text[]);

-- Sincroniza el callejero con la lista de granada.org:
--   * calles nuevas      -> se insertan pendientes de geolocalizar
--   * calles renombradas -> se actualiza el nombre y vuelven a pendientes
--   * calles sin cambios -> se conservan sus datos
--   * calles que ya no están -> se borran
-- Las calles nuevas que ya estén visitadas heredan la ubicación de la visita.
create or replace function public.sync_streets(items jsonb)
returns jsonb
language plpgsql
set search_path = ''
as $$
declare
  total integer;
  added integer;
  renamed integer;
  removed integer;
  pending integer;
begin
  if not public.is_admin() then
    raise exception 'No autorizado' using errcode = '42501';
  end if;

  create temporary table incoming on commit drop as
  select distinct on (trim(s ->> 'code'))
    trim(s ->> 'code') as code,
    trim(s ->> 'name') as name
  from jsonb_array_elements(items) as s
  where coalesce(trim(s ->> 'code'), '') <> ''
    and coalesce(trim(s ->> 'name'), '') <> '';

  select count(*) into total from incoming;
  if total = 0 then
    raise exception 'Lista de calles vacía';
  end if;

  delete from public.streets s
  where not exists (select 1 from incoming i where i.code = s.code);
  get diagnostics removed = row_count;

  update public.streets s
  set name = i.name,
      lat = null,
      lon = null,
      geocoded_at = null
  from incoming i
  where i.code = s.code and i.name <> s.name;
  get diagnostics renamed = row_count;

  insert into public.streets (code, name)
  select i.code, i.name
  from incoming i
  where not exists (select 1 from public.streets s where s.code = i.code);
  get diagnostics added = row_count;

  -- Reutilizar lo que ya sabemos de las calles visitadas.
  update public.streets s
  set lat = v.lat,
      lon = v.lon,
      geocoded_at = now()
  from public.visited_streets v
  where s.geocoded_at is null
    and v.street = s.name
    and v.lat is not null;

  select count(*) into pending from public.streets where geocoded_at is null;

  return jsonb_build_object(
    'total', total,
    'added', added,
    'renamed', renamed,
    'removed', removed,
    'pending', pending
  );
end;
$$;

revoke execute on function public.sync_streets(jsonb) from public, anon;
grant execute on function public.sync_streets(jsonb) to authenticated;
