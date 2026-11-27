#!/usr/bin/env bash
# Založení hostů přes Zabbix API: místní Debian a sposdk.cz (TLS certifikát).
# Opakované spuštění nic nemaže, existující věci přeskočí.
set -euo pipefail

API_URL="http://127.0.0.1/zabbix/api_jsonrpc.php"
SECRET_DIR="/root/zabbix-secrets"
ADMIN_FILE="$SECRET_DIR/admin-password"
EXPORT_FILE="/tmp/sposdk.cz_hosts.yaml"
LOCAL_HOST="$(hostname -s)"
LOCAL_TEMPLATE="Linux by Zabbix agent"
CERT_TEMPLATE="Website certificate by Zabbix agent 2"
GROUP_NAME="SPOS Lab"
TOKEN=""

log() { printf '\n==> %s\n' "$*"; }
die() { echo "$*" >&2; exit 1; }

# api <metoda> <params-json>  ->  vypíše .result jako JSON
api() {
    local body resp
    local headers=(-H 'Content-Type: application/json-rpc')
    if [ -n "$TOKEN" ]; then headers+=(-H "Authorization: Bearer $TOKEN"); fi
    body=$(jq -nc --arg m "$1" --argjson p "$2" '{jsonrpc:"2.0",method:$m,params:$p,id:1}')
    resp=$(curl -fsS "${headers[@]}" -d "$body" "$API_URL") || return 1
    if jq -e 'has("error")' <<<"$resp" >/dev/null; then
        echo "API chyba ($1): $(jq -c .error <<<"$resp")" >&2
        return 1
    fi
    jq -c '.result' <<<"$resp"
}

[ -f "$EXPORT_FILE" ] || die "Chybí $EXPORT_FILE (file provisioner ve Vagrantfile)"

log "Čekání na Zabbix API"
version=""
for _ in $(seq 1 60); do
    if version=$(api apiinfo.version '{}' 2>/dev/null); then break; fi
    sleep 2
done
[ -n "$version" ] || die "Zabbix API není dostupné"
version=$(jq -r . <<<"$version")
case "$version" in 8.0.*) echo "Zabbix API verze $version" ;; *) die "Očekáváno Zabbix 8.0, nalezeno $version" ;; esac

log "Přihlášení"
login() {
    TOKEN=$(api user.login "$(jq -nc --arg p "$1" '{username:"Admin",password:$p}')" | jq -r .) || return 1
}
CURRENT_PW=""
candidates=()
if [ -s "$ADMIN_FILE" ]; then candidates+=("$(cat "$ADMIN_FILE")"); fi
candidates+=("zabbix")
for pw in "${candidates[@]}"; do
    if login "$pw" 2>/dev/null; then CURRENT_PW="$pw"; break; fi
done
[ -n "$CURRENT_PW" ] || die "Přihlášení Admin selhalo (heslo v $ADMIN_FILE ani výchozí nesedí)"

log "Skupina $GROUP_NAME"
group_id=$(api hostgroup.get "$(jq -nc --arg n "$GROUP_NAME" '{filter:{name:[$n]},output:["groupid"]}')" | jq -r '.[0].groupid // empty')
if [ -z "$group_id" ]; then
    group_id=$(api hostgroup.create "$(jq -nc --arg n "$GROUP_NAME" '{name:$n}')" | jq -r '.groupids[0]')
fi

log "Místní host $LOCAL_HOST"
tpl_id=$(api template.get "$(jq -nc --arg n "$LOCAL_TEMPLATE" '{filter:{host:[$n]},output:["templateid"]}')" | jq -r '.[0].templateid // empty')
[ -n "$tpl_id" ] || die "Šablona '$LOCAL_TEMPLATE' neexistuje"
existing=$(api host.get "$(jq -nc --arg n "$LOCAL_HOST" '{filter:{host:[$n]},output:["hostid"]}')" | jq -r '.[0].hostid // empty')
if [ -z "$existing" ]; then
    api host.create "$(jq -nc --arg n "$LOCAL_HOST" --arg g "$group_id" --arg t "$tpl_id" '{
        host:$n, groups:[{groupid:$g}], templates:[{templateid:$t}],
        interfaces:[{type:1,main:1,useip:1,ip:"127.0.0.1",dns:"",port:"10050"}]}')" >/dev/null
    echo "Host $LOCAL_HOST vytvořen"
else
    echo "Host $LOCAL_HOST už existuje"
fi

log "Host sposdk.cz (import exportu)"
cert_tpl=$(api template.get "$(jq -nc --arg n "$CERT_TEMPLATE" '{filter:{host:[$n]},output:["templateid"]}')" | jq -r '.[0].templateid // empty')
[ -n "$cert_tpl" ] || die "Šablona '$CERT_TEMPLATE' neexistuje, upravte export podle šablon v Zabbixu 8.0"
cert_host=$(api host.get '{"filter":{"host":["sposdk.cz"]},"output":["hostid"]}' | jq -r '.[0].hostid // empty')
if [ -z "$cert_host" ]; then
    api configuration.import "$(jq -nc --rawfile s "$EXPORT_FILE" '{
        format:"yaml", source:$s,
        rules:{host_groups:{createMissing:true,updateExisting:false},
               hosts:{createMissing:true,updateExisting:false}}}')" >/dev/null
    echo "Host sposdk.cz naimportován"
else
    echo "Host sposdk.cz už existuje"
fi

# Heslo Admin: při prvním běhu náhodné, uložené jen ve VM (root)
if [ ! -s "$ADMIN_FILE" ]; then
    log "Nastavení náhodného hesla pro Admin"
    new_pw=$(openssl rand -hex 16)
    admin_id=$(api user.get '{"filter":{"username":["Admin"]},"output":["userid"]}' | jq -r '.[0].userid // empty')
    [ -n "$admin_id" ] || die "Uživatel Admin nenalezen"
    api user.update "$(jq -nc --arg id "$admin_id" --arg n "$new_pw" --arg c "$CURRENT_PW" '{userid:$id,passwd:$n,current_passwd:$c}')" >/dev/null
    (umask 077; printf '%s\n' "$new_pw" > "$ADMIN_FILE")
fi

log "Hotovo"
echo "Web: http://127.0.0.1:8080/  (v hostiteli)"
echo "Heslo Admin: sudo cat $ADMIN_FILE"
for svc in mariadb zabbix-server zabbix-agent2 apache2; do
    printf '%-14s %s\n' "$svc" "$(systemctl is-active "$svc")"
done
