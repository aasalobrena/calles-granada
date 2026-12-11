-- Foto de la placa de cada calle visitada.
-- Las fotos se guardan en Supabase Storage (bucket público "street-photos")
-- y la visita guarda la ruta del fichero dentro del bucket.
-- Se puede pegar tal cual en el SQL Editor de Supabase.

begin;

-- ------------------------------------------------------------
-- 1. Ruta de la foto en la visita
-- ------------------------------------------------------------

alter table public.visited_streets add column photo_path text;

-- La vista pública incluye la foto (columna nueva al final).
create or replace view public.visits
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
  s.lon,
  v.photo_path
from public.visited_streets v
join public.streets s on s.code = v.street_code;

-- ------------------------------------------------------------
-- 2. Bucket de fotos
-- ------------------------------------------------------------

-- Público: cualquiera puede ver una foto si conoce su URL (como el mapa).
-- Las fotos se comprimen en el navegador antes de subirlas (≈200-400 KB);
-- el límite de 5 MB es solo una red de seguridad.
insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values (
  'street-photos',
  'street-photos',
  true,
  5242880,
  array['image/jpeg', 'image/webp', 'image/png']
)
on conflict (id) do update
  set public = excluded.public,
      file_size_limit = excluded.file_size_limit,
      allowed_mime_types = excluded.allowed_mime_types;

-- Solo el administrador sube, cambia, lista o borra fotos.
-- (Borrar desde la API también necesita permiso de lectura.)
create policy "Fotos: lectura admin" on storage.objects
  for select to authenticated
  using (bucket_id = 'street-photos' and (select public.is_admin()));

create policy "Fotos: subida admin" on storage.objects
  for insert to authenticated
  with check (bucket_id = 'street-photos' and (select public.is_admin()));

create policy "Fotos: cambio admin" on storage.objects
  for update to authenticated
  using (bucket_id = 'street-photos' and (select public.is_admin()))
  with check (bucket_id = 'street-photos' and (select public.is_admin()));

create policy "Fotos: borrado admin" on storage.objects
  for delete to authenticated
  using (bucket_id = 'street-photos' and (select public.is_admin()));

commit;
