# WordPress (Apache) with a few extra PHP extensions and Apache modules.
# Pin the base so builds are reproducible; bump deliberately.
ARG WORDPRESS_TAG=7.1-php8.5-apache
FROM wordpress:${WORDPRESS_TAG}

# Builds the extensions and removes their build dependencies afterwards,
# so no -dev packages end up in the final image.
COPY --from=mlocati/php-extension-installer:2 /usr/bin/install-php-extensions /usr/local/bin/

RUN a2enmod headers ext_filter \
    && install-php-extensions tidy soap redis brotli \
    && rm -rf /tmp/* /var/lib/apt/lists/*

# Apache prefork limits. Debian's default (MaxRequestWorkers 150) lets a crawler
# wave start well over 100 mod_php workers and exhaust the host's RAM. Apache
# resolves ${VAR} from the environment at startup, so every value can be
# overridden per container; rough RAM need: MaxRequestWorkers x ~60 MB.
ENV APACHE_START_SERVERS=2 \
    APACHE_MIN_SPARE=2 \
    APACHE_MAX_SPARE=5 \
    APACHE_MAX_WORKERS=20 \
    APACHE_MAX_CONN_PER_CHILD=500

RUN { \
      echo '<IfModule mpm_prefork_module>'; \
      echo '    StartServers            ${APACHE_START_SERVERS}'; \
      echo '    MinSpareServers         ${APACHE_MIN_SPARE}'; \
      echo '    MaxSpareServers         ${APACHE_MAX_SPARE}'; \
      echo '    MaxRequestWorkers       ${APACHE_MAX_WORKERS}'; \
      echo '    MaxConnectionsPerChild  ${APACHE_MAX_CONN_PER_CHILD}'; \
      echo '</IfModule>'; \
    } > /etc/apache2/mods-available/mpm_prefork.conf

LABEL org.opencontainers.image.title="wordpress-apache-php-fix" \
      org.opencontainers.image.description="WordPress Apache image with tidy, soap, redis and brotli" \
      org.opencontainers.image.licenses="GPL-3.0"
