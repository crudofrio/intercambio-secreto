# Intercambio secreto

Sorteo de Navidad para el grupo. Cada persona entra con su nombre y una clave de 4 números, ve solo a quién le toca regalar, y el **19 de diciembre de 2026 a las 11:30** (hora de Ecuador) se destapan todos los pares y el orden para entregar.

La página vive en GitHub Pages. Los datos viven en Supabase (plan gratis, sin tarjeta).

Personas: Delfina, Jordana, Milu, Agatica, Samira, José, Leonardo (organiza), Alejandro y Daniela.

## 1. Crear el proyecto en Supabase

1. Entra a [supabase.com](https://supabase.com) y crea la cuenta con GitHub. No pide tarjeta.
2. **New project**. Nombre: `intercambio-secreto`. Región: **South America (São Paulo)**, la más cercana a Ecuador. Guarda la contraseña de la base en un lugar seguro: la app no la usa, pero sirve si algún día entras a la base. Plan **Free**.
3. Espera a que el proyecto diga que está listo.

## 2. Correr el SQL

1. En GitHub abre `supabase/migrations/20261210120000_init.sql` y copia **todo** el archivo.
2. En ese texto, busca `CAMBIA-ESTE-CODIGO` (está una sola vez) y cámbialo por una frase secreta tuya, de al menos 8 caracteres, **sin comilla simple** (`'`). Anótala. Solo Leonardo la usa, para crear su clave y para recuperarla si se le olvida. No la subas a GitHub.
3. En Supabase: **SQL Editor** → **New query** → pega → **Run**.
4. Tiene que decir **Success**. Si dice que cambies la frase, falta el paso 2.

## 3. Pegar la URL y la clave

1. En Supabase: **Project Settings** (el engranaje) → **API**.
2. Copia **Project URL**.
3. Copia la clave **anon / public**. Si el panel muestra llaves nuevas, usa la **publishable**. Tiene que empezar a funcionar con el encabezado de la API. **No copies `service_role` ni la secret**: con esa se salta la protección.
4. En GitHub abre `public/js/config.js`, pulsa el lápiz y reemplaza los dos valores:

```js
window.INTERCAMBIO_CONFIG = {
  url: "https://TU-PROYECTO.supabase.co",
  anonKey: "TU-ANON-KEY",
};
```

5. **Commit changes** directo a la rama `main`.

Otra forma, si prefieres no dejar la clave en el archivo: en el repo, **Settings → Secrets and variables → Actions**, crea `SUPABASE_URL` y `SUPABASE_ANON_KEY`. El workflow las pega al publicar. No mezcles las dos formas: si ya editaste `config.js`, los secretos no lo pisan.

La clave anon es pública a propósito (va dentro de la página). La protección está en la base: sin la clave de 4 números no se ve el resultado de otra persona, el sorteo no se puede repetir y solo Leonardo cambia la fecha.

## 4. Activar GitHub Pages

1. En el repo: **Settings → Pages → Build and deployment → Source: GitHub Actions**.
2. Entra a **Actions**. El workflow **Publicar en GitHub Pages** corre solo en cada push a `main`.
3. La dirección, cuando el workflow esté en verde, es:

**https://crudofrio.github.io/intercambio-secreto/**

El workflow no puede prender Pages solo. En **Settings → Pages → Build and deployment** elige **GitHub Actions** y guarda. Luego en **Actions** abre el último **Publicar en GitHub Pages** y pulsa **Re-run**. Hasta hacer eso, el paso «Configurar Pages» falla con «Resource not accessible».

## 5. Primer uso

1. Ábrela en el celular. Entra **Leonardo antes de pasar el link**.
2. Toca Leonardo, escribe la frase de arranque y crea una clave de 4 números.
3. Pasa el link. Cada quien toca su nombre y crea su clave. En este celular se queda guardada; el botón **Salir** la borra.
4. Cuando estén listos, Leonardo toca **Hacer el sorteo**. Se hace **una sola vez**. Sale un solo círculo: nadie se regala a sí mismo y cada quien tiene una sola persona. Ni Leonardo puede cambiarlo después.
5. Cada persona ve solo su nombre. El resto se oculta hasta la hora.
6. El sorteo incluye a las 9 aunque alguien todavía no haya creado su clave. Cuando entre, ve su resultado.

La revelación por defecto es el **sábado 19 de diciembre de 2026, 11:30, hora de Guayaquil**. Leonardo puede cambiarla en **Ajustes de Leonardo**, o tocar **Revelar ahora**. La hora la marca el servidor, no el reloj del celular. Si pone una fecha futura, la lista completa se vuelve a ocultar; el sorteo no se toca.

Si a alguien se le olvida la clave, Leonardo la reinicia y esa persona crea otra. Si se le olvida a Leonardo, entra a **Olvidé mi clave** con la frase de arranque.

## Deseos

Cada quien escribe lo que quiere en el [documento compartido](https://docs.google.com/document/d/1MLtXjnbyZe2yH5vlK07FbvEsDxfCh_FN7Kc-5kkm5h0/edit). La app no modifica ese documento: solo lo lee.

El workflow de GitHub Pages lo baja (el zip público, con fotos) y lo publica junto con la página:

- al hacer push a `main`
- a las **08:00** y a las **20:00**, hora de Ecuador
- cuando alguien corre el workflow a mano (**Actions → Publicar en GitHub Pages → Run workflow**)

En la app, quien ya tiene sorteo ve primero el deseo de su persona. Si alguien todavía no escribió nada, dice «Todavía no ha puesto su deseo». En el doc, Angela es Agatica; si hay que cambiar ese nombre, está en `DOC_NAME_TO_SLUG` dentro de `scripts/sync_deseos.py`.

El documento tiene que seguir compartido con «quien tenga el enlace». Si no, la importación falla y se queda la versión anterior de la página.

## Música

«Jingle Bells» de Kevin MacLeod (incompetech.com), licencia [CC BY 3.0](https://creativecommons.org/licenses/by/3.0/).

Fuente: [Wikimedia Commons](https://commons.wikimedia.org/wiki/File:Jingle_Bells_(90bpm)_(Kevin_MacLeod)_(ISRC_USUAN1100187).oga) y [incompetech](https://incompetech.com/music/royalty-free/index.html?isrc=USUAN1100187).

Se pasó de Ogg a MP3 mono a 80 kbps (1,4 MB) para que suene en el celular. No arranca sola: el primer toque la prende. Arriba dice **Música: sí / no**; si la apagas, el celular lo recuerda y no vuelve a sonar sola. La nieve se apaga si el celular pide menos movimiento.

Tipografía: Nunito y Playfair Display, licencia SIL Open Font License (`public/fonts/OFL.txt`).

## Límites

- La clave es de 4 números. A los 5 intentos fallidos se bloquea 15 minutos. Alcanza para que nadie espíe en el momento; no es una contraseña de banco.
- Quien tenga la frase de arranque controla la clave de Leonardo, el sorteo y la fecha.
- El sorteo no se puede repetir desde la app. Si hiciera falta empezar de cero antes de que alguien lo vea, lo práctico es un proyecto nuevo de Supabase.
- La lista de 9 está fija en el SQL.
- Supabase gratis duerme el proyecto si nadie entra en unos 7 días. Ábrelo (la página o el dashboard) antes del 19 si el grupo estuvo en silencio.
- La página es pública: quien tenga el link ve los nombres. El resultado de cada quien no.
- En los registros del proyecto de Supabase puede quedar la clave que se envió. Solo los ve el dueño del proyecto.
- Los deseos se actualizan dos veces al día (08:00 y 20:00, hora de Ecuador), no al instante. GitHub a veces atrasa unos minutos el horario. Tampoco se guardan en el repositorio: se arman al publicar la página.
- El documento no está «publicado en la web» (`/pub` pide contraseña). Sirve el export por enlace. Un celular no puede leerlo directo por CORS.
