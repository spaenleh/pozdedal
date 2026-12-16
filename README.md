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
export SECRET_KEY_BASE=$(openssl rand -base64 48)
export PHX_HOST=games.example.org     # your public host name (default: localhost)
export POSTGRES_PASSWORD=change-me     # optional, defaults to "pozdedal"
docker compose up -d --build
```

On every start the app applies database migrations and imports the original
card set if it is missing. It listens on port 4000 (`APP_PORT` changes the host
port). For a public server, put a reverse proxy with TLS in front of it and
let WebSockets through.

Online games live in Postgres as a move log. A server restart loses
nothing: an open table picks up where it was the next time someone opens it.
Hot-seat games are kept in memory only.
