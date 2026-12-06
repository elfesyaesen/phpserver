# phpserver tarafindan uretildi (MariaDB {{BRANCH}}) - elle duzenlemeyin.
# Kendi ayarlariniz icin: {{CUSTOM}}

[mysqld]
basedir="{{BASEDIR}}"
datadir="{{DATADIR}}"
port={{PORT}}
bind-address={{BIND}}
character-set-server=utf8mb4
max_allowed_packet=256M
max_connections=200
innodb_buffer_pool_size=256M
log-error="{{ROOT}}/logs/mariadb/mariadb-{{BRANCH}}.err"

[client]
port={{PORT}}
default-character-set=utf8mb4

!include {{CUSTOM}}
