# infra

Shared infrastructure for self-hosted projects: reverse proxy, database, identity provider
and provisioning, defined with Docker Compose and OpenTofu. The same stack runs in dev
(laptop), on the home server (Tailscale) and in prod (Cloudflare Tunnel).

## Stack

| Component | Purpose |
|---|---|
| Traefik | Reverse proxy, routes `<name>.${DOMAIN}` via Docker labels |
| Docker socket proxy | Gives Traefik read-only access to the container list; Traefik never mounts the Docker socket |
| Postgres + PostGIS | Shared database server, one role and database per project and environment |
| Keycloak | OIDC provider at `auth.${DOMAIN}`, one realm per project and environment |
| Mailpit | Dev-only SMTP sink at `mail.${DOMAIN}` |
| CoreDNS | Dev-only DNS server: answers every `*.${DOMAIN}` with `BIND_ADDRESS` |
| OpenTofu | Provisions databases, realms and OIDC clients |

Networks: `edge` (everything behind Traefik), `data` (Postgres clients) and the internal
`socket` (Traefik and the socket proxy only). Traefik and
CoreDNS listen on `BIND_ADDRESS`; every other host port binds to `127.0.0.1` only.

Every long-running service logs with Docker's `local` driver, rotated at 5 files of 10 MB.

| Profile | Services |
|---|---|
| *(none)* | `traefik`, `socket-proxy`, `postgres`, `keycloak` |
| `dev` | `mailpit`, `whoami`, `dns` |
| `setup` | `keycloak-db-init`, `keycloak-bootstrap` (one-shot jobs, run by `make`) |
| `tools` | `tofu` |

## Requirements

Docker with Compose v2, `make`, `openssl`.

Dev also needs Tailscale on the laptop and on every device that opens the services (phone,
Windows host). Connect Tailscale before `make up`: Docker cannot bind to `BIND_ADDRESS` until
the Tailscale IP exists.

## Configuration

```sh
cp .env.example .env
```

| Key | Dev | Server |
|---|---|---|
| `DOMAIN` | `dev.internal` | `<tailnet>.ts.net` / `<domain>` |
| `PUBLIC_SCHEME` | `http` | `https` |
| `BIND_ADDRESS` | the laptop's Tailscale IP (`tailscale ip -4`) | `127.0.0.1` |
| `COMPOSE_PROFILES` | `dev` | *(empty)* |
| `TOFU_ENV` | `dev` | `prod` |

| Key | Value |
|---|---|
| `POSTGRES_SUPERUSER` | e.g. `postgres` |
| `POSTGRES_SUPERUSER_PASSWORD`, `KEYCLOAK_DB_PASSWORD` | `openssl rand -base64 24` |
| `KEYCLOAK_BOOTSTRAP_ADMIN_USERNAME`, `KEYCLOAK_BOOTSTRAP_ADMIN_PASSWORD` | temporary admin, first start only |
| `KEYCLOAK_ADMIN_USERNAME`, `KEYCLOAK_ADMIN_PASSWORD` | permanent admin (must differ from the temporary one) |
| `TOFU_STATE_PASSPHRASE` | `openssl rand -base64 32` |
| `KEYCLOAK_TOFU_CLIENT_SECRET` | `openssl rand -hex 32` |

Leave host ports empty to use the defaults. In dev, `TRAEFIK_PORT` must
stay `80`.

### Dev DNS

The same names must work on the laptop, on the phone and inside containers, because the
Keycloak URL is part of every token (the issuer).

- Devices: in the Tailscale admin console, **DNS → Nameservers → Add nameserver → Custom**,
  enter the laptop's Tailscale IP and enable **Restrict to domain** `dev.internal` (split
  DNS). On the phone, keep **Use Tailscale DNS** on.
- Containers: Traefik has the alias `auth.${DOMAIN}` on `edge`, so any container on `edge`
  reaches Keycloak at the same URL as the browser.

Check: `getent hosts auth.dev.internal` prints the laptop's Tailscale IP.

## Getting started

```sh
make up
```

| URL | Service |
|---|---|
| `http://auth.dev.internal/admin` | Keycloak admin console |
| `http://mail.dev.internal` | Mailpit |
| `http://whoami.dev.internal` | Request echo |
| `http://localhost:8080/dashboard/` | Traefik dashboard (laptop only) |

### Keycloak setup

Automatic: `make up` runs `make bootstrap` (`keycloak/bootstrap.sh`) once Keycloak is
healthy. In the `master` realm it:

1. creates the permanent admin from `KEYCLOAK_ADMIN_*` with the `admin` realm role;
2. creates the `tofu` client (service account with the `admin` realm role) using the secret
   from `KEYCLOAK_TOFU_CLIENT_SECRET`;
3. deletes the temporary admin.

It is idempotent: once the `tofu` client can log in, it does nothing. The temporary admin is
gone after the first run, so to rotate the `tofu` secret later, regenerate it in the admin
console (**Clients → tofu → Credentials**) and copy it to `.env`.

### Provisioning

```sh
make tofu args=init
make tofu args=plan
make tofu args=apply
make tofu args="output -raw squadplay_database_url"
```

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

OpenTofu, `tofu/envs/<TOFU_ENV>/myapp.tf`. Every block is optional; omit `database` or
`auth` to skip it.

```hcl
module "myapp_dev" {
  source = "../../modules/project"

  name         = "myapp"
  env          = "dev"
  keycloak_url = local.keycloak_url
  postgres     = local.postgres
  smtp         = local.smtp

  database = {}

  auth = {
    display_name = "My App"
    email_from   = "hello@myapp.dev.internal" # default: noreply@myapp.<smtp.from_domain>
    locales      = { default = "ro", supported = ["ro", "en"] } # default: en only

    api = {} # backend client: token audience and Admin API access

    web = {
      redirect_uris = ["http://myapp.dev.internal/auth/callback"]
    }
    mobile = {
      redirect_uris = ["com.myapp.app:/callback"]
    }
  }
}

output "myapp_database_url" {
  value     = module.myapp_dev.database_url
  sensitive = true
}

output "myapp_issuer_url" {
  value = module.myapp_dev.issuer_url
}
```

Module outputs: `database_url`, `issuer_url`, `web_client_id`, `web_client_secret`,
`mobile_client_id`, `api_client_id`, `api_client_secret`.

Databases, roles and realms are named `<name>_<env>` (`squadplay_dev`).

Inside containers: Postgres is `postgres:5432` (`local.postgres`), Keycloak (dev) is `http://auth.dev.internal`
through the Traefik alias, SMTP (dev) is `mailpit:1025`.

## Server

Create `tofu/envs/prod` from `envs/dev` with the server URLs, then publish Traefik through
Tailscale Services:

```sh
sudo tailscale serve --service=svc:auth    --https=443 http://127.0.0.1:80
sudo tailscale serve --service=svc:traefik --https=443 http://127.0.0.1:8080
```

## Commands

| Command | Description |
|---|---|
| `make up` | Create networks, run setup jobs, build and start services, then bootstrap |
| `make bootstrap` | Bootstrap the Keycloak `master` realm (needs the services up; idempotent) |
| `make down` | Stop all services, all profiles |
| `make restart` | `make down`, then `make up` |
| `make ps` / `make logs s=<service>` | Status / logs |
| `make tofu args="..."` | Run OpenTofu in `tofu/envs/${TOFU_ENV}` |
| `make check` | Validate compose, `tofu fmt`, `tofu validate` |

Reset dev (deletes all data):

```sh
docker compose --env-file .env --profile "*" down -v
rm tofu/envs/dev/terraform.tfstate*
```
