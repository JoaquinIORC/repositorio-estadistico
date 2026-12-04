# Guía de despliegue

Explica cómo instalar el Repositorio Estadístico en el servidor municipal, cómo actualizarlo y cómo respaldarlo. Sigue el mismo esquema que el sistema de percapitados (`dashboard-quilpue`, su `docs/guia-de-despliegue.md`), que ya funciona en ese servidor: los pasos que son iguales se indican y no se repiten aquí.

> **Estado de esta guía.** Se probó completa el 04-12-2026 en un Ubuntu Server 24.04 LTS de prueba, con PostgreSQL 16, Nginx y un certificado de prueba: instalación, ingreso, subir un reporte y verlo, respaldo y restauración. Falta hacerla en el servidor municipal. Lo que se supuso del servidor está en la [sección 8](#8-supuestos).

## 1. Qué se instala

```
Navegador  →  Nginx (HTTPS)  →  Gunicorn (puerto 8002)  →  Django  →  PostgreSQL
                                                              └→  media/ (reportes subidos)
```

| Pieza | Dónde queda |
|---|---|
| Código | `/srv/repositorio/repositorio-estadistico`, con el usuario de Linux `repositorio` |
| Configuración | `.env` en esa carpeta, legible solo por `repositorio` |
| Base de datos | PostgreSQL, base `repositorio_estadistico`, usuario `repositorio` |
| Reportes subidos | `media/` en la carpeta del código, legible solo por `repositorio` |
| Servicio | `repositorio.service` (Gunicorn en `127.0.0.1:8002`) |
| Sitio web | `/etc/nginx/sites-available/repositorio` |
| Respaldos | `/srv/repositorio/respaldos`, cada noche a las 02:30, se guardan 30 días |

Usa su propio usuario de Linux, su propia base y su propio puerto, para no tocar percapitados: los puertos 8000 y 8001 ya los usa percapitados (producción y pruebas).

Los archivos de configuración del servidor vienen en la carpeta [`despliegue/`](../despliegue/) del repositorio, y se copian en vez de escribirlos.

## 2. Antes de empezar

- Acceso por SSH al servidor, con `sudo`.
- El servidor ya tiene Ubuntu 24.04, Python 3.12, PostgreSQL, Nginx y Git, instalados para percapitados. Si fuera un servidor nuevo, seguir antes los pasos 3.0 y 3.1 de la guía de percapitados.
- El nombre con que se va a entrar a la página, por ejemplo `repositorio.municipalidad.local`, y que el DNS de la red interna apunte a la IP del servidor. Lo entrega informática. En una prueba sirve la IP del servidor.
- El certificado HTTPS para ese nombre: **sin HTTPS no se puede iniciar sesión**. Ver el paso 3.7.

En los comandos, cambiar `repositorio.ejemplo.cl` por el nombre real.

## 3. Instalación paso a paso

### 3.1 Usuario y carpeta

```bash
sudo useradd --system --create-home --home-dir /srv/repositorio --shell /bin/bash repositorio
sudo chmod 755 /srv/repositorio
```

El `chmod` deja que Nginx lea los estilos. La base, el `.env` y los reportes se protegen aparte.

### 3.2 Base de datos

```bash
sudo -u postgres psql -c "CREATE USER repositorio;"
sudo -u postgres psql -c "CREATE DATABASE repositorio_estadistico OWNER repositorio;"
```

El usuario de PostgreSQL se llama igual que el de Linux y **no lleva clave**: PostgreSQL deja entrar al usuario de Linux `repositorio` a su base por la conexión local (autenticación *peer*, la que trae Ubuntu). Así no hay ninguna clave de base que guardar, y nadie más del servidor puede usar ese usuario. Es distinto de percapitados, que usa clave: los dos funcionan.

### 3.3 Código y dependencias

Desde aquí, como el usuario `repositorio`. Pegar primero **solo** esta línea y esperar a que el indicador cambie a `repositorio@...:~$`:

```bash
sudo -u repositorio -i
```

Recién entonces pegar el resto. Si se pega todo junto, `sudo -i` abre otra sesión que no recibe las líneas siguientes: se ejecutan con el usuario propio, en su carpeta, y `migrate` falla con `Peer authentication failed`. En ese caso, borrar la copia que quedó en la carpeta propia (`rm -rf ~/repositorio-estadistico`, antes del `sudo`) y repetir.

```bash
git clone --branch main https://github.com/JoaquinIORC/repositorio-estadistico.git
cd repositorio-estadistico
python3 -m venv .venv
.venv/bin/pip install -r requirements-servidor.txt
```

El repositorio es público, así que no hace falta *deploy key* ni token. `requirements-servidor.txt` instala lo de `requirements.txt` más Gunicorn y el conector de PostgreSQL, con las mismas versiones que percapitados.

### 3.4 Configuración

Sigue como el usuario `repositorio`. Cambiar `repositorio.ejemplo.cl` antes de pegar:

```bash
cat > .env <<EOF
DJANGO_SECRET_KEY='$(.venv/bin/python -c "from django.core.management.utils import get_random_secret_key as k; print(k())")'
DJANGO_DEBUG=False
DJANGO_ALLOWED_HOSTS=repositorio.ejemplo.cl
DJANGO_SESSION_MINUTOS=30
DB_NAME=repositorio_estadistico
DB_USER=repositorio
EOF
chmod 600 .env
mkdir -p media && chmod 700 media
```

| Variable | Qué es |
|---|---|
| `DJANGO_SECRET_KEY` | Clave con que se firman las sesiones. Se genera sola y no se muestra |
| `DJANGO_DEBUG` | En el servidor, siempre `False` |
| `DJANGO_ALLOWED_HOSTS` | El nombre con que se entra. Si son varios (por ejemplo nombre e IP), separados por comas |
| `DJANGO_SESSION_MINUTOS` | Minutos sin actividad antes de cerrar la sesión |
| `DB_NAME`, `DB_USER` | La base del paso 3.2. Sin `DB_NAME`, la página usaría SQLite (`db.sqlite3`), que es para desarrollo |
| `DB_PASSWORD`, `DB_HOST`, `DB_PORT` | Solo si la base estuviera en otro servidor o con clave. Con la base local del paso 3.2, no se ponen |

### 3.5 Tablas, estilos y administrador

```bash
.venv/bin/python manage.py check --deploy
.venv/bin/python manage.py migrate
.venv/bin/python manage.py collectstatic --noinput
.venv/bin/python manage.py createsuperuser
exit
```

- `check --deploy` debe decir `System check identified no issues (2 silenced)`. Los dos silenciados (HSTS y redirección a HTTPS) los resuelve Nginx. Cualquier otro aviso: revisar el `.env`.
- `migrate` debe terminar con todas las líneas en `OK`.
- `createsuperuser` crea la cuenta de administrador, con la que después se crean las demás en **Administrar**.

`cargar_demo` no se corre en el servidor: solo funciona con `DJANGO_DEBUG=True`.

### 3.6 Gunicorn como servicio

```bash
sudo cp /srv/repositorio/repositorio-estadistico/despliegue/repositorio.service /etc/systemd/system/
sudo systemctl daemon-reload
sudo systemctl enable --now repositorio
sudo systemctl status repositorio --no-pager
```

Debe decir `active (running)`. Comprobar que responde (debe decir `200 OK`):

```bash
curl -I -H "Host: repositorio.ejemplo.cl" -H "X-Forwarded-Proto: https" http://127.0.0.1:8002/ingresar/
```

### 3.7 Nginx y certificado

**Certificado.** Se usa el mismo mecanismo que percapitados (paso 3.8 de su guía): el certificado que entregue informática, o certbot si el servidor lo tiene. Ver cuál usa percapitados:

```bash
grep -n ssl_certificate /etc/nginx/sites-available/percapitados
```

- Si es un certificado de la municipalidad (por ejemplo un comodín `*.municipalidad.local`, o uno de su autoridad interna) y cubre el nombre nuevo, se usa el mismo. Si no lo cubre, pedir a informática uno para el nombre nuevo.
- Si es de certbot, sacar uno para el nombre nuevo como indica la guía de percapitados.
- Solo para una prueba, uno autofirmado (el navegador muestra un aviso que hay que aceptar):

  ```bash
  sudo openssl req -x509 -nodes -days 365 -newkey rsa:2048 \
    -keyout /etc/ssl/private/repositorio.key \
    -out /etc/ssl/certs/repositorio.crt -subj "/CN=repositorio.ejemplo.cl"
  ```

**Sitio.** Copiar el sitio y editar el nombre (aparece dos veces) y, si el certificado no está en `/etc/ssl/certs/repositorio.crt` y `/etc/ssl/private/repositorio.key`, sus dos rutas:

```bash
sudo cp /srv/repositorio/repositorio-estadistico/despliegue/nginx-repositorio.conf /etc/nginx/sites-available/repositorio
sudo nano /etc/nginx/sites-available/repositorio
sudo ln -s /etc/nginx/sites-available/repositorio /etc/nginx/sites-enabled/
sudo nginx -t
sudo systemctl reload nginx
```

`nginx -t` debe decir `syntax is ok` y `test is successful`; si no, corregir antes del `reload`, porque un error dejaría también a percapitados sin servicio. **No** borrar el sitio `default` ni tocar el de percapitados.

El sitio ya trae: redirección de `http` a `https`, el límite de intentos de ingreso (con una zona propia, `ingreso_repositorio`, porque `ingreso` ya la usa percapitados), subida de reportes de hasta 10 MB, y ningún acceso directo a `media/`: los reportes solo se entregan a través de la página, con sesión.

**En el servidor municipal (`dev01-cmq`)** el certificado (`/etc/nginx/ssl/intranet_bundle.crt`) cubre solo `intranet.red.cmq.cl`, `dev01-cmq.red.cmq.cl` y `192.168.0.199`, y percapitados usa el puerto 8443. Por eso la página va en el mismo nombre, en el puerto 8444: `https://dev01-cmq.red.cmq.cl:8444`. En vez de `nginx-repositorio.conf` se copia `nginx-repositorio-8444.conf`, que ya trae el nombre, el puerto y el certificado, y no hay que editarlo. En `.env`, `DJANGO_ALLOWED_HOSTS=dev01-cmq.red.cmq.cl,192.168.0.199`. Con puerto, la línea `Host` lleva `$host:$server_port`: sin el puerto, el ingreso responde "Prohibido (403)".

La línea `Strict-Transport-Security` viene comentada. Activarla (quitar el `#`) solo con el certificado definitivo funcionando.

El cortafuegos ya deja pasar HTTP y HTTPS por percapitados (`ufw status` debe mostrar `Nginx Full`). El puerto 8002 no se abre.

### 3.8 Respaldos automáticos

La municipalidad no tiene un sistema de respaldos, así que la página trae el suyo. Cada noche a las 02:30, `scripts/respaldar.sh` guarda en `/srv/repositorio/respaldos`:

- `base-AAAA-MM-DD.dump`: la base completa (`pg_dump`).
- `media-AAAA-MM-DD.tar.gz`: los reportes subidos.

Guarda los últimos 30 días y borra los más antiguos. Después borra los registros de accesos de más de un año.

```bash
sudo cp /srv/repositorio/repositorio-estadistico/despliegue/repositorio-respaldo.service /etc/systemd/system/
sudo cp /srv/repositorio/repositorio-estadistico/despliegue/repositorio-respaldo.timer /etc/systemd/system/
sudo systemctl daemon-reload
sudo systemctl enable --now repositorio-respaldo.timer
sudo systemctl start repositorio-respaldo.service
sudo ls -l /srv/repositorio/respaldos
systemctl list-timers repositorio-respaldo.timer
```

El `start` hace un primer respaldo de inmediato: `ls` debe mostrar los dos archivos de hoy, y `list-timers`, la próxima vez que corre.

**Importante:** estos respaldos quedan en el mismo servidor. Sirven si alguien borra algo por error, pero no si el servidor se daña. Conviene acordar con informática copiarlos a otro equipo o disco de la municipalidad (por ejemplo una carpeta compartida), nunca a un computador personal ni a un servicio externo.

### 3.9 Comprobación final

1. Desde un computador de la red, abrir `https://repositorio.ejemplo.cl`: debe aparecer el ingreso, con sus colores y estilos.
2. Abrir `http://repositorio.ejemplo.cl` (sin la "s"): debe llevar a la dirección con `https`.
3. Entrar con el administrador y abrir **Administrar**.
4. Subir un reporte PDF de prueba, abrirlo con "Ver" y luego borrarlo.
5. Comprobar que percapitados sigue funcionando.
6. Reiniciar el servidor (`sudo reboot`, en un horario sin uso) y comprobar que la página vuelve sola.

## 4. Primeros datos

La página parte vacía. En **Administrar**, en este orden: Categorías, Módulos (con su enlace `https` y su último corte), Grupos si un módulo es solo para un equipo, Usuarios, y los Reportes. El detalle está en el [README](../readme.md), "Uso diario".

## 5. Actualizar a una versión nueva

Primero un respaldo a mano, y después:

```bash
sudo systemctl start repositorio-respaldo.service
sudo -u repositorio -i
cd repositorio-estadistico
git pull
.venv/bin/pip install -r requirements-servidor.txt
.venv/bin/python manage.py migrate
.venv/bin/python manage.py collectstatic --noinput
.venv/bin/python manage.py check --deploy
exit
sudo systemctl reload repositorio
```

`reload` no corta la página: Gunicorn abre procesos con el código nuevo y deja terminar a los antiguos. Si cambia el `.env` o el archivo del servicio, usar `restart`.

Si cambia algún archivo de `despliegue/`, copiarlo de nuevo como en los pasos 3.6 a 3.8 y recargar (`daemon-reload` o `nginx -t` y `reload`).

## 6. Restaurar un respaldo

Con la fecha del respaldo que se quiere recuperar:

```bash
sudo systemctl stop repositorio
sudo -u postgres dropdb repositorio_estadistico
sudo -u postgres createdb --owner repositorio repositorio_estadistico
sudo -u repositorio pg_restore --no-owner --dbname repositorio_estadistico /srv/repositorio/respaldos/base-2026-12-04.dump
sudo -u repositorio bash -c 'cd /srv/repositorio/repositorio-estadistico && mv media media-antes-de-restaurar && tar xzf /srv/repositorio/respaldos/media-2026-12-04.tar.gz'
sudo systemctl start repositorio
```

Revisar la página y, si todo está bien, borrar `media-antes-de-restaurar`. Conviene probar una restauración de vez en cuando, en una base aparte: un respaldo que nunca se ha restaurado no es seguro.

El `.env` no entra en el respaldo. Guardar una copia en un lugar seguro: sin su `DJANGO_SECRET_KEY` se cierran todas las sesiones (no se pierden datos).

## 7. Problemas frecuentes

Para ver qué pasó:

```bash
sudo journalctl -u repositorio -n 50          # errores de la página
sudo journalctl -u repositorio-respaldo -n 20 # último respaldo
sudo tail -n 50 /var/log/nginx/error.log
```

| Qué se ve | Causa probable | Solución |
|---|---|---|
| "502 Bad Gateway" | Gunicorn está detenido | `sudo systemctl status repositorio --no-pager` y revisar `journalctl` |
| "Bad Request (400)" | El nombre con que se entra no está en `DJANGO_ALLOWED_HOSTS` | Corregir `.env` y `sudo systemctl restart repositorio` |
| "Prohibido (403)" al iniciar sesión | Se entra por `http://`, o falta `X-Forwarded-Proto` en el sitio | Entrar por `https://` y revisar el paso 3.7 |
| La página se ve sin colores ni estilos | Nginx no puede leer `staticfiles/`. Pasa si se instaló con la versión anterior del README, que los dejaba con permisos 600 | Como `repositorio`: `rm -rf staticfiles && .venv/bin/python manage.py collectstatic --noinput` |
| `migrate` responde `permission denied for schema public` | La base no es del usuario `repositorio` | `sudo -u postgres psql -c "ALTER DATABASE repositorio_estadistico OWNER TO repositorio;"` |
| `migrate` responde `Peer authentication failed` | Se corrió con otro usuario de Linux, por ejemplo al pegar `sudo -u repositorio -i` junto con los comandos siguientes | Entrar primero con `sudo -u repositorio -i` y, cuando el indicador diga `repositorio@`, pegar el resto (paso 3.3) |
| "413 Request Entity Too Large" al subir un reporte | Falta `client_max_body_size` en el sitio | Revisar el paso 3.7 |
| "429 Too Many Requests" al ingresar | Muchos intentos seguidos desde el mismo computador | Esperar un minuto |
| "Descargar" de un reporte con enlace abre el sitio original | El servidor no pudo traer el PDF (sin salida a internet o certificado incompleto del sitio) | Es lo esperado como respaldo; ver el README, "Publicar un reporte mensual" |

## 8. Supuestos

Joaquin confirmó el 04-12-2026 que la instalación es igual a la de percapitados: mismo servidor, mismo tipo de nombre en la red interna y mismo mecanismo de certificado.

| Tema | Supuesto de esta guía |
|---|---|
| Servidor | El mismo Ubuntu Server 24.04 de percapitados, con acceso por SSH y `sudo` (confirmado) |
| Certificado | El mismo mecanismo que percapitados, paso 3.7 (confirmado) |
| Nombre | El de percapitados con el puerto 8444: `https://dev01-cmq.red.cmq.cl:8444` (el certificado no cubre otros nombres) |
| Puerto | 8002 libre para Gunicorn y 8444 para Nginx (confirmado: percapitados usa 8000 y 8443) |
| Base de datos | PostgreSQL en el mismo servidor, con autenticación *peer* local (la que trae Ubuntu) |
| Internet | El servidor descarga de GitHub y de PyPI |
| Respaldos | Los hace la propia página (paso 3.8); falta acordar con informática dónde copiarlos fuera del servidor |
