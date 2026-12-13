-- Auditoría del esquema: menos redundancia y pequeñas mejoras de rendimiento.
--
-- 1. Un barrio pertenece a un solo distrito: el barrio pasa a ser la clave
--    de `neighborhoods` y el callejero (`streets`) deja de guardar el
--    distrito (se obtiene siempre del barrio). La vista `visits` sigue
--    devolviendo las mismas columnas.
-- 2. Restricciones que antes solo garantizaba la web (barrio existente,
--    latitud y longitud juntas y en rango, textos no vacíos).
-- 3. Índices ajustados a las consultas reales de la web y del panel.
-- 4. Políticas RLS de escritura separadas de la de lectura, para que las
--    lecturas no evalúen dos políticas.
--
-- Se puede pegar tal cual en el SQL Editor de Supabase. Se ejecuta entero o
-- no se ejecuta nada: si algún dato no encaja, se cancela con un mensaje que
-- dice qué corregir y la base de datos queda como estaba.

begin;

-- ------------------------------------------------------------
-- 0. Comprobaciones previas (sin tocar nada todavía)
-- ------------------------------------------------------------

do $$
declare
  problems text;
begin
  -- Un mismo barrio no puede estar en dos distritos.
  select string_agg(
    format('%s (%s)', neighborhood, districts), '; ' order by neighborhood
  ) into problems
  from (
    select neighborhood, string_agg(district, ', ' order by district) as districts
    from public.neighborhoods
    group by neighborhood
    having count(*) > 1
  ) d;

  if problems is not null then
    raise exception 'Barrios que están en más de un distrito (deja solo uno en neighborhoods): %', problems;
  end if;

  -- Cada calle con barrio debe tenerlo en la lista de barrios, y con el
  -- mismo distrito que tenía guardado.
  select string_agg(
    format('%s: %s / %s', s.name, coalesce(s.district, '—'), s.neighborhood),
    '; ' order by s.name
  ) into problems
  from public.streets s
  where s.neighborhood is not null
    and not exists (
      select 1 from public.neighborhoods n
      where n.neighborhood = s.neighborhood
        and n.district is not distinct from coalesce(s.district, n.district)
    );

  if problems is not null then
    raise exception 'Calles cuyo distrito/barrio no coincide con la lista de barrios: %', problems;
  end if;

  -- Latitud y longitud van siempre juntas.
  select string_agg(name, ', ' order by name) into problems
  from public.streets
  where (lat is null) <> (lon is null);

  if problems is not null then
    raise exception 'Calles con solo latitud o solo longitud: %', problems;
  end if;
end;
$$;

-- ------------------------------------------------------------
-- 1. Barrios: un barrio, un distrito
-- ------------------------------------------------------------

alter table public.neighborhoods
  drop constraint neighborhoods_pkey,
  add constraint neighborhoods_pkey primary key (neighborhood),
  add constraint neighborhoods_neighborhood_check check (btrim(neighborhood) <> ''),
  add constraint neighborhoods_district_check check (btrim(district) <> '');

-- Lista de distritos y barrios ordenada (la carga el panel).
create index neighborhoods_district_idx
  on public.neighborhoods (district, neighborhood);

-- ------------------------------------------------------------
-- 2. Callejero: el distrito sale del barrio
-- ------------------------------------------------------------

-- La vista pública toma el distrito del barrio. Mismas columnas, mismo orden.
create or replace view public.visits
with (security_invoker = true)
as
select
  v.id,
  v.visited_on,
  v.street_code,
  s.name as street,
  n.district,
  s.neighborhood,
  s.lat,
  s.lon,
  v.photo_path
from public.visited_streets v
join public.streets s on s.code = v.street_code
left join public.neighborhoods n on n.neighborhood = s.neighborhood;

-- Las calles con distrito pero sin barrio (elección a medias en el panel)
-- pierden ese distrito: sin barrio no se muestran en el mapa.
alter table public.streets
  drop column district,
  alter column name set not null,
  -- Si se renombra un barrio, sus calles lo siguen; no se puede borrar un
  -- barrio que tenga calles.
  add constraint streets_neighborhood_fkey
    foreign key (neighborhood) references public.neighborhoods (neighborhood)
    on update cascade on delete restrict,
  add constraint streets_name_check check (btrim(name) <> ''),
  add constraint streets_lat_lon_check check (
    (lat is null and lon is null)
    or (
      lat is not null and lon is not null
      and lat between -90 and 90 and lon between -180 and 180
    )
  );

-- ------------------------------------------------------------
-- 3. Índices ajustados a las consultas
-- ------------------------------------------------------------

-- Panel: calles vigentes ordenadas por nombre y código.
drop index if exists public.streets_name_idx;
create index streets_active_name_idx
  on public.streets (name, code) where removed_at is null;

-- Panel: calles vigentes pendientes de geolocalizar, por código.
drop index if exists public.streets_pending_idx;
create index streets_pending_idx
  on public.streets (code) where geocoded_at is null and removed_at is null;

-- Clave ajena: acelera el ON UPDATE CASCADE y el filtro por barrio.
create index streets_neighborhood_idx on public.streets (neighborhood);

-- Web y panel: visitas de más reciente a más antigua (fecha y luego id).
drop index if exists public.visited_streets_visited_on_idx;
create index visited_streets_visited_on_idx
  on public.visited_streets (visited_on desc, id desc);

-- ------------------------------------------------------------
-- 4. RLS: escritura separada de la lectura
-- ------------------------------------------------------------

-- Antes "Escritura admin" era FOR ALL, así que cada SELECT evaluaba dos
-- políticas. Ahora la lectura solo evalúa "Lectura pública" y la escritura
-- solo la de admin. Los permisos efectivos son los mismos.
do $$
declare
  t text;
begin
  foreach t in array array['visited_streets', 'neighborhoods', 'streets'] loop
    execute format('drop policy "Escritura admin" on public.%I', t);
    execute format(
      'create policy "Alta admin" on public.%I for insert to authenticated
         with check ((select public.is_admin()))', t);
    execute format(
      'create policy "Cambio admin" on public.%I for update to authenticated
         using ((select public.is_admin())) with check ((select public.is_admin()))', t);
    execute format(
      'create policy "Borrado admin" on public.%I for delete to authenticated
         using ((select public.is_admin()))', t);
  end loop;
end;
$$;

-- Estadísticas al día para el planificador tras los cambios.
analyze public.neighborhoods;
analyze public.streets;
analyze public.visited_streets;

commit;
