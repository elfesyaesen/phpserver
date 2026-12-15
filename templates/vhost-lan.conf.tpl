
# {{DOMAIN}} yerel ag paylasimi (HTTP): http://<bilgisayarin IP'si>:{{LAN_PORT}}
# Varsayilan: duz HTTP. Diger cihazlarda sertifika uyarisi cikmaz. HTTPS gerekiyorsa
# (kamera, konum, PWA) site icin HTTPS secilir: vhost-lan-https.conf.tpl
<VirtualHost *:{{LAN_PORT}}>
    ServerName {{DOMAIN}}
    DocumentRoot "{{DOCROOT}}"

    <Directory "{{DOCROOT}}">
        Options Indexes FollowSymLinks ExecCGI
        AllowOverride All
        Require all granted
        AddHandler fcgid-script .php
        FcgidWrapper "{{PHP_CGI}}" .php
    </Directory>

    ErrorLog  "{{ROOT}}/logs/sites/{{NAME}}-error.log"
    <IfDefine !PHPSERVER_NO_ACCESS_LOG>
        CustomLog "{{ROOT}}/logs/sites/{{NAME}}-access.log" combined
    </IfDefine>

    # Siteye ozel ayarlar: config\apache\sites\{{NAME}}.conf
    IncludeOptional "{{ROOT}}/config/apache/sites/{{NAME}}.conf"
</VirtualHost>