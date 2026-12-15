-- ===========================================================
-- Usuario de MySQL para la aplicación (producción).
-- La app no necesita crear ni modificar tablas: solo leer y escribir datos, y respaldar la BD.
-- Las migraciones se siguen aplicando con root.
--
-- Uso:
--   1. Cambia CAMBIA_ESTA_CONTRASEÑA por una contraseña larga y aleatoria (la misma en los
--      dos CREATE USER de abajo).
--   2. mysql -u root -p < db/usuario_app.sql
--      Con Docker no hace falta: docker-compose.yml monta este script en /docker-entrypoint-initdb.d
--      y se ejecuta solo al crear el contenedor por primera vez.
--   3. En .env: DB_USER=acceso_app y DB_PASSWORD=<la contraseña>
-- ===========================================================

-- Instalación nativa (MySQL en el mismo equipo)
CREATE USER IF NOT EXISTS 'acceso_app'@'localhost' IDENTIFIED BY 'CAMBIA_ESTA_CONTRASEÑA';

-- MySQL en Docker (docker-compose.yml): la app conecta desde el host a través del puente de
-- Docker, así que el contenedor no ve "localhost" sino la IP del puente (172.17.0.x). El puerto
-- 3306 solo se publica en 127.0.0.1, así que '%' no deja la BD accesible desde la red local.
CREATE USER IF NOT EXISTS 'acceso_app'@'%' IDENTIFIED BY 'CAMBIA_ESTA_CONTRASEÑA';

-- Datos (SELECT/INSERT/UPDATE/DELETE) y lo que necesita mysqldump para el respaldo diario
GRANT SELECT, INSERT, UPDATE, DELETE, LOCK TABLES, SHOW VIEW, TRIGGER
    ON sistemaaccesofacultad.* TO 'acceso_app'@'localhost';

GRANT SELECT, INSERT, UPDATE, DELETE, LOCK TABLES, SHOW VIEW, TRIGGER
    ON sistemaaccesofacultad.* TO 'acceso_app'@'%';

FLUSH PRIVILEGES;
