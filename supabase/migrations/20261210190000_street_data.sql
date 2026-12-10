-- Los datos de cada calle (distrito, barrio y ubicación) pasan a guardarse
-- solo en el callejero (streets). Las visitas solo guardan la fecha y el
-- código de la calle.
--
-- Además, si granada.org quita del callejero una calle ya visitada, ya no se
-- borra: se marca como retirada (removed_at) y la visita sigue igual.
--
-- Se puede pegar tal cual en el SQL Editor de Supabase. Se ejecuta entero o
-- no se ejecuta nada.

begin;

-- ------------------------------------------------------------
-- 1. Enlazar cada visita con su calle por código
-- ------------------------------------------------------------

alter table public.visited_streets add column street_code text;

-- Si hay varias calles con el mismo nombre, se toma la de menor código.
update public.visited_streets v
set street_code = (
  select min(s.code) from public.streets s where s.name = v.street
);

-- Ninguna visita puede quedarse sin calle (perdería sus datos). Si falla,
-- la lista indica qué calles visitadas no coinciden con el callejero.
do $$
declare
  missing text;
begin
  select string_agg(street, ', ' order by street) into missing
  from public.visited_streets
  where street_code is null;

  if missing is not null then
    raise exception 'Calles visitadas que no están en el callejero: %', missing;
  end if;
end;
$$;

-- ------------------------------------------------------------
-- 2. Distrito, barrio y estado en el callejero
-- ------------------------------------------------------------

alter table public.streets
  add column district text,
  add column neighborhood text,
  -- null = sigue en el callejero de granada.org.
  add column removed_at timestamptz;

-- La ubicación de la visita (ajustada a mano) gana a la geolocalizada.
update public.streets s
set district = v.district,
    neighborhood = v.neighborhood,
    lat = coalesce(v.lat, s.lat),
    lon = case when v.lat is null then s.lon else v.lon end,
    geocoded_at = coalesce(s.geocoded_at, now())
from public.visited_streets v
where v.street_code = s.code;

-- ------------------------------------------------------------
-- 3. Las visitas solo guardan fecha y calle
-- ------------------------------------------------------------

alter table public.visited_streets
  alter column street_code set not null,
  add constraint visited_streets_street_code_key unique (street_code),
  -- Una calle visitada no se puede borrar del callejero.
  add constraint visited_streets_street_code_fkey
    foreign key (street_code) references public.streets (code)
    on update cascade on delete restrict,
  drop column street,
  drop column district,
  drop column neighborhood,
  drop column lat,
  drop column lon;

-- Vista pública: cada visita con los datos de su calle.
create view public.visits
with (security_invoker = true)
as
select
  v.id,
  v.visited_on,
  v.street_code,
  s.name as street,
  s.district,
  s.neighborhood,
  s.lat,
  s.lon
from public.visited_streets v
join public.streets s on s.code = v.street_code;

grant select on public.visits to anon, authenticated;

-- ------------------------------------------------------------
-- 4. Sincronización del callejero sin perder calles visitadas
-- ------------------------------------------------------------

--   * calles nuevas      -> se insertan pendientes de geolocalizar
--   * calles renombradas -> se actualiza el nombre; si no están visitadas,
--                           vuelven a pendientes de geolocalizar
--   * calles que vuelven -> dejan de estar retiradas
--   * calles que ya no están -> se borran, salvo las visitadas, que se
--                               marcan como retiradas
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
  retired integer;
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

  -- Las calles que desaparecen: se borran si no están visitadas...
  delete from public.streets s
  where not exists (select 1 from incoming i where i.code = s.code)
    and not exists (
      select 1 from public.visited_streets v where v.street_code = s.code
    );
  get diagnostics removed = row_count;

  -- ...y si lo están, se marcan como retiradas.
  update public.streets s
  set removed_at = now()
  where s.removed_at is null
    and not exists (select 1 from incoming i where i.code = s.code);
  get diagnostics retired = row_count;

  update public.streets s
  set removed_at = null
  from incoming i
  where i.code = s.code and s.removed_at is not null;

  update public.streets s
  set name = i.name,
      lat = case when i.visited then s.lat end,
      lon = case when i.visited then s.lon end,
      geocoded_at = case when i.visited then s.geocoded_at end
  from (
    select n.code, n.name, exists (
      select 1 from public.visited_streets v where v.street_code = n.code
    ) as visited
    from incoming n
  ) i
  where i.code = s.code and i.name <> s.name;
  get diagnostics renamed = row_count;

  insert into public.streets (code, name)
  select i.code, i.name
  from incoming i
  where not exists (select 1 from public.streets s where s.code = i.code);
  get diagnostics added = row_count;

  select count(*) into pending
  from public.streets
  where geocoded_at is null and removed_at is null;

  return jsonb_build_object(
    'total', total,
    'added', added,
    'renamed', renamed,
    'removed', removed,
    'retired', retired,
    'pending', pending
  );
end;
$$;

-- ------------------------------------------------------------
-- 5. Calle aleatoria: solo calles vigentes y no visitadas
-- ------------------------------------------------------------

create or replace function public.pick_random_street()
returns jsonb
language plpgsql
volatile
set search_path = ''
as $$
declare
  picked public.streets;
begin
  if not public.is_admin() then
    raise exception 'No autorizado' using errcode = '42501';
  end if;

  select s.* into picked
  from public.streets s
  where s.removed_at is null
    and not exists (
      select 1 from public.visited_streets v where v.street_code = s.code
    )
  order by random()
  limit 1;

  if picked.code is null then
    return null;
  end if;

  insert into public.selected_street (id, street_code, selected_at)
  values (true, picked.code, now())
  on conflict (id) do update
    set street_code = excluded.street_code,
        selected_at = excluded.selected_at;

  return jsonb_build_object(
    'code', picked.code,
    'name', picked.name,
    'selected_at', now()
  );
end;
$$;

create or replace function public.clear_selected_street()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  delete from public.selected_street where street_code = new.street_code;
  return new;
end;
$$;

commit;
