# WordPress Docker (single site)

> **Where this repository lives:** the main repository is on my own Forgejo at
> [git.mqit.de/mmilesmm/wordpress-docker](https://git.mqit.de/mmilesmm/wordpress-docker).
> Development, CI and the Docker Hub builds happen there, and every change is mirrored
> automatically to [GitHub](https://github.com/MMilesMM/wordpress-docker), so you will
> always find the complete code on both. The GitHub copy is overwritten by the mirror,
> so changes are not merged there directly: issues and pull requests on GitHub are
> welcome, and I apply accepted changes in the main repository.

A WordPress image with a few more PHP modules than the [official image](https://hub.docker.com/_/wordpress), plus a ready-to-use Docker Compose setup for **one** WordPress site with its own MariaDB and Redis.

Image: [`mmilesmm/wordpress-apache-php-fix`](https://hub.docker.com/r/mmilesmm/wordpress-apache-php-fix)

## What's in the image

Based on the pinned official `wordpress:7.1-php8.5-apache`, plus:

- Apache modules: `headers`, `ext_filter`
- PHP extensions: `tidy`, `soap`, `redis`, `brotli`
- Apache prefork limits that fit a container (20 workers instead of Debian's 150), configurable via environment variables, see [Memory and load](#memory-and-load)

## Quick start

```bash
mkdir wordpress && cd wordpress
for f in docker-compose.yml wordpress.ini env.example; do
  curl -fsSLO https://raw.githubusercontent.com/MMilesMM/wordpress-docker/main/$f
done

cp env.example .env
# fill in the passwords, e.g. with: openssl rand -hex 24
nano .env

docker compose up -d
```

WordPress listens on `127.0.0.1:${WEB_PORT}` (default 3000, see [Reverse proxy on another server](#reverse-proxy-on-another-server)). Put a reverse proxy with TLS in front of it, e.g. Caddy:

```caddy
example.com {
    encode zstd gzip
    reverse_proxy 127.0.0.1:3000
}
```

HTTPS (`X-Forwarded-Proto`) and the client IP (`X-Forwarded-For`) from the proxy are detected automatically.

## `.env`

| Variable | Required | Purpose |
| --- | --- | --- |
| `MARIADB_ROOT_PASSWORD` | yes | MariaDB root password (stays in the `db` container) |
| `MYSQL_USER` / `MYSQL_PASSWORD` | yes | database user for WordPress |
| `REDIS_PASSWORD` | yes | Redis password, also passed to WordPress |
| `WEB_PORT` | no (3000) | localhost port |
| `WORDPRESS_IMAGE` | no | defaults to `mmilesmm/wordpress-apache-php-fix:5.5.0` |
| `MARIADB_VERSION` / `REDIS_VERSION` | no | default `12.3` / `7.4-alpine` |
| `REDIS_MAXMEMORY` | no (128mb) | Redis memory limit |
| `TZ` | no | default `Europe/Berlin` |
| `BIND_ADDRESS` | no (127.0.0.1) | address the WordPress port is published on |
| `WP_TRUSTED_PROXIES` | no (private networks) | space-separated proxy IPs/CIDRs allowed to set `X-Forwarded-*`; set it if `BIND_ADDRESS` is not 127.0.0.1 |
| `WP_AUTO_UPDATE_EXTENSIONS` | no (false) | `true` = automatic updates for all plugins and themes |
| `APACHE_MAX_WORKERS` | no (20) | max. parallel Apache/PHP workers, see [Memory and load](#memory-and-load) |
| `WP_MEM_LIMIT` | no (1536m) | RAM limit of the WordPress container |
| `DOCKER_MTU` | no (1500) | MTU of the Docker network, see below |

## Redis object cache

Redis is ready to use. Install and enable the [Redis Object Cache](https://wordpress.org/plugins/redis-cache/) plugin in WordPress, the connection settings (`WP_REDIS_HOST`, `WP_REDIS_PASSWORD`) are already defined. Redis runs as a pure cache: password protected, limited memory with LRU eviction, no persistence.

## PHP settings

`wordpress.ini` is mounted read-only into the container. Defaults: 256M memory per request, 2048M uploads, 300 s execution time, opcache enabled. Adjust it and run `docker compose restart wordpress`.

## Memory and load

Apache runs with `mpm_prefork` and mod_php: every parallel request is a separate process with its own PHP, typically 25–180 MB (about 60 MB on average). Debian's default of 150 workers plus a 512M PHP limit let a single aggressive crawler on uncached pages start over 100 workers and push the whole host into the OOM killer, taking the database and other services with it.

Since 5.5.0 there are two limits:

- `APACHE_MAX_WORKERS` (default 20) caps the parallel PHP requests. Further requests wait in Apache's queue instead of starting new processes.
- `WP_MEM_LIMIT` (default `1536m`) is a hard RAM limit for the WordPress container. If it is still exceeded, only an Apache worker in this container is killed, not the host's services. The container gets no swap (`memswap_limit` = `mem_limit`), so it does not slow down by swapping or use up the swap the host keeps for its other services.

Rule of thumb: `APACHE_MAX_WORKERS` × ~60 MB + ~300 MB (opcache, parent process) should stay below `WP_MEM_LIMIT`. Heavy themes or page builders need more per worker; check with `docker stats` under load. For a site with more traffic and enough RAM e.g.:

```
APACHE_MAX_WORKERS=30
WP_MEM_LIMIT=2560m
```

The other prefork values can be set the same way if needed (`APACHE_START_SERVERS` 2, `APACHE_MIN_SPARE` 2, `APACHE_MAX_SPARE` 5, `APACHE_MAX_CONN_PER_CHILD` 500); add them to the `environment:` of the `wordpress` service.

**Use a page cache.** Limits only protect the server; with crawler waves the site still gets slow if every page goes through PHP. A page-cache plugin such as [WP Super Cache](https://wordpress.org/plugins/wp-super-cache/) or [Cache Enabler](https://wordpress.org/plugins/cache-enabler/) serves most pages as static files. Block abusive crawlers at the reverse proxy (user agent or IP).

## Reverse proxy on another server

By default the WordPress port is bound to `127.0.0.1`, so only a proxy on the same host can reach it. If the proxy (e.g. Nginx Proxy Manager) runs on another server, set in `.env`:

```
BIND_ADDRESS=10.0.0.10          # private IP of this host (avoid 0.0.0.0 on a public interface)
WP_TRUSTED_PROXIES=10.0.0.5     # IP(s)/CIDRs of the proxy, space-separated
```

`WP_TRUSTED_PROXIES` matters. The official WordPress image trusts `X-Forwarded-For`/`-Proto` from all private networks (10/8, 172.16/12, 192.168/16). Once the port is reachable from the LAN, anyone there could fake HTTPS or the client IP. With the list set, Apache (`mod_remoteip`) accepts the headers only from those addresses; for everyone else HTTPS and the client IP are taken from the real connection. Also restrict the port with a firewall to the proxy.

The address to enter is the one the proxy connects *from*, as seen by this host (NAT can change it). Check it with `docker compose logs --tail 20 wordpress` after setting `WP_TRUSTED_PROXIES` to something unrelated: the first column then shows the proxy's address.

Apply with `docker compose up -d`.

## Slow admin / timeouts to external servers (MTU)

If the host's network MTU is smaller than 1500 (common on OpenStack clouds: 1450), large packets from the containers get dropped. TCP connects, but the TLS handshake hangs, so WordPress runs into `cURL error 28: Connection timed out` for update checks and license servers, and the admin becomes very slow. The frontend stays fast, especially with a page cache.

Check the host MTU with `ip link`. If it is below 1500, set it in `.env` and recreate the network:

```bash
echo DOCKER_MTU=1450 >> .env
docker compose down && docker compose up -d
```

## Security

- The MariaDB root password is only given to the `db` container, not to WordPress, and root can only log in from inside that container.
- MariaDB and Redis are not published on the host; WordPress is bound to `127.0.0.1` unless `BIND_ADDRESS` says otherwise.
- `DISALLOW_FILE_EDIT` disables the theme/plugin editor in the dashboard.
- `.env`, `db/`, `redis/` and `wordpress_data/` are ignored by Git.

## Backup

```bash
docker compose exec -T db sh -c 'mariadb-dump -uroot -p"$MARIADB_ROOT_PASSWORD" --single-transaction --databases wordpress' | gzip > wordpress-$(date +%F).sql.gz
tar -czf wordpress_data-$(date +%F).tar.gz wordpress_data
```

## Upgrading from an older version of this compose file

- Add `REDIS_PASSWORD` to your `.env` (it is now required).
- The WordPress container no longer reads the whole `.env`; only the variables above are used.
- MariaDB moves from 12.1 to 12.3 LTS automatically (`MARIADB_AUTO_UPGRADE`).
- `MARIADB_ROOT_HOST=localhost` only applies to new databases. To remove network access for root on an existing one:
  ```bash
  docker compose exec db sh -c 'mariadb -uroot -p"$MARIADB_ROOT_PASSWORD" -e "DROP USER IF EXISTS root@\"%\""'
  ```
  (check first that `root@localhost` exists: `SELECT User,Host FROM mysql.user;`)
- The image is pinned to a version tag instead of `latest`.

### To 5.5.0 (memory limits)

- Take over the new `docker-compose.yml` (`mem_limit`, `memswap_limit` and `APACHE_MAX_WORKERS` in the `wordpress` service) and set the image tag to `5.5.0`.
- `wordpress.ini` is your own copy and is not updated automatically: lower `memory_limit` to `256M` there unless a plugin really needs more. 512M multiplied by many workers is the actual risk.
- Check the new defaults against the host: `docker stats` shows the container's usage. Raise `WP_MEM_LIMIT` and `APACHE_MAX_WORKERS` together if the site needs more.
- Apply with `docker compose up -d`.

## Building the image yourself

```bash
docker build -t mmilesmm/wordpress-apache-php-fix:dev .
# other base: --build-arg WORDPRESS_TAG=7.1-php8.4-apache
```

## CI

The image is built on the Forgejo runner of the main repository (see above) with kaniko and pushed to Docker Hub. The workflows are in `.forgejo/workflows/`; `.github/workflows/` only runs a test build on GitHub.

| Trigger | Tags |
| --- | --- |
| push to `main` changing the Dockerfile, weekly (Mon 04:23), manual | `latest`, `sha-<short>` |
| git tag `v5.5.0` | `5.5.0`, `5.5`, `latest` |

## License

GPL-3.0
