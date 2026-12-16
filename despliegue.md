# Despliegue para pruebas en Ubuntu

Pasos para montar el sistema en una PC con **Ubuntu 22.04/24.04 LTS de 64 bits** con fines de prueba. La app Electron corre nativa y la base de datos vive en un contenedor Docker, todo en la misma PC. Para producción, consulta la sección "Puesta en producción" del `README.md`.

> **Alternativa automatizada:** `./instalar.sh` (raíz del repo) hace por ti los pasos 1, 3, 4 y 6-8: instala Docker, Node y el cliente mysql, crea el servicio del buzón local (systemd), levanta la BD y verifica la conexión. Solo exige que antes cambies las contraseñas (§3) y tengas tu `.env` completo (§5); es seguro re-ejecutarlo.

## 1. Requisitos previos

- Ubuntu 22.04 o 24.04 LTS, 64 bits.
- Conexión a internet (descarga de paquetes, correos y buzón de confirmaciones).
- Node.js 20 o superior, desde NodeSource:

```bash
curl -fsSL https://deb.nodesource.com/setup_20.x | sudo -E bash -
sudo apt install -y nodejs
node -v   # debe decir v20.x o mayor
```

## 2. Obtener el código

```bash
git clone https://github.com/vantustlx/security-scanner-app.git
cd security-scanner-app
git switch <rama>   # main, integration, bryan-dev, carlos-dev, juary-dev o tonoh-dev
npm install
```

## 3. Base de datos (MySQL 8 en Docker)

Instala Docker y su complemento de Compose:

```bash
sudo apt install -y docker.io docker-compose-v2
sudo usermod -aG docker $USER   # cierra sesión y vuelve a entrar para que aplique
sudo systemctl enable --now docker
```

Cambia las dos contraseñas marcadas antes de levantar el contenedor:

1. En `docker-compose.yml`: `MYSQL_ROOT_PASSWORD: CAMBIA_ESTA_CONTRASEÑA_ROOT` → una contraseña larga y aleatoria para `root`.
2. En `db/usuario_app.sql`: `CAMBIA_ESTA_CONTRASEÑA` → la contraseña del usuario `acceso_app` (la misma en los dos `CREATE USER`).

Levanta la BD:

```bash
docker compose up -d
docker compose ps   # espera a que mysql-acceso aparezca como "healthy" (~30 s la primera vez)
```

La primera vez se crean solos la base `sistemaaccesofacultad`, el esquema completo (`db/schema.sql`) y el usuario `acceso_app` (`db/usuario_app.sql`), porque el contenedor ejecuta los scripts de `db/` desde `/docker-entrypoint-initdb.d` al inicializarse.

Notas:

- El puerto 3306 se publica solo en `127.0.0.1`: la BD nunca queda accesible desde la red local.
- El volumen `mysql_datos` conserva la información entre reinicios del contenedor y de la PC (`restart: unless-stopped`).
- Si ya existía el volumen de una instalación anterior, los scripts de inicialización **no** se vuelven a ejecutar; si necesitas partir de cero, usa `docker compose down -v` (borra los datos).

## 4. Cliente MySQL en el host

```bash
sudo apt install -y mysql-client
```

En Ubuntu 24.04 instala el paquete `mysql-client` real (8.0), **no** `default-mysql-client`, que es el cliente de MariaDB. Este cliente sirve para:

- Aplicar migraciones a mano (ver §9).
- El **respaldo diario** de la BD: la app busca `mysqldump` en `/usr/bin` y lo encuentra solo, no necesitas configurar `RESPALDO_MYSQLDUMP`.

## 5. Configurar la app

```bash
cp .env.example .env
```

Edita `.env` con estos valores para el entorno de pruebas:

| Variable | Valor |
|---|---|
| `DB_HOST` | `localhost` |
| `DB_PORT` | `3306` |
| `DB_USER` | `acceso_app` |
| `DB_PASSWORD` | la que pusiste en `db/usuario_app.sql` |
| `DB_NAME` | `sistemaaccesofacultad` |
| `ADMIN_USUARIO` / `ADMIN_PASSWORD` | los que quieras para el modo administrador |
| `GMAIL_USER` | cuenta de Gmail que enviará los correos |
| `GMAIL_APP_PASSWORD` | su contraseña de aplicación (ver abajo) |
| `CONFIRMACION_URL` | `http://127.0.0.1:8787` |
| `CONFIRMACION_API_KEY` | la misma clave de `worker/.dev.vars` (ver §6) |

Contraseña de aplicación de Gmail (requiere verificación en 2 pasos activada en la cuenta):

1. Entra a https://myaccount.google.com → **Seguridad** → **Verificación en 2 pasos** (actívala si no lo está).
2. **Contraseñas de aplicaciones** → crea una nueva y pégala en `GMAIL_APP_PASSWORD` (16 caracteres, sin espacios).

Deja `QR_SECRETO` vacío: la app genera uno al primer inicio y lo escribe ella misma en el `.env`. **Respáldalo**: si cambia o se pierde, todas las credenciales emitidas dejan de servir (en pruebas basta con no perder el `.env`).

Si no quieres configurar Gmail todavía, puedes sustituirlo por el modo de vista previa: define `CORREO_VISTA_PREVIA_DIR=<carpeta>` y los correos se guardarán como archivos HTML en lugar de enviarse.

## 6. Buzón de confirmaciones (Worker local)

El registro de usuarios necesita el buzón de confirmaciones (Cloudflare Worker de `worker/`). Para pruebas corre en local, sin cuenta de Cloudflare:

```bash
cd worker
npm install
echo "API_KEY=una-clave-de-prueba" > .dev.vars
npm run dev
```

Deja esa terminal abierta: el Worker queda escuchando en `http://127.0.0.1:8787`. Usa la misma clave en `CONFIRMACION_API_KEY` del `.env`.

- Las respuestas se guardan en el KV local (`.wrangler/state/`), así que sobreviven si reinicias el Worker.
- Si el Worker no está corriendo, la app mostrará en consola `[REGISTRO] No se pudo sincronizar con el servicio de confirmación: fetch failed` cada minuto. Es inofensivo: al levantarlo, la app sincroniza todo lo pendiente en su siguiente consulta.

## 7. Escáneres QR (opcional en pruebas)

Los escáneres por puerto serie aparecen en Linux como `/dev/ttyUSB0`, `/dev/ttyUSB1`, etc. Para que la app pueda leerlos sin ser root:

```bash
sudo usermod -aG dialout $USER   # cierra sesión y vuelve a entrar
```

La asignación de cada escáner se hace desde la app: ventana del lector → **Configurar lectores**. Etiqueta cada escáner con su puerto USB físico; si los cambias de conector, repite la configuración. Sin escáneres, puedes probar con la cámara de la ventana del lector.

## 8. Ejecutar y verificar

```bash
npm start        # modo normal (DevTools bloqueadas)
npm run dev      # con herramientas de desarrollo
```

Qué esperar:

- Se abren dos ventanas: la principal (menú y modo administrador) y el lector de accesos (en el segundo monitor si existe).
- Inicia sesión en modo administrador con `ADMIN_USUARIO`/`ADMIN_PASSWORD`.
- Registra un usuario de prueba: llegan los Términos y Condiciones al correo indicado, el usuario acepta desde el enlace y en un minuto (o menos) aparece en **Notificaciones** y recibe su credencial con QR.
- Cierres, respaldos y bitácora se guardan en `Documentos/Sistema de Acceso FCBIyT` (`Cierres`, `Respaldos`, `Bitacora`). El respaldo se ejecuta después de la hora de cierre (`CIERRE_HORA`, por defecto 20:00) o si el último tiene más de 48 h.

Si la aplicación se cierra al instante sin mostrar errores, reinstala Electron:

```bash
rm -rf node_modules/electron node_modules/.package-lock.json
npm install
```

## 9. Comandos útiles

```bash
docker compose ps                                        # estado de la BD (healthy)
docker compose logs -f mysql                             # logs del contenedor
docker compose stop                                      # detiene la BD sin borrar nada
docker compose down                                      # elimina el contenedor (los datos persisten en el volumen)
docker compose down -v                                   # elimina también la BD (para partir de cero)

# Migraciones pendientes (en orden de fecha):
mysql -h 127.0.0.1 -u root -p < db/migraciones/2026-10-05_registro_con_confirmacion.sql

# Verificar conexión con el usuario de la app:
mysql -h 127.0.0.1 -u acceso_app -p sistemaaccesofacultad -e "SHOW TABLES;"

# Restaurar un respaldo:
mysql -h 127.0.0.1 -u root -p sistemaaccesofacultad < respaldo_AAAA-MM-DD_HHMM.sql

# Probar el buzón de confirmaciones (con el Worker corriendo):
curl -H "Authorization: Bearer una-clave-de-prueba" http://127.0.0.1:8787/api/decisiones
```
