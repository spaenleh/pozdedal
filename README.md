# Pozdedal

An online tile-laying maze and treasure card game for 2–4 players. The rules
and milestones are in [docs/PLAN.md](docs/PLAN.md).

## Playing

* `/`: pick a nickname, open a table and share its link (or its 6-letter
  code), or join someone else's. Your browser keeps a guest cookie, so coming
  back to a table's link puts you back in your seat. Anyone else opening the
  link watches.
* `/local`: hot-seat play on one screen.
* `/editor` (development only): the card editor.

## Development

* `mix setup` installs dependencies, creates the database and imports the
  original card set.
* `mix phx.server` starts the server (set `PORT` to use something other than 4000).
* `mix test` runs the tests; `mix precommit` runs everything that must pass before a commit.

## Self-hosting with Docker

`docker-compose.yml` runs the app and Postgres:

```sh
cp .env.example .env    # fill in SECRET_KEY_BASE, PHX_HOST, POSTGRES_PASSWORD
docker compose up -d --build
```

Compose reads `.env` next to the compose file (it is git- and docker-ignored);
exporting the variables in the shell works too.

On every start the app applies database migrations and imports the original
card set if it is missing. It is published on `127.0.0.1:4000` by default:
`APP_PORT` changes the port, and `APP_BIND` the address (set it to the host's
LAN address when the reverse proxy runs on another machine). Docker-published
ports bypass host firewalls such as ufw. For a public server, put a reverse
proxy with TLS in front of it and let WebSockets through; `PHX_HOST` must be
the public host name or LiveView refuses the WebSocket connection.

Online games live in Postgres as a move log. A server restart loses
nothing: an open table picks up where it was the next time someone opens it.
Hot-seat games are kept in memory only.
