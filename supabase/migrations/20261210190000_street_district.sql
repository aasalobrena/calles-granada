-- Distrito y barrio pasan a guardarse solo en el callejero (streets), no en
-- cada visita. Así, al asignárselos a una calle, se recuperan al volver a
-- elegirla aunque todavía no se haya visitado.
-- Se puede pegar tal cual en el SQL Editor de Supabase. Se ejecuta entero o
-- no se ejecuta nada.

begin;

-- 1. Comprobar que ninguna visita se queda sin calle en el callejero (si no,
--    se perderían su distrito y barrio). Si falla, la lista indica qué calles
--    visitadas hay que renombrar para que coincidan con el callejero.
do $$
declare
  missing text;
begin
  select string_agg(v.street, ', ' order by v.street) into missing
  from public.visited_streets v
  where not exists (select 1 from public.streets s where s.name = v.street);

  if missing is not null then
    raise exception 'Calles visitadas que no están en el callejero: %', missing;
  end if;
end;
$$;

-- 2. Nuevas columnas en el callejero.
alter table public.streets
  add column district text,
  add column neighborhood text;

-- 3. Copiar distrito y barrio de las visitas (por nombre de calle).
update public.streets s
set district = v.district,
    neighborhood = v.neighborhood
from public.visited_streets v
where v.street = s.name;

-- 4. Quitarlos de las visitas.
alter table public.visited_streets
  drop column district,
  drop column neighborhood;

-- 5. Vista pública: visitas con el distrito y barrio de su calle.
create view public.visits
with (security_invoker = true)
as
select
  v.id,
  v.visited_on,
  v.street,
  s.district,
  s.neighborhood,
  v.lat,
  v.lon
from public.visited_streets v
left join lateral (
  select st.district, st.neighborhood
  from public.streets st
  where st.name = v.street
  order by st.district is null, st.code
  limit 1
) s on true;

grant select on public.visits to anon, authenticated;

commit;
