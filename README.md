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

## Callejero y visitas

Todos los datos de una calle (nombre, barrio y ubicación) están solo en el
callejero (tabla `streets`). Un barrio pertenece a un solo distrito, así que el
distrito no se guarda en la calle: sale de la tabla `neighborhoods`. Una visita
solo guarda la fecha y el código de la calle. La web pública lo lee todo junto
con la vista `visits`.

«Actualizar desde granada.org» sincroniza por el código oficial de cada calle:
solo las calles nuevas (y las renombradas sin visitar) quedan pendientes de
geolocalizar; las demás conservan sus datos. Si granada.org quita una calle ya
visitada, no se borra: queda marcada como retirada (`removed_at`), sigue en el
mapa y deja de salir en el panel y en la calle aleatoria.

Después el panel geolocaliza las pendientes con Photon (≈1 por segundo). Si se
cierra la página a mitad, sigue sola la próxima vez que se abra el panel.

Al elegir una calle (aleatoria o escrita) se coloca en el mapa con su ubicación
y se rellenan su distrito y barrio si ya se asignaron. El distrito y el barrio
se guardan en la calle al momento de elegirlos; la ubicación, al marcarla como
visitada (se puede corregir antes en el mapa).

La calle elegida al azar se guarda en la base de datos (`selected_street`,
solo visible para el admin), así que se puede elegir un día y visitarla otro,
desde cualquier dispositivo. Se borra al marcarla como visitada o al elegir
otra.

## Fotos de las placas

Al marcar una calle como visitada se puede adjuntar la foto de su placa
(«📷 Foto de la placa»; en el móvil abre la galería o la cámara). En
«Visitas» se puede buscar cualquier calle ya visitada para añadirle o
cambiarle la foto.

La foto se redimensiona (1600 px de lado mayor) y se comprime a JPEG en el
navegador antes de subirla, así que ocupa ≈200-400 KB y pierde los metadatos
(incluida la ubicación GPS). Se guarda en el bucket público `street-photos` de
Supabase Storage y la web pública la muestra en el popup de la chincheta.

## Actualización en directo

La web pública se actualiza sola, sin recargar la página. Los triggers de la
base de datos anotan en `web_updates` (una sola fila) cuándo cambió por última
vez algo que se ve en el mapa: visitas, fotos, barrios o datos de una calle ya
visitada. La web escucha esa fila con Supabase Realtime y vuelve a pedir los
datos, conservando los filtros y la posición del mapa. También los pide al
volver a la pestaña o recuperar la conexión.

## Seguridad

- Cualquiera puede **leer** calles visitadas, barrios y callejero.
- Cualquiera puede **ver** una foto de placa (bucket público), pero no
  listar el bucket.
- Solo los usuarios de la tabla `admins` pueden **escribir** o usar las
  funciones de administración (comprobado en la base de datos con RLS y en
  `is_admin()`, no solo en la web).
- Con el registro desactivado nadie más puede crear cuenta; y aunque la
  tuviera, no estaría en `admins`.
