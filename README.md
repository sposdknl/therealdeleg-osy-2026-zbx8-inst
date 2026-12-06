# Samostatná práce: Instalace Zabbixu 8.0 LTS

![Titulní ilustrace s logy Zabbix, Vagrant a Debian nad virtuálním serverem](Images/kvintsencni-install-zabbixu-nino.png)


novy readme, budu to predelavat a upravovat podel stareho
---
Vagrant vytvoří virtuální stroj s Debianem 13 (`bento/debian-13`, VirtualBox) a shell skripty v něm automaticky nainstalují **Zabbix server 8.0 LTS** s databází **MariaDB**, webovým rozhraním na **Apache** a **Zabbix Agentem 2**. Ve VM se nic neinstaluje ručně, vše běží jako Vagrant provisioning po `vagrant up`.
 
> Hodnoty v hranatých závorkách `[...]` doplňte až po úspěšném `vagrant up`, ať se v README nic netvrdí dopředu.
 
## Předpoklady
 
- Vagrant a VirtualBox na hostiteli
- internet (balíčky Debianu a oficiální repozitář Zabbixu)
- volné porty `8080` a `2206` na `127.0.0.1` hostitele
- 2 CPU a 2 GB volné RAM pro VM
## Postup práce
 
1. Vyšel jsem z ukázky ze zadání (starší řešení pro Zabbix 7.0) a upravil ho pro Zabbix 8.0: větší VM (2 CPU, 2 GB RAM), hostname, přesměrování portů jen na `127.0.0.1`, hesla se vytvářejí až ve VM.
2. `install-zabbix-server.sh` přidá oficiální repozitář Zabbix 8.0, nainstaluje MariaDB, Zabbix server, frontend, Apache a Agent 2, naimportuje databázi a spustí služby.
3. `configure-monitoring.sh` přes Zabbix API založí místní host a importuje host `sposdk.cz` pro kontrolu TLS certifikátu.
## Spuštění
 
```sh
vagrant validate
vagrant up          # vytvoří VM a provede instalaci, první běh trvá několik minut
vagrant ssh         # přihlášení do VM
vagrant provision   # znovu provede skripty, existující databáze se nemaže
vagrant destroy -f  # smazání VM
```
 
Web je na **http://127.0.0.1:8080/** (přesměruje na `/zabbix/`). Je dostupný jen z hostitelského `127.0.0.1`, přesměrování SSH (`2206`) je také omezeno na loopback.
 
## Hesla
 
V Gitu ani v README žádné heslo není.
 
- **Heslo databáze** se při prvním provisioningu vygeneruje ve VM (`openssl rand -hex 24`) do `/root/zabbix-secrets/db-password` s právy `600`. Odtud se zapíše do `zabbix_server.conf` a `zabbix.conf.php`. Při SQL příkazech se nepředává na příkazové řádce, skript se do MariaDB přihlašuje jako root přes unix socket.
- **Heslo účtu `Admin`** se při provisioningu změní z výchozího a uloží do `/root/zabbix-secrets/admin-password` (`600`). Hodnota se bere z proměnné prostředí hostitele `ZBX_ADMIN_PASSWORD`, kterou `Vagrantfile` předá skriptu. Pokud proměnná není nastavená, vygeneruje se náhodné heslo. Na konci provisioningu se vypíše řádek `Přihlášení: Admin / ...`, ten nepatří do snímků ani do README.
```powershell
# PowerShell
$env:ZBX_ADMIN_PASSWORD = "zvolene-heslo"; vagrant up
```
 
```sh
# Linux / macOS
ZBX_ADMIN_PASSWORD=zvolene-heslo vagrant up
```
 
  Bez proměnné heslo zobrazíte příkazem:
 
```sh
vagrant ssh -c 'sudo cat /root/zabbix-secrets/admin-password'
```
 
Přihlášení na webu: uživatel `Admin` a toto heslo. Při `vagrant destroy` hesla zanikají spolu s VM.
 
## Co dělají skripty
 
| Soubor | Účel |
| --- | --- |
| `Vagrantfile` | VM Debian 13, 2 CPU, 2 GB RAM, hostname `therealdeleg-zbx8`, přesměrování portů, provisioning |
| `install-zabbix-server.sh` | repozitář Zabbix 8.0, MariaDB, balíčky, import schématu, konfigurace, `zabbix.conf.php`, služby |
| `configure-monitoring.sh` | přes Zabbix API založí místní host a host `sposdk.cz`, nastaví heslo `Admin` |
| `Zabbix/export/sposdk.cz_hosts.yaml` | export hosta `sposdk.cz` ze zadání |
| `.gitignore`, `.gitattributes` | vynechání `.vagrant/`, konce řádků LF u skriptů |
 
Skripty končí nenulovým kódem při chybě (`set -euo pipefail` a vlastní kontroly). Export se do VM nahrává pomocí Vagrant `file` provisioneru, takže instalace nepotřebuje sdílenou složku `/vagrant`.
 
### Instalace Zabbixu
 
1. Stáhne se balíček `zabbix-release` z `repo.zabbix.com/zabbix/8.0/release/debian/...` a přidá se oficiální repozitář. Skript ověří, že kandidát balíčku `zabbix-server-mysql` je verze 8.0, a nepoužije balíčky z Debianu.
2. Nainstaluje se `mariadb-server`, vznikne databáze `zabbix` (`utf8mb4`, collation `utf8mb4_bin`) a uživatel `zabbix` s právy jen na tuto databázi.
3. Nainstalují se `zabbix-server-mysql`, `zabbix-frontend-php`, `zabbix-apache-conf`, `zabbix-sql-scripts` a `zabbix-agent2`.
4. Schéma se naimportuje jen tehdy, když v databázi chybí tabulka `dbversion`, při `vagrant provision` se import neopakuje.
5. Do `zabbix_server.conf` se zapíše připojení k databázi, agent má `Server=127.0.0.1`, `ServerActive=127.0.0.1` a `Hostname` podle hostname VM, takže monitoruje místní server.
6. Vytvoří se `/etc/zabbix/web/zabbix.conf.php`, PHP wizard se neprochází. Název serveru v záhlaví webu je **therealdeleg · Zabbix 8 LTS** (proměnná `ZBX_SERVER_NAME` na začátku skriptu).
7. Povolí a spustí se `mariadb`, `zabbix-server`, `zabbix-agent2` a `apache2`. Skript nakonec zkontroluje, že běží a že web vrací stránku Zabbixu.
### Monitoring
 
`configure-monitoring.sh` čeká na Zabbix API, ověří verzi 8.0 a pak (jen když věc ještě neexistuje):
 
- vytvoří skupinu `SPOS Lab`,
- vytvoří host podle hostname VM s rozhraním agenta `127.0.0.1:10050` a šablonou **Linux by Zabbix agent** (funguje s Agentem 2),
- naimportuje host `sposdk.cz` z `Zabbix/export/sposdk.cz_hosts.yaml` se šablonou **Website certificate by Zabbix agent 2**, kterou vyhodnocuje lokální Agent 2.
 
## Ověření
 
Ve VM (`vagrant ssh`):
 
```sh
systemctl is-active mariadb zabbix-server zabbix-agent2 apache2
systemctl status zabbix-server --no-pager
zabbix_server -V | head -1
zabbix_agent2 -V | head -1
sudo zabbix_agent2 -t agent.ping
```
 
Na hostiteli:
 
1. Otevřít **http://127.0.0.1:8080/**, v záhlaví je název serveru.
2. **Data collection → Hosts**: host `therealdeleg-zbx8` má zelenou ikonu ZBX, host `sposdk.cz` také.
3. **Monitoring → Latest data**: vybrat místní host a ověřit aktuální hodnoty z agenta.
4. **Monitoring → Latest data**: vybrat host `sposdk.cz` a ověřit hodnoty TLS/SSL certifikátu `https://sposdk.cz`. Položky se naplní až po prvním sběru, může to trvat několik minut.
 
## Snímky obrazovky (`Images/`)
 
| Soubor | Obsah |
| --- | --- |
| `Images/[soubor-web].png` | web s názvem serveru |
| `Images/[soubor-host].png` | dostupný místní host |
| `Images/[soubor-data].png` | Latest data místního hosta |
| `Images/[soubor-cert].png` | Latest data hosta `sposdk.cz` (certifikát) |
| `Images/[soubor-sluzby].png` | výstup `systemctl is-active` |
 
Na snímcích nesmí být hesla.
 
## Řešení potíží
 
- **Git varuje `LF will be replaced by CRLF`**: jen upozornění kvůli `core.autocrlf` na Windows. V repozitáři zůstávají konce LF, `.gitattributes` (`*.sh text eol=lf`) to hlídá i po novém klonu. Stav ověříte `git ls-files --eol`.
- **Nelze stáhnout `zabbix-release`**: skript zkouší dva názvy balíčku. Aktuální adresu zkontrolujte na zabbix.com/download (Zabbix 8.0, Debian 13, MySQL, Apache) a upravte `REPO_BASE` nebo `REPO_DEBS` v `install-zabbix-server.sh`.
- **Kandidát `zabbix-server-mysql` není 8.0**: repozitář se nepřidal, zkontrolujte `/etc/apt/sources.list.d/zabbix.list` a `apt-cache policy zabbix-server-mysql`.
- **Nenalezen `server.sql.gz`**: cesta se v balíčku mění mezi verzemi, skript zkouší `/usr/share/zabbix/sql-scripts/` i `/usr/share/zabbix-sql-scripts/`. Zkontrolujte `dpkg -L zabbix-sql-scripts`.
- **Web nefunguje**: `sudo apachectl configtest`, `sudo apachectl -M | grep -i php`, `sudo tail /var/log/apache2/error.log`.
- **Server neběží**: `sudo tail /var/log/zabbix/zabbix_server.log`, nejčastěji špatné heslo v `zabbix_server.conf`.
- **Přihlášení `Admin` nejde**: heslo je v `/root/zabbix-secrets/admin-password` (nebo je to hodnota `ZBX_ADMIN_PASSWORD`), ne výchozí `zabbix`. Zabbix může odmítnout příliš slabé heslo, pak provisioning skončí chybou z API a stačí zvolit delší heslo.
- **Host `sposdk.cz` nemá data**: VM potřebuje přístup na `sposdk.cz:443`, ověřte `sudo zabbix_agent2 -t 'web.certificate.get[sposdk.cz,443]'`.
- **Port 8080 nebo 2206 je obsazený**: změňte `host:` ve `Vagrantfile`.
- **Málo paměti na hostiteli**: RAM lze snížit v `v.memory`, ale pod 2 GB nesplňuje zadání, změnu zdůvodněte zde.
