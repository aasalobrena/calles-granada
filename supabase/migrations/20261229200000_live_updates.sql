-- Actualización en directo de la web pública.
--
-- La tabla `web_updates` tiene una sola fila con la fecha del último cambio
-- que afecta a la web (visitas, fotos, barrios o datos de una calle ya
-- visitada). La web escucha esa fila con Supabase Realtime y, cuando cambia,
-- vuelve a pedir las visitas. Así no se publican las miles de actualizaciones
-- del callejero (geolocalización, sincronización) que no se ven en el mapa.
--
-- Se puede pegar tal cual en el SQL Editor de Supabase.

begin;

create table public.web_updates (
  id boolean primary key default true check (id),
  updated_at timestamptz not null default now()
);

insert into public.web_updates default values;

-- Lectura pública; solo escriben los triggers de abajo.
alter table public.web_updates enable row level security;

create policy "Lectura pública" on public.web_updates
  for select to anon, authenticated using (true);

revoke all on public.web_updates from anon, authenticated;
grant select on public.web_updates to anon, authenticated;

-- now() es fijo dentro de una transacción: aunque cambien muchas filas a la
-- vez, solo se envía un aviso.
create function public.touch_web_updates()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  update public.web_updates
  set updated_at = now()
  where id and updated_at is distinct from now();
  return null;
end;
$$;

-- Igual, pero solo si la calle modificada está visitada.
create function public.touch_web_updates_street()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  update public.web_updates
  set updated_at = now()
  where id and updated_at is distinct from now()
    and exists (
      select 1 from public.visited_streets v where v.street_code = new.code
    );
  return null;
end;
$$;

revoke execute on function public.touch_web_updates() from public, anon, authenticated;
revoke execute on function public.touch_web_updates_street() from public, anon, authenticated;

create trigger visited_streets_web_updates
  after insert or update or delete on public.visited_streets
  for each statement execute function public.touch_web_updates();

create trigger neighborhoods_web_updates
  after insert or update or delete on public.neighborhoods
  for each statement execute function public.touch_web_updates();

create trigger streets_web_updates
  after update on public.streets
  for each row
  when (
    (old.name, old.neighborhood, old.lat, old.lon)
    is distinct from (new.name, new.neighborhood, new.lat, new.lon)
  )
  execute function public.touch_web_updates_street();

-- Realtime avisa a los navegadores de los cambios de esta tabla.
alter publication supabase_realtime add table public.web_updates;

commit;
