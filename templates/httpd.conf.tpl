# =====================================================================
#  phpserver tarafindan uretildi - BU DOSYAYI ELLE DUZENLEMEYIN.
#  Her "phpserver rebuild" / site ekleme / PHP degisikliginde yeniden yazilir.
#  Sablon: templates\httpd.conf.tpl
# =====================================================================

Define PSROOT "{{ROOT}}"
ServerRoot "{{ROOT}}/apache/current"
ServerName localhost
ServerAdmin admin@localhost

{{LISTEN}}

# --- Moduller --------------------------------------------------------
LoadModule access_compat_module modules/mod_access_compat.so
LoadModule actions_module modules/mod_actions.so
LoadModule alias_module modules/mod_alias.so
LoadModule allowmethods_module modules/mod_allowmethods.so
LoadModule auth_basic_module modules/mod_auth_basic.so
LoadModule authn_core_module modules/mod_authn_core.so
LoadModule authn_file_module modules/mod_authn_file.so
LoadModule authz_core_module modules/mod_authz_core.so
LoadModule authz_groupfile_module modules/mod_authz_groupfile.so
LoadModule authz_host_module modules/mod_authz_host.so
LoadModule authz_user_module modules/mod_authz_user.so
LoadModule autoindex_module modules/mod_autoindex.so
LoadModule deflate_module modules/mod_deflate.so
LoadModule dir_module modules/mod_dir.so
LoadModule env_module modules/mod_env.so
LoadModule expires_module modules/mod_expires.so
LoadModule filter_module modules/mod_filter.so
LoadModule headers_module modules/mod_headers.so
LoadModule http2_module modules/mod_http2.so
LoadModule log_config_module modules/mod_log_config.so
LoadModule mime_module modules/mod_mime.so
LoadModule negotiation_module modules/mod_negotiation.so
LoadModule proxy_module modules/mod_proxy.so
LoadModule proxy_http_module modules/mod_proxy_http.so
LoadModule proxy_wstunnel_module modules/mod_proxy_wstunnel.so
LoadModule rewrite_module modules/mod_rewrite.so
LoadModule setenvif_module modules/mod_setenvif.so
LoadModule socache_shmcb_module modules/mod_socache_shmcb.so
LoadModule ssl_module modules/mod_ssl.so
LoadModule fcgid_module modules/mod_fcgid.so

# --- Genel -----------------------------------------------------------
<Directory />
    AllowOverride None
    Require all denied
</Directory>

DirectoryIndex index.php index.html index.htm

<Files ".ht*">
    Require all denied
</Files>

ErrorLog "{{ROOT}}/logs/apache/error.log"
LogLevel warn
LogFormat "%h %l %u %t \"%r\" %>s %b \"%{Referer}i\" \"%{User-Agent}i\"" combined
LogFormat "%h %l %u %t \"%r\" %>s %b" common

TypesConfig conf/mime.types
AddType application/x-compress .Z
AddType application/x-gzip .gz .tgz
AddType application/wasm .wasm

# Windows icin onerilen ayarlar
EnableSendfile off
EnableMMAP off
AcceptFilter http none
AcceptFilter https none
ThreadsPerChild 150
MaxConnectionsPerChild 0
Timeout 600
KeepAlive On
LimitRequestBody 0

# --- SSL / HTTP2 -----------------------------------------------------
SSLRandomSeed startup builtin
SSLRandomSeed connect builtin
SSLSessionCache "shmcb:{{ROOT}}/tmp/ssl_scache(512000)"
SSLSessionCacheTimeout 300
SSLProtocol all -SSLv3 -TLSv1 -TLSv1.1
Protocols h2 http/1.1

# --- PHP (mod_fcgid + php-cgi) ---------------------------------------
# Her vhost kendi FcgidWrapper satiri ile istedigi PHP surumunu secer.
FcgidIOTimeout 600
FcgidConnectTimeout 30
FcgidBusyTimeout 600
FcgidIdleTimeout 600
FcgidProcessLifeTime 3600
FcgidMaxRequestLen 1073741824
FcgidMaxRequestsPerProcess 1000
FcgidMaxProcessesPerClass 16
FcgidMinProcessesPerClass 0
FcgidOutputBufferSize 0
FcgidPassHeader Authorization
FcgidInitialEnv SystemRoot "{{SYSTEMROOT}}"
FcgidInitialEnv SystemDrive "C:"
FcgidInitialEnv TEMP "{{ROOT}}/tmp"
FcgidInitialEnv TMP "{{ROOT}}/tmp"
FcgidInitialEnv PHP_FCGI_MAX_REQUESTS 10000

# --- Kullanici ayarlari ----------------------------------------------
# Kendi ayarlariniz: config\apache\custom.conf (panel: Araclar > Yapilandirma).
# Buradan sonra yuklendigi icin yukaridaki degerleri gecersiz kilabilir.
IncludeOptional "{{ROOT}}/config/apache/custom.conf"

# custom.conf icinde "Define PHPSERVER_NO_ACCESS_LOG" varsa erisim loglari yazilmaz
<IfDefine !PHPSERVER_NO_ACCESS_LOG>
    CustomLog "{{ROOT}}/logs/apache/access.log" common
</IfDefine>

# --- Siteler ---------------------------------------------------------
IncludeOptional "{{ROOT}}/generated/apache/sites/*.conf"
