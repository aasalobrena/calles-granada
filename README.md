# Calles de Granada

Mapa de las calles de Granada visitadas. Web estática (GitHub Pages) con
los datos en [Supabase](https://supabase.com) (Postgres + login).

- `index.html`: mapa público, solo lectura.
- `admin.html`: panel privado (calle aleatoria, marcar visita, actualizar
  callejero).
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
7. **Cargar el callejero**: entra en `admin.html`, inicia sesión con el
   enlace que te llega por email y pulsa **Actualizar desde granada.org**.

## Callejero: ubicación

«Actualizar desde granada.org» sincroniza por el código oficial de cada calle:
solo las calles nuevas o renombradas quedan pendientes de geolocalizar; las
demás conservan su ubicación, y las ya visitadas heredan la de la visita.
Después el panel geolocaliza las pendientes con Photon (≈1 por segundo). Si se
cierra la página a mitad, sigue sola la próxima vez que se abra el panel.

Al elegir una calle (aleatoria o escrita) se coloca en el mapa con su ubicación
guardada; la posición se puede corregir antes de guardar la visita.

El distrito y el barrio se guardan en la calle (tabla `streets`), no en la
visita: al asignarlos en el panel se guardan al momento y vuelven a aparecer
cada vez que se elige esa calle. La web pública los lee con la vista `visits`
(visitas + distrito y barrio de su calle).

La calle elegida al azar se guarda en la base de datos (`selected_street`,
solo visible para el admin), así que se puede elegir un día y visitarla otro,
desde cualquier dispositivo. Se borra al marcarla como visitada o al elegir
otra.

## Seguridad

- Cualquiera puede **leer** calles visitadas, barrios y callejero.
- Solo los usuarios de la tabla `admins` pueden **escribir** o usar las
  funciones de administración (comprobado en la base de datos con RLS y en
  `is_admin()`, no solo en la web).
- Con el registro desactivado nadie más puede crear cuenta; y aunque la
  tuviera, no estaría en `admins`.
