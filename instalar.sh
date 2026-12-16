#!/usr/bin/env bash
set -euo pipefail

ROJO='\033[0;31m'
VERDE='\033[0;32m'
AMARILLO='\033[1;33m'
AZUL='\033[1;34m'
SIN='\033[0m'

info() { echo -e "${AZUL}==>${SIN} $*"; }
ok()   { echo -e "${VERDE}==>${SIN} $*"; }
warn() { echo -e "${AMARILLO}[AVISO]${SIN} $*"; }
die()  { echo -e "${ROJO}[ERROR]${SIN} $*" >&2; exit 1; }
trap 'printf "\033[0;31m[ERROR]\033[0m Falló la línea %s del script; revisa el mensaje de arriba.\n" "$LINENO" >&2' ERR

echo -e "${AZUL}==> Instalador del Sistema de Acceso FCBIyT (Ubuntu 22.04/24.04)${SIN}"

if [ "$(id -u)" -eq 0 ]; then
    die 'No lo corras como root: usa tu usuario normal (el script pide sudo cuando lo necesita).'
fi
command -v sudo >/dev/null 2>&1 || die 'Este sistema no tiene sudo y el script necesita instalar paquetes.'
command -v apt-get >/dev/null 2>&1 || die 'Este script es para Ubuntu (usa apt-get); en otra distro instala Docker y Node a mano.'
OS_ID="$(grep -s -m1 '^ID=' /etc/os-release | cut -d= -f2- | tr -d '\"')"
OS_VERSION_ID="$(grep -s -m1 '^VERSION_ID=' /etc/os-release | cut -d= -f2- | tr -d '\"')"
OS_PRETTY="$(grep -s -m1 '^PRETTY_NAME=' /etc/os-release | cut -d= -f2- | tr -d '\"')"
if [ "${OS_ID:-}" != 'ubuntu' ]; then
    warn "Probado en Ubuntu 22.04/24.04; este sistema es '${OS_PRETTY:-desconocido}' y algo puede fallar."
elif [ "${OS_VERSION_ID:-}" != '22.04' ] && [ "${OS_VERSION_ID:-}" != '24.04' ]; then
    warn "Probado en Ubuntu 22.04/24.04; detecté ${OS_PRETTY:-Ubuntu} y algo puede fallar."
fi
if ! timeout 8 bash -c 'exec 3<>/dev/tcp/deb.nodesource.com/443' 2>/dev/null; then
    warn 'No detecto conexión a internet: la instalación de paquetes fallará si sigue sin haber red.'
fi

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
cd "$SCRIPT_DIR"
for REQUERIDO in docker-compose.yml package.json db/schema.sql db/usuario_app.sql worker/package.json; do
    if [ ! -f "$REQUERIDO" ]; then
        die "Falta $REQUERIDO: corre el script desde la raíz del proyecto con el repo completo."
    fi
done
if grep -q 'CAMBIA_ESTA_CONTRASEÑA_ROOT' docker-compose.yml; then
    die 'Aún no cambias MYSQL_ROOT_PASSWORD en docker-compose.yml (sigue el placeholder CAMBIA_ESTA_CONTRASEÑA_ROOT).'
fi
if grep -q 'CAMBIA_ESTA_CONTRASEÑA' db/usuario_app.sql; then
    die 'Aún no cambias la contraseña de acceso_app en db/usuario_app.sql (sigue el placeholder CAMBIA_ESTA_CONTRASEÑA).'
fi
if [ ! -f .env ]; then
    die 'Falta el .env: cópialo del equipo anterior (o de .env.example), complétalo y vuelve a correr el script.'
fi

env_valor() {
    awk -v clave="$1" 'index($0, clave "=") == 1 {sub(/^[^=]*=/, ""); gsub(/\r/, ""); printf "%s", $0; exit}' .env
}
DB_USER="$(env_valor DB_USER)"
DB_USER="${DB_USER:-acceso_app}"
DB_NAME="$(env_valor DB_NAME)"
DB_NAME="${DB_NAME:-sistemaaccesofacultad}"
DB_PASSWORD="$(env_valor DB_PASSWORD)"
CONFIRMACION_API_KEY="$(env_valor CONFIRMACION_API_KEY)"
CONFIRMACION_URL="$(env_valor CONFIRMACION_URL)"
if [ -z "$DB_PASSWORD" ]; then die 'DB_PASSWORD está vacío en .env.'; fi
if [ -z "$CONFIRMACION_API_KEY" ]; then die 'CONFIRMACION_API_KEY está vacía en .env: el buzón local no puede autenticar sin ella.'; fi
case "$CONFIRMACION_URL" in
    http://127.0.0.1:8787|http://localhost:8787) ;;
    *) warn "CONFIRMACION_URL=«${CONFIRMACION_URL:-vacía}» no apunta al buzón local (http://127.0.0.1:8787): el registro no sincronizará con este worker.";;
esac

sudo -v || die 'Necesito sudo para instalar los paquetes del sistema.'

info 'Instalando paquetes del sistema (docker.io, docker-compose-v2, mysql-client, curl)...'
sudo apt-get update -y
sudo DEBIAN_FRONTEND=noninteractive apt-get install -y docker.io docker-compose-v2 curl
if ! sudo DEBIAN_FRONTEND=noninteractive apt-get install -y mysql-client; then
    warn 'El paquete mysql-client no está; probando mysql-client-8.0 (no uses default-mysql-client: es el cliente de MariaDB).'
    sudo DEBIAN_FRONTEND=noninteractive apt-get install -y mysql-client-8.0
fi
command -v docker >/dev/null 2>&1 || die 'docker no quedó instalado.'
docker compose version >/dev/null 2>&1 || die 'El plugin "docker compose" no responde (paquete docker-compose-v2).'
command -v mysql >/dev/null 2>&1 || die 'El cliente mysql no quedó instalado (la app lo usa para el respaldo diario).'
sudo systemctl enable --now docker

NODE_MAJOR=0
if command -v node >/dev/null 2>&1; then
    NODE_MAJOR="$(node -v | sed 's/^v//' | cut -d. -f1)"
fi
if [ "$NODE_MAJOR" -lt 20 ] 2>/dev/null; then
    info 'Instalando Node.js 22 LTS (NodeSource; los repos de Ubuntu traen versiones viejas)...'
    curl -fsSL https://deb.nodesource.com/setup_22.x | sudo -E bash -
    sudo DEBIAN_FRONTEND=noninteractive apt-get install -y nodejs
    NODE_MAJOR="$(node -v | sed 's/^v//' | cut -d. -f1)"
fi
if [ "$NODE_MAJOR" -lt 20 ] 2>/dev/null; then
    die "Necesito Node 20 o mayor y no quedó instalado (hay: $(node -v 2>/dev/null || echo 'nada'))."
fi
ok "Node.js $(node -v) listo."

if ! grep -qw docker < <(id -nG "$USER"); then
    info "Añadiendo $USER al grupo docker..."
    sudo usermod -aG docker "$USER"
    RELOGIN='pendiente'
fi
DOCKER_SUDO='no'
if ! docker info >/dev/null 2>&1; then
    if ! sudo docker info >/dev/null 2>&1; then
        die 'El demonio de Docker no responde: sudo systemctl status docker'
    fi
    DOCKER_SUDO='si'
fi
docker_cmd() {
    if [ "$DOCKER_SUDO" = 'si' ]; then sudo docker "$@"; else docker "$@"; fi
}

info 'Instalando dependencias de la app (Electron y demás; la primera descarga tarda)...'
npm install --no-fund --no-audit
info 'Instalando dependencias del buzón (wrangler)...'
npm --prefix worker install --no-fund --no-audit

if [ -f worker/.dev.vars ]; then
    warn 'worker/.dev.vars ya existe: NO lo sobrescribo (usa la clave que ya tiene).'
else
    printf 'API_KEY=%s\n' "$CONFIRMACION_API_KEY" > worker/.dev.vars
    chmod 600 worker/.dev.vars
    ok 'worker/.dev.vars creado con la CONFIRMACION_API_KEY del .env.'
fi
WRANGLER_BIN="$SCRIPT_DIR/worker/node_modules/.bin/wrangler"
if [ ! -x "$WRANGLER_BIN" ]; then die 'Falta worker/node_modules/.bin/wrangler: falló la instalación del worker.'; fi
NODE_BIN_DIR="$(dirname "$(command -v node)")"
info 'Creando el servicio del buzón (sistema-acceso-worker) para que corra siempre en background...'
sudo tee /etc/systemd/system/sistema-acceso-worker.service >/dev/null <<EOF
[Unit]
Description=Buzón de confirmaciones del Sistema de Acceso FCBIyT (Worker local)
After=network-online.target
Wants=network-online.target

[Service]
Type=simple
User=$USER
WorkingDirectory=$SCRIPT_DIR/worker
Environment="PATH=$NODE_BIN_DIR:/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin"
Environment=WRANGLER_SEND_METRICS=false
ExecStart="$WRANGLER_BIN" dev --port 8787
Restart=on-failure
RestartSec=5

[Install]
WantedBy=multi-user.target
EOF
sudo systemctl daemon-reload
sudo systemctl enable sistema-acceso-worker.service
sudo systemctl restart sistema-acceso-worker.service
ok 'Servicio sistema-acceso-worker activo.'

info 'Levantando la base de datos MySQL 8 (contenedor mysql-acceso; la primera vez descarga la imagen y crea esquema y usuario solos)...'
docker_cmd compose up -d
info 'Esperando a que la BD quede "healthy"'
ESTADO=''
INTENTOS=0
while [ "$INTENTOS" -lt 60 ]; do
    ESTADO="$(docker_cmd inspect --format '{{.State.Health.Status}}' mysql-acceso 2>/dev/null || true)"
    if [ "$ESTADO" = 'healthy' ]; then break; fi
    INTENTOS=$((INTENTOS + 1))
    printf '.'
    sleep 2
done
printf '\n'
if [ "$ESTADO" != 'healthy' ]; then
    die 'La BD no quedó "healthy" en 120 s. Mira el log: docker compose logs mysql (o "sudo docker compose logs mysql" antes de reiniciar sesión).'
fi
ok 'Base de datos sana y publicada solo en 127.0.0.1:3306.'

info "Verificando la conexión como $DB_USER con la contraseña del .env..."
if docker_cmd exec -i mysql-acceso mysql -u"$DB_USER" -p"$DB_PASSWORD" -e 'SELECT 1' >/dev/null 2>&1; then
    ok "Conexión correcta: las contraseñas de .env y db/usuario_app.sql coinciden."
else
    die "No pude conectar como $DB_USER. ¿La contraseña del .env es la misma que pusiste en db/usuario_app.sql? Para rehacer usuario y BD desde cero: docker compose down -v && docker compose up -d (BORRA los datos)."
fi
TABLAS="$(docker_cmd exec -i mysql-acceso mysql -u"$DB_USER" -p"$DB_PASSWORD" "$DB_NAME" -N -e 'SHOW TABLES' 2>/dev/null | grep -c . || true)"
if [ "${TABLAS:-0}" -gt 0 ]; then
    ok "Esquema cargado: $TABLAS tablas en $DB_NAME."
else
    warn "Conecta bien pero no veo tablas en $DB_NAME; revisa el primer arranque: docker compose logs mysql"
fi

info 'Verificando el buzón en http://127.0.0.1:8787 (arranca en unos segundos)...'
BUZON='no'
INTENTOS=0
while [ "$INTENTOS" -lt 15 ]; do
    if curl -fsS -H "Authorization: Bearer $CONFIRMACION_API_KEY" http://127.0.0.1:8787/api/decisiones >/dev/null 2>&1; then
        BUZON='si'
        break
    fi
    INTENTOS=$((INTENTOS + 1))
    sleep 2
done
if [ "$BUZON" = 'si' ]; then
    ok 'El buzón responde en /api/decisiones.'
else
    warn 'El buzón aún no responde: systemctl status sistema-acceso-worker y sudo journalctl -u sistema-acceso-worker -e. La app lo reintenta sola cada minuto, no es bloqueante.'
fi

echo ''
ok 'Instalación terminada. Resumen:'
cat <<RESUMEN
  Arrancar la app:   cd "$SCRIPT_DIR" && npm start      (o "npm run dev" con DevTools)
  Importar tu dump:  docker exec -i mysql-acceso mysql -uroot -p sistemaaccesofacultad < /ruta/a/tu_dump.sql
                     (pide la MYSQL_ROOT_PASSWORD que pusiste en docker-compose.yml)
  Estado de la BD:   docker compose ps        Logs: docker compose logs -f mysql
  Estado del buzón:  systemctl status sistema-acceso-worker
  Migraciones:       mysql -h 127.0.0.1 -u root -p < db/migraciones/<archivo>.sql
  Respaldos:         automáticos tras la hora de cierre (CIERRE_HORA), a Documentos/Sistema de Acceso FCBIyT
RESUMEN
if [ "$RELOGIN" = 'pendiente' ]; then
    warn "Cierra sesión y vuelve a entrar (o reinicia la PC) para que $USER pueda usar docker sin sudo."
fi
warn 'Cuida tu .env: si se pierde QR_SECRETO, todas las credenciales QR emitidas dejan de validar.'
