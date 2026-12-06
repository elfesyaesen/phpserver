# {{DOMAIN}}  ->  {{DOCROOT}}   (PHP {{PHP}})
# phpserver tarafindan uretildi - elle duzenlemeyin.

<VirtualHost *:{{HTTP_PORT}}>
    ServerName {{DOMAIN}}
    ServerAlias www.{{DOMAIN}}
    Redirect permanent / https://{{DOMAIN}}{{HTTPS_SUFFIX}}/
</VirtualHost>

<VirtualHost *:{{HTTPS_PORT}}>
    ServerName {{DOMAIN}}
    ServerAlias www.{{DOMAIN}}
    DocumentRoot "{{DOCROOT}}"

    SSLEngine on
    SSLCertificateFile    "{{ROOT}}/ssl/{{DOMAIN}}.pem"
    SSLCertificateKeyFile "{{ROOT}}/ssl/{{DOMAIN}}-key.pem"

    <Directory "{{DOCROOT}}">
        Options Indexes FollowSymLinks ExecCGI
        AllowOverride All
        Require all granted
        AddHandler fcgid-script .php
        FcgidWrapper "{{PHP_CGI}}" .php
    </Directory>

    ErrorLog  "{{ROOT}}/logs/sites/{{NAME}}-error.log"
    CustomLog "{{ROOT}}/logs/sites/{{NAME}}-access.log" combined
</VirtualHost>
