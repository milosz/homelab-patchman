# patchman-docker

Unofficial Docker Compose deployment for [Patchman](https://github.com/furlongm/patchman), a Linux patch status monitor.

## Quick start

Requires Docker Engine 24+, Docker Compose 2.23.1+, GNU Make, Git and OpenSSL.

1. Clone this repository and execute `make init`.
2. In `.env`, set `SECRET_KEY`, `POSTGRES_APP_PASSWORD` and `POSTGRES_ADMIN_PASSWORD`. Generate a separate value for each with `openssl rand -hex 32`.
3. Set `ADMIN_USER` and `ADMIN_EMAIL` in `.env` if needed. Leave `ADMIN_PASSWORD` empty to enter it interactively later.
4. Run `make up`, then `make create-admin`.
5. Sign in to Patchman at [http://127.0.0.1:8080](http://127.0.0.1:8080).

The [Angie console](http://127.0.0.1:8081/console/), [Angie status API](http://127.0.0.1:8081/status/) and [Flower](http://127.0.0.1:8082/) require Basic Auth. To enable access, set `PROXY_ADMIN_USER` and `PROXY_ADMIN_PASSWORD_HASH` in `.env`. Generate the hash with `openssl passwd -6` and put it in single quotes, as in `PROXY_ADMIN_PASSWORD_HASH='$6$jMNCdD.H...'`. If the stack is already running, apply the change with `docker compose up -d --no-deps --force-recreate patchman-proxy`.

See [.env.sample](.env.sample) for configuration.

## LAN access

For access from other devices on your LAN, use a reverse proxy or load balancer with TLS and a certificate trusted by your clients. Keep ports bound to localhost. Run the proxy on the same host and forward HTTPS traffic to `http://127.0.0.1:8080`, preserving the original `Host` header.

Set `PATCHMAN_ALLOWED_HOSTS=patchman.example.com` and `PATCHMAN_CSRF_TRUSTED_ORIGINS=https://patchman.example.com` in `.env`, using your own hostname, then run `make up`.

## Command list

```
$ make help
  help             List common commands.
  init             Create .env from the sample if it is missing.
  build            Fetch the configured tag and build the image.
  up               Start the stack and build the image if it is missing.
  rebuild          Rebuild the image and restart the stack.
  down             Stop the stack and keep named volumes.
  validate         Validate the local Compose configuration.
  check            Check the running web app through Angie.
  test             Build and test a fresh stack, then remove its containers and volumes.
  backup           Dump the application database to FILE or a timestamped .sql.gz.
  restore          Import a .sql or .sql.gz backup into the running PostgreSQL service.
  upgrade          Set PATCHMAN_VERSION for a version change, then run make upgrade.
  logs             Follow logs for all services or for SERVICE.
  shell            Open a shell in patchman-web or in SERVICE.
  ps               Show containers, services, status and ports.
  df               Show disk usage for this Compose project's volumes.
  create-admin     Create or update the administrator, prompting if needed.
  create-token     Create an API key (default TTL: 365d).
  send-report      Upload a test report using API_KEY or a temporary key.
  show-version     Print the configured version and source URLs.
  show-sbom        Print the CycloneDX SBOM from the local Patchman image.
```

## Day-to-day use

| Command | Purpose |
| --- | --- |
| `make help` | List commands |
| `make ps` | Show containers, status and ports |
| `make logs SERVICE=patchman-init` | Follow startup logs |
| `make check` | Check the web app |
| `make create-token` | Create a client API key valid for one year |
| `make send-report` | Send a test report |
| `make down` | Stop the stack and keep its volumes |

To upgrade, leave the stack running, change `PATCHMAN_VERSION` in `.env`, and run `make upgrade`. It backs up PostgreSQL before starting the new version.

To scale the web app or Celery workers, set `PATCHMAN_WEB_REPLICAS` or `PATCHMAN_WORKER_REPLICAS` in `.env`, then run `make up`. Both default to one replica. Run a single Celery Beat instance to avoid scheduling duplicate tasks.

## Back up and restore

Run `make backup` to save a compressed PostgreSQL dump under `backups/`. To restore, keep PostgreSQL running and replace the filename below with your backup.

```sh
$ make backup
Backup written to backups/patchman-20261204T174133Z.sql.gz
```


```sh
$ docker compose stop patchman-web patchman-worker patchman-beat
$ make restore FILE=backups/patchman-YYYYMMDDTHHMMSSZ.sql.gz
$ make up
```

## Test

After `make down`, run `make test` on a Linux host, requires `flock` utility. It starts a separate compose project, checks report processing and database restore, then removes its test containers and volumes.

## License

The deployment files are licensed under GPL-3.0-only. See [LICENSE](LICENSE). Patchman is distributed under [GPL-3.0-only](https://github.com/furlongm/patchman/blob/v4.0.24/COPYING).
