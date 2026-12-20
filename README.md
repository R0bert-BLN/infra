# infra

Shared infrastructure for self-hosted projects: reverse proxy, database, identity provider
and provisioning, defined with Docker Compose and OpenTofu. The same code runs on a
development machine, on a private home server (Tailscale) and in prod (Cloudflare Tunnel,
planned); only `.env` differs.

This repository does not know which projects exist. Each project keeps its own OpenTofu
configuration in its own repository and uses the versioned modules from here.

## Stack

| Component | Purpose |
|---|---|
| Traefik | Reverse proxy, routes `<name>.${DOMAIN}` via Docker labels |
| Docker socket proxy | Gives Traefik read-only access to the container list; Traefik never mounts the Docker socket |
| Postgres + PostGIS | Shared database server, one role and database per project and environment |
| Keycloak | OIDC provider at `auth.${DOMAIN}`, one realm per project and environment |
| Mailpit | SMTP sink (`dev` and `mail` profiles) at `mail.${DOMAIN}` |
| CoreDNS | DNS server (`dev` profile): answers every `*.${DOMAIN}` with `BIND_ADDRESS` |
| OpenTofu | Runner and reusable modules that provision each project's database, realm and OIDC clients |

Networks: `edge` (everything behind Traefik), `data` (Postgres clients) and the internal
`socket` (Traefik and the socket proxy only). Traefik and
CoreDNS listen on `BIND_ADDRESS`; every other host port binds to `127.0.0.1` only.

Every long-running service logs with Docker's `local` driver, rotated at 5 files of 10 MB.

| Profile | Services |
|---|---|
| *(none)* | `traefik`, `socket-proxy`, `postgres`, `keycloak` |
| `dev` | `mailpit`, `whoami`, `dns` |
| `mail` | `mailpit` only, for a private server |
| `setup` | `keycloak-db-init`, `keycloak-bootstrap` (one-shot jobs, run by `make`) |
| `tools` | `tofu` |

## Requirements

Docker with Compose v2 and Buildx, `make`, `openssl`. On Ubuntu with `docker.io`:
`sudo apt install docker-compose-v2 docker-buildx`.

To open the services from other devices, Tailscale must run on this machine and on each of
those devices. Connect it before `make up`: Docker cannot bind to `BIND_ADDRESS` until the
Tailscale IP exists.

## Configuration

```sh
cp .env.example .env
```

| Key | Local (this machine only) | Dev over Tailscale | Private server |
|---|---|---|---|
| `DOMAIN` | `localhost` | `dev.internal` | `<tailnet>.ts.net` |
| `PUBLIC_SCHEME` | `http` | `http` | `https` |
| `BIND_ADDRESS` | *(empty: `127.0.0.1`)* | this machine's Tailscale IP (`tailscale ip -4`) | `127.0.0.1` |
| `COMPOSE_PROFILES` | `dev` | `dev` | `mail` |
| `TOFU_ENV` | `dev` | `dev` | `staging` |

| Key | Value |
|---|---|
| `POSTGRES_SUPERUSER` | e.g. `postgres` |
| `POSTGRES_SUPERUSER_PASSWORD`, `KEYCLOAK_DB_PASSWORD` | `openssl rand -base64 24` |
| `KEYCLOAK_BOOTSTRAP_ADMIN_USERNAME`, `KEYCLOAK_BOOTSTRAP_ADMIN_PASSWORD` | temporary admin, first start only |
| `KEYCLOAK_ADMIN_USERNAME`, `KEYCLOAK_ADMIN_PASSWORD` | permanent admin (must differ from the temporary one) |
| `TOFU_STATE_PASSPHRASE` | `openssl rand -base64 32`; keep a copy in a password manager, the states are unreadable without it |
| `KEYCLOAK_TOFU_CLIENT_SECRET` | `openssl rand -hex 32` |

Keycloak usernames need at least 3 characters. Leave host ports empty to use the defaults;
`TRAEFIK_PORT` must stay `80`.

> **Do not change `TOFU_ENV` after provisioning.** It is part of the database and realm
> names, so the next apply would replace them and delete their data.

### DNS

The same names must work in the browser, on the phone and inside containers, because the
Keycloak URL is part of every token (the issuer).

- **`localhost`:** nothing to configure, but it only works on this machine.
- **`dev.internal`:** in the Tailscale admin console, **DNS → Nameservers → Add nameserver →
  Custom**, enter the Tailscale IP of the machine that runs the stack and enable **Restrict to
  domain** `dev.internal` (split DNS). On the phone, keep **Use Tailscale DNS** on. Several
  development machines can share the domain, one nameserver each, but only one may run the
  stack at a time: run `make down` before switching.
- **`<tailnet>.ts.net`:** Tailscale answers for the published services, see [Server](#server).
- **Containers:** Traefik has the alias `auth.${DOMAIN}` on `edge`, so any container on `edge`
  reaches Keycloak at the same URL as the browser. This works for plain HTTP only: Traefik
  does not listen on 443. Server-side code should call `http://keycloak:8080` instead, which
  works in every mode.

Check in dev: `getent hosts auth.<DOMAIN>` prints `BIND_ADDRESS`, or a loopback address for
`localhost`.

## Getting started

```sh
make check
make up
make provision project=../myapp
```

With `DOMAIN=localhost`:

| URL | Service |
|---|---|
| `http://auth.localhost/admin` | Keycloak admin console |
| `http://mail.localhost` | Mailpit |
| `http://whoami.localhost` | Request echo |
| `http://localhost:8080/dashboard/` | Traefik dashboard (this machine only, for any `DOMAIN`) |

### Keycloak setup

Automatic: `make up` runs `make bootstrap` (`keycloak/bootstrap.sh`) once Keycloak is
healthy. In the `master` realm it:

1. creates the permanent admin from `KEYCLOAK_ADMIN_*` with the `admin` realm role;
2. creates the `tofu` client (service account with the `admin` realm role) using the secret
   from `KEYCLOAK_TOFU_CLIENT_SECRET`, and gives it the `kc-admin-api` client scope, without
   which Keycloak rejects its Admin API calls with 401;
3. deletes the temporary admin.

It is idempotent: once the `tofu` client can log in and call the Admin API, it does nothing. The temporary admin is
gone after the first run, so to rotate the `tofu` secret later, regenerate it in the admin
console (**Clients → tofu → Credentials**) and copy it to `.env`.

### Provisioning

`project` is the path to a project repository that has a `tofu/` directory:

```sh
make provision project=../myapp                               # init + apply, asks before changing
make tofu project=../myapp args=plan                          # only show the changes
make tofu project=../myapp args="output -raw database_url"    # read one output
```

- The admin credentials stay in this repository's `.env`; the `tofu` container receives them
  only while it runs. The project's code therefore runs with admin rights: provision only
  projects you trust.
- Each project's state is encrypted and stored in the `tofu_state` Postgres database, in a
  schema named after the project directory. Keep the directory name the same on every machine.

## Adding a project

Compose (in the project repository):

```yaml
services:
  app:
    networks: [edge, data]
    labels:
      - traefik.enable=true
      - traefik.http.routers.myapp.entrypoints=web
      - traefik.http.routers.myapp.rule=Host(`myapp.${DOMAIN}`)
      - traefik.http.routers.myapp.middlewares=public@file
      - traefik.http.services.myapp.loadbalancer.server.port=8080
networks:
  edge: { name: edge, external: true }
  data: { name: data, external: true }
```

The router name (`myapp`) must be unique across Traefik, and the project's `DOMAIN` must
match the one in this repository's `.env`.

OpenTofu, in the project's `tofu/` directory:

| File | Content |
|---|---|
| `versions.tf` | provider versions, `backend "pg" {}`, state encryption |
| `variables.tf` | the values injected by the runner: `env`, `domain`, `public_scheme` and the credentials |
| `providers.tf` | connections to Postgres and Keycloak |
| `locals.tf` | Keycloak addresses (public and internal), Postgres and SMTP |
| `main.tf` | what the project needs |
| `outputs.tf` | what the project reads back |
| `.terraform.lock.hcl` | exact provider versions; commit it, but ignore `.terraform/` |

Copy them from an existing project; usually only `main.tf` and `outputs.tf` change. In
`main.tf` every block is optional; omit `database` or `auth` to skip it.

```hcl
module "myapp" {
  source = "git::https://github.com/R0bert-BLN/infra.git//tofu/modules/project?ref=v1.0.0"

  name         = "myapp"
  env          = var.env
  keycloak_url = local.keycloak_url
  postgres     = local.postgres
  smtp         = local.smtp

  database = {}

  auth = {
    display_name = "My App"
    email_from   = "hello@myapp.${var.domain}" # default: noreply@myapp.<smtp.from_domain>
    locales      = { default = "ro", supported = ["ro", "en"] } # default: en only

    api = {} # backend client: token audience and Admin API service account

    web = {
      redirect_uris = ["${var.public_scheme}://myapp.${var.domain}/auth/callback"]
    }
    mobile = {
      redirect_uris = ["com.myapp.app:/callback"]
    }
  }
}

output "database_url" {
  value     = module.myapp.database_url
  sensitive = true
}

output "issuer_url" {
  value = module.myapp.issuer_url
}
```

Module outputs: `database_url`, `issuer_url`, `web_client_id`, `web_client_secret`,
`mobile_client_id`, `api_client_id`, `api_client_secret`.

Databases, roles and realms are named `<name>_<env>` (`squadplay_dev`).

Route names need a single label before `${DOMAIN}` (`myapp-api.${DOMAIN}`, not
`api.myapp.${DOMAIN}`), otherwise Tailscale Services cannot publish them.

Inside containers: Postgres is `postgres:5432` (`local.postgres`) and SMTP is `mailpit:1025`
(`dev` and `mail` profiles). Keycloak has two addresses:

| Address | Used for |
|---|---|
| `${PUBLIC_SCHEME}://auth.${DOMAIN}` | the browser and the app; also the issuer that a backend must expect in tokens |
| `http://keycloak:8080` | calls between containers: OpenTofu, and a backend that downloads the signing keys (`/realms/<realm>/protocol/openid-connect/certs`) |

### Releasing the modules

Projects pin the modules with `?ref=<tag>`, so a change here does not affect them until they
move to a new tag:

```sh
git tag v1.1.0 && git push origin v1.1.0
```

Then change `ref` in the project, run `make provision project=../myapp` and read the plan
before confirming. Never move a published tag.

## Server

A private server is reachable only from the tailnet, over HTTPS, through
[Tailscale Services](https://tailscale.com/kb/1552/tailscale-services). Not deployed yet.

1. In the Tailscale admin console, enable MagicDNS and HTTPS certificates, and define one
   service per public name (`auth`, `mail`, `myapp-api`) on port 443. The server must have a
   tag, and the access rules must let your devices reach the services.
2. Clone this repository and the projects side by side, then fill in `.env` from the *Private
   server* column in [Configuration](#configuration), with new passwords. Each project's
   `.env` gets the same `DOMAIN`.
3. `make up`, then `make provision project=../myapp`.
4. Publish each service. They all point at Traefik, which routes by name:

   ```sh
   sudo tailscale serve --service=svc:auth      --https=443 http://127.0.0.1:80
   sudo tailscale serve --service=svc:mail      --https=443 http://127.0.0.1:80
   sudo tailscale serve --service=svc:myapp-api --https=443 http://127.0.0.1:80
   ```

   Approve the server as a host for them in the admin console if asked.

A new project needs one more service and one more `serve` command.

**Public access** (planned) needs a real domain through Cloudflare Tunnel, a real SMTP server
instead of Mailpit, and an empty `COMPOSE_PROFILES`.

## Commands

| Command | Description |
|---|---|
| `make up` | Create networks, run setup jobs, build and start services, then bootstrap |
| `make bootstrap` | Bootstrap the Keycloak `master` realm (needs the services up; idempotent) |
| `make down` | Stop all services, all profiles |
| `make restart` | `make down`, then `make up` |
| `make ps` / `make logs s=<service>` | Status / logs |
| `make config` | Show the effective Compose configuration (prints secrets) |
| `make provision project=../<name>` | Create or update a project's resources (`init` + `apply`) |
| `make tofu project=../<name> args="..."` | Run any OpenTofu command in a project |
| `make state-db` | Create the `tofu_state` database (run by `make provision`; idempotent) |
| `make check` | Validate compose and the formatting of the modules |
| `make tofu project=../<name> args=validate` | Validate a project's configuration (after its first `provision`) |

Reset (deletes all data, including the OpenTofu states, for every project):

```sh
docker compose --env-file .env --profile "*" down -v
```
