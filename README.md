# Category Details Database

PostgreSQL 16 schema and local demo data for a future read-only category details API. The Go API is not part of this project yet. See [design.md](./design.md) for the schema, query behavior, response shape, and optional performance test.

## Requirements

- Docker with the Compose plugin

## Run locally

```sh
docker compose up -d --wait db
```

On the first start, `db/init.sh` loads the schema and demo data, including synthetic Turkey properties and listings, into the `category` database. Initialization scripts run only when PostgreSQL creates a new data volume; restarting with an existing volume does not reload the data.

The database is available on `localhost:5433`. The password in `compose.yaml` is for local development only.

To print a sample response:

```sh
docker compose exec db psql -U postgres -d category -q -tA \
  -v slug=japan:tokyo -v limit=2 -f /work/demo.sql
```

To print a sample response for Turkey:

```sh
docker compose exec db psql -U postgres -d category -q -tA \
  -v slug=turkey -v limit=2 -f /work/demo.sql
```

To stop the database and keep its data:

```sh
docker compose down
```

`docker compose down -v` also deletes the local database volume; the demo data is loaded again on the next start.

## Run the API

Set a local development API key when starting the API and database:

```sh
API_KEY=development-only docker compose up -d --build --wait
```

The API listens on `localhost:8080` by default. `DATABASE_URL` can override the Compose default; for Compose, use `db` as the database hostname. `LISTEN_ADDR` defaults to `:8080`.

```sh
curl -H "x-api-key: development-only" \
  "http://localhost:8080/v1/category/details/japan:tokyo?items=1&limit=2"
```

To run the API directly with Go instead of Compose, set `DATABASE_URL` to the database's host URL, set `API_KEY`, then run `go run .` from `api/`.

## Run the SQL tests

The tests use a separate temporary database inside the running PostgreSQL service:

```sh
docker compose exec db createdb -U postgres scratch
docker compose exec db psql -U postgres -d scratch \
  -v ON_ERROR_STOP=1 -q -f /work/schema.sql
docker compose exec db psql -U postgres -d scratch \
  -v ON_ERROR_STOP=1 -q -f /work/tests.sql
docker compose exec db dropdb -U postgres scratch
```

## Repository layout

- `db/schema.sql`, `db/queries.sql`: database schema and endpoint queries
- `db/seed/`: small fixture and larger demo datasets
- `db/tests.sql`: schema and constraint tests
- `db/perf/`: optional synthetic-data benchmark and recorded output
- `compose.yaml`, `compose.perf.yaml`: local database and optional performance settings
- `design.md`: detailed design and operating notes
