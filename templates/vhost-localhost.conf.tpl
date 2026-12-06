# localhost -> phpserver karsilama sayfasi (PHP {{PHP}})
# Ilk vhost olmalidir; taninmayan alan adlari buraya duser.

<VirtualHost *:{{HTTP_PORT}}>
    ServerName localhost
    DocumentRoot "{{ROOT}}/www"
    <Directory "{{ROOT}}/www">
        Options Indexes FollowSymLinks ExecCGI
        AllowOverride All
        Require all granted
        AddHandler fcgid-script .php
        FcgidWrapper "{{PHP_CGI}}" .php
    </Directory>
</VirtualHost>

<VirtualHost *:{{HTTPS_PORT}}>
    ServerName localhost
    DocumentRoot "{{ROOT}}/www"
    SSLEngine on
    SSLCertificateFile    "{{ROOT}}/ssl/localhost.pem"
    SSLCertificateKeyFile "{{ROOT}}/ssl/localhost-key.pem"
    <Directory "{{ROOT}}/www">
        Options Indexes FollowSymLinks ExecCGI
        AllowOverride All
        Require all granted
        AddHandler fcgid-script .php
        FcgidWrapper "{{PHP_CGI}}" .php
    </Directory>
</VirtualHost>
