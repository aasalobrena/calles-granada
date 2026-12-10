-- Calle elegida al azar pendiente de visitar.
-- Se guarda en la base de datos para no perderla al cerrar la web y poder
-- visitarla otro día (desde cualquier dispositivo).
-- Se puede pegar tal cual en el SQL Editor de Supabase.

create table public.selected_street (
  -- Una sola fila: siempre true.
  id boolean primary key default true check (id),
  -- Si la calle desaparece del callejero, se pierde la selección.
  street_code text not null references public.streets (code) on delete cascade,
  selected_at timestamptz not null default now()
);

alter table public.selected_street enable row level security;

-- Solo el administrador la lee o la cambia (no es pública).
create policy "Solo admin" on public.selected_street
  for all to authenticated
  using ((select public.is_admin())) with check ((select public.is_admin()));

-- Elige una calle no visitada al azar y la guarda como seleccionada.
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
  where not exists (
    select 1 from public.visited_streets v where v.street = s.name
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
    'lat', picked.lat,
    'lon', picked.lon,
    'selected_at', now()
  );
end;
$$;

-- Al marcar como visitada la calle seleccionada, se quita la selección.
create or replace function public.clear_selected_street()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  delete from public.selected_street sel
  using public.streets s
  where s.code = sel.street_code and s.name = new.street;
  return new;
end;
$$;

create trigger visited_streets_clear_selected
  after insert on public.visited_streets
  for each row execute function public.clear_selected_street();

-- Sustituida por pick_random_street().
drop function public.random_unvisited_street();

revoke execute on function public.pick_random_street() from public, anon;
grant execute on function public.pick_random_street() to authenticated;
revoke execute on function public.clear_selected_street() from public, anon, authenticated;
