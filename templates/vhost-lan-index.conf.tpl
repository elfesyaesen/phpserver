# Yerel ag paylasimi: paylasilan sitelerin listesi ve CA sertifikasi indirme sayfasi (http://<IP>:{{LAN_PORT}})
# phpserver tarafindan uretildi - elle duzenlemeyin.

<VirtualHost *:{{LAN_PORT}}>
    ServerName lan-index
    DocumentRoot "{{ROOT}}/www-lan"
    <Directory "{{ROOT}}/www-lan">
        Options -Indexes +ExecCGI
        AllowOverride None
        Require all granted
        AddHandler fcgid-script .php
        FcgidWrapper "{{PHP_CGI}}" .php
        DirectoryIndex index.php
    </Directory>
    <Files "phpserver-ca.crt">
        ForceType application/x-x509-ca-cert
        Header set Content-Disposition "attachment; filename=phpserver-ca.crt"
    </Files>
</VirtualHost>
