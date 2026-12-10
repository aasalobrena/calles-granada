# Calles de Granada

Mapa de las calles de Granada visitadas. Web estática (GitHub Pages) con
los datos en [Supabase](https://supabase.com) (Postgres + login).

- `index.html`: mapa público, solo lectura.
- `admin.html`: panel privado (calle aleatoria, marcar visita con
  geolocalización, actualizar callejero, importar del spreadsheet antiguo).
- `config.js`: URL y clave pública de Supabase.
- `supabase/migrations/`: esquema de la base de datos y permisos (RLS).
- `supabase/functions/refresh-streets/`: descarga el callejero de granada.org.

## Puesta en marcha (una sola vez)

1. **Crear el proyecto** en supabase.com (plan gratuito).
2. **Base de datos**: en *SQL Editor*, pega y ejecuta en orden los ficheros
   de `supabase/migrations/` (cada vez que se añada uno nuevo, ejecuta solo
   ese).
3. **Edge Function**: en *Edge Functions → Deploy a new function → Via editor*,
   créala con el nombre `refresh-streets` y pega
   `supabase/functions/refresh-streets/index.ts`
   (o con la CLI: `supabase functions deploy refresh-streets`).
4. **Login**:
   - *Authentication → Sign In / Providers*: desactiva **Allow new users to sign up**.
   - *Authentication → Users → Add user → Create new user*: crea tu usuario con tu email.
   - *Authentication → URL Configuration*: pon como *Site URL* la URL de la
     web y añade `https://<tu-web>/admin.html` en *Redirect URLs*.
5. **Darte permisos de admin** (SQL Editor):
   ```sql
   insert into public.admins (user_id)
   select id from auth.users where email = 'tu@email.com';
   ```
6. **Configurar la web**: rellena `config.js` con la *Project URL* y la
   *publishable key* (o *anon key*) de *Project Settings → API Keys*.
   Son públicas; lo que protege los datos son las políticas RLS.
7. **Migrar los datos**: entra en `admin.html`, inicia sesión con el enlace
   que te llega por email y pulsa **Importar** (copia "Calles visitadas" y
   distritos/barrios del spreadsheet) y después
   **Actualizar desde granada.org** (carga el callejero completo).

Tras comprobar que todo está bien, el spreadsheet y el Apps Script ya no hacen
falta (la sección de importación de `admin.html` se puede borrar).

## Callejero: ubicación

«Actualizar desde granada.org» sincroniza por el código oficial de cada calle:
solo las calles nuevas o renombradas quedan pendientes de geolocalizar; las
demás conservan su ubicación, y las ya visitadas heredan la de la visita.
Después el panel geolocaliza las pendientes con Photon (≈1 por segundo). Se
puede parar y seguir más tarde con «Completar ubicaciones».

Al elegir una calle (aleatoria o escrita) se coloca en el mapa; la posición se
puede corregir antes de guardar la visita.

## Seguridad

- Cualquiera puede **leer** calles visitadas, barrios y callejero.
- Solo los usuarios de la tabla `admins` pueden **escribir** o usar las
  funciones de administración (comprobado en la base de datos con RLS y en
  `is_admin()`, no solo en la web).
- Con el registro desactivado nadie más puede crear cuenta; y aunque la
  tuviera, no estaría en `admins`.
