#!/usr/bin/env bash
# Instalace Zabbix 8.0 LTS + MariaDB + Apache + Agent 2 na Debian 13
# Spouští se jako root z Vagrant provisioningu.
set -euo pipefail
export DEBIAN_FRONTEND=noninteractive

# --- Nastavení ---------------------------------------------------------------
ZBX_SERVER_NAME="therealdeleg · Zabbix 8 LTS"     # název serveru v záhlaví webu
DB_NAME="zabbix"
DB_USER="zabbix"
SECRET_DIR="/root/zabbix-secrets"          # hesla vznikají až ve VM, v Gitu nejsou
REPO_BASE="https://repo.zabbix.com/zabbix/8.0/release/debian/pool/main/z/zabbix-release"
# Název balíčku s repozitářem se v návodech liší, zkusíme oba tvary
REPO_DEBS=("zabbix-release_latest+debian13_all.deb" "zabbix-release_latest_8.0+debian13_all.deb")

log() { printf '\n==> %s\n' "$*"; }

# --- Základ a oficiální repozitář Zabbixu --------------------------------------
log "Aktualizace systému a základní nástroje"
apt-get update
apt-get install -y curl ca-certificates jq openssl

if ! dpkg -s zabbix-release >/dev/null 2>&1; then
    log "Přidání oficiálního repozitáře Zabbix 8.0"
    ok=0
    for deb in "${REPO_DEBS[@]}"; do
        if curl -fsSL -o "/tmp/$deb" "$REPO_BASE/$deb"; then
            dpkg -i "/tmp/$deb"
            ok=1
            break
        fi
    done
    [ "$ok" = 1 ] || { echo "Nelze stáhnout balíček zabbix-release, ověřte adresu na zabbix.com/download" >&2; exit 1; }
fi
apt-get update

# Kontrola, že kandidát je Zabbix 8.0 z oficiálního repozitáře, ne z Debianu
candidate=$(apt-cache policy zabbix-server-mysql | awk '/Candidate:/ {print $2}')
case "$candidate" in
    *8.0.*) echo "Kandidát zabbix-server-mysql: $candidate" ;;
    *) echo "Kandidát zabbix-server-mysql není verze 8.0: '$candidate'" >&2; exit 1 ;;
esac

# --- MariaDB ---------------------------------------------------------------------
log "MariaDB"
apt-get install -y mariadb-server
systemctl enable --now mariadb

install -d -m 700 "$SECRET_DIR"
if [ ! -s "$SECRET_DIR/db-password" ]; then
    (umask 077; openssl rand -hex 24 > "$SECRET_DIR/db-password")
fi
DB_PASSWORD=$(cat "$SECRET_DIR/db-password")

# Přihlášení jako root přes unix socket, heslo nejde na příkazovou řádku
mariadb <<SQL
CREATE DATABASE IF NOT EXISTS ${DB_NAME} CHARACTER SET utf8mb4 COLLATE utf8mb4_bin;
CREATE USER IF NOT EXISTS '${DB_USER}'@'localhost' IDENTIFIED BY '${DB_PASSWORD}';
ALTER USER '${DB_USER}'@'localhost' IDENTIFIED BY '${DB_PASSWORD}';
GRANT ALL PRIVILEGES ON ${DB_NAME}.* TO '${DB_USER}'@'localhost';
FLUSH PRIVILEGES;
SQL

# --- Balíčky Zabbixu ---------------------------------------------------------------
log "Balíčky Zabbix server, frontend, Apache, SQL skripty, Agent 2"
apt-get install -y zabbix-server-mysql zabbix-frontend-php zabbix-apache-conf zabbix-sql-scripts zabbix-agent2

# --- Import schématu (pouze jednou) ----------------------------------------------------
SCHEMA=""
for f in /usr/share/zabbix/sql-scripts/mysql/server.sql.gz /usr/share/zabbix-sql-scripts/mysql/server.sql.gz; do
    [ -f "$f" ] && { SCHEMA="$f"; break; }
done
[ -n "$SCHEMA" ] || { echo "Nenalezen server.sql.gz z balíčku zabbix-sql-scripts" >&2; exit 1; }

has_schema=$(mariadb -N -e "SELECT COUNT(*) FROM information_schema.tables WHERE table_schema='${DB_NAME}' AND table_name='dbversion'")
if [ "$has_schema" = "0" ]; then
    log "První import databázového schématu ($SCHEMA)"
    mariadb -e "SET GLOBAL log_bin_trust_function_creators = 1;"
    if ! zcat "$SCHEMA" | mariadb --default-character-set=utf8mb4 "$DB_NAME"; then
        echo "Import selhal, mažu neúplnou databázi, po opravě spusťte vagrant provision" >&2
        mariadb -e "DROP DATABASE ${DB_NAME}; CREATE DATABASE ${DB_NAME} CHARACTER SET utf8mb4 COLLATE utf8mb4_bin;"
        exit 1
    fi
    mariadb -e "SET GLOBAL log_bin_trust_function_creators = 0;"
else
    log "Schéma už je naimportované, přeskakuji"
fi

# --- Konfigurace serveru a agenta ----------------------------------------------------------
log "Konfigurace Zabbix serveru a Agenta 2"
SERVER_CONF=/etc/zabbix/zabbix_server.conf
AGENT_CONF=/etc/zabbix/zabbix_agent2.conf
[ -f "$SERVER_CONF" ] && [ -f "$AGENT_CONF" ] || { echo "Chybí konfigurační soubory Zabbixu" >&2; exit 1; }
[ -f "$SERVER_CONF.orig" ] || cp "$SERVER_CONF" "$SERVER_CONF.orig"
[ -f "$AGENT_CONF.orig" ]  || cp "$AGENT_CONF" "$AGENT_CONF.orig"

# Smažou se jen aktivní řádky, komentáře zůstanou, skript lze spustit opakovaně
sed -i -E '/^(DBHost|DBName|DBUser|DBPassword)=/d' "$SERVER_CONF"
cat >> "$SERVER_CONF" <<CONF

# Přidáno skriptem install-zabbix-server.sh
DBHost=localhost
DBName=${DB_NAME}
DBUser=${DB_USER}
DBPassword=${DB_PASSWORD}
CONF

sed -i -E '/^(Server|ServerActive|Hostname)=/d' "$AGENT_CONF"
cat >> "$AGENT_CONF" <<CONF

# Přidáno skriptem install-zabbix-server.sh, agent monitoruje místní server
Server=127.0.0.1
ServerActive=127.0.0.1
Hostname=$(hostname -s)
CONF

# --- Webové rozhraní bez PHP wizardu ------------------------------------------------------------
log "zabbix.conf.php"
install -d -m 750 -o www-data -g www-data /etc/zabbix/web
cat > /etc/zabbix/web/zabbix.conf.php <<PHP
<?php
// Vygenerováno skriptem install-zabbix-server.sh, heslo vzniklo ve VM.
\$DB['TYPE']            = 'MYSQL';
\$DB['SERVER']          = 'localhost';
\$DB['PORT']            = '0';
\$DB['DATABASE']        = '${DB_NAME}';
\$DB['USER']            = '${DB_USER}';
\$DB['PASSWORD']        = '${DB_PASSWORD}';
\$DB['SCHEMA']          = '';
\$DB['ENCRYPTION']      = false;
\$DB['KEY_FILE']        = '';
\$DB['CERT_FILE']       = '';
\$DB['CA_FILE']         = '';
\$DB['VERIFY_HOST']     = false;
\$DB['CIPHER_LIST']     = '';
\$DB['VAULT']           = '';
\$DB['VAULT_URL']       = '';
\$DB['VAULT_DB_PATH']   = '';
\$DB['VAULT_TOKEN']     = '';
\$DB['VAULT_CERT_FILE'] = '';
\$DB['VAULT_KEY_FILE']  = '';
\$DB['DOUBLE_IEEE754']  = true;

\$ZBX_SERVER_NAME       = '${ZBX_SERVER_NAME}';

\$IMAGE_FORMAT_DEFAULT  = IMAGE_FORMAT_PNG;
PHP
chown www-data:www-data /etc/zabbix/web/zabbix.conf.php
chmod 600 /etc/zabbix/web/zabbix.conf.php

# Přesměrování / na /zabbix, aby stačila adresa http://127.0.0.1:8080/
cat > /etc/apache2/conf-available/zabbix-redirect.conf <<'APACHE'
RedirectMatch ^/$ /zabbix/
APACHE
a2enconf zabbix-redirect >/dev/null

# --- Služby ---------------------------------------------------------------------------------------------
log "Spuštění a povolení služeb"
systemctl enable mariadb zabbix-server zabbix-agent2 apache2
systemctl restart zabbix-server zabbix-agent2 apache2

for svc in mariadb zabbix-server zabbix-agent2 apache2; do
    systemctl is-active --quiet "$svc" || { echo "Služba $svc neběží" >&2; journalctl -u "$svc" -n 20 --no-pager >&2; exit 1; }
done

# Kontrola, že Apache skutečně spouští PHP (nevrací zdrojový kód)
page=$(curl -fsS http://127.0.0.1/zabbix/index.php || true)
if ! grep -qi 'zabbix' <<<"$page" || grep -q '<?php' <<<"$page"; then
    echo "Web na http://127.0.0.1/zabbix/ nefunguje, zkontrolujte apachectl -M a PHP" >&2
    exit 1
fi

log "Server a web běží, pokračuje configure-monitoring.sh"
