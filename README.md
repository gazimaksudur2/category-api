# Category and Listing Details API

Read-only category and property-listing details API backed by PostgreSQL 16. It returns location metadata and paginated listings, or the details for one listing by ID. See [design.md](./design.md) for the database and performance design.

## Requirements

- Docker with the Compose plugin

## Run locally

```sh
docker compose up -d --wait db
```

On the first start, `db/init.sh` creates the schema and loads the complete data snapshot from `db/seed/full_snapshot.sql`. It includes synthetic Turkey listings across all seeded property types, with the existing amenities distributed among them; these are example records, not real accommodation offers. Initialization scripts run only when PostgreSQL creates a new data volume; restarting with an existing volume does not reload the data.

Listing partner names are mapped from feed IDs: 11 is Booking.com, 12 Expedia, 13 Vrbo, 21 Agoda, 22 Hotels.com, and the demo feed 90 Booking.com. The snapshot URLs point to partner search pages using synthetic property slugs; they are representative links, not verified property pages or affiliate links.

For an existing database created before listing filters and property type IDs were added, apply both migrations once:

```sh
docker compose exec -T db psql -U postgres -d category \
  -v ON_ERROR_STOP=1 -f /work/migrations/001_listing_filters.sql
docker compose exec -T db psql -U postgres -d category \
  -v ON_ERROR_STOP=1 -f /work/migrations/002_property_type_ids.sql
```

The migrations add pet policy storage and convert listing property type text values into stable IDs. Do not apply the full data snapshot to a populated database; it is for a fresh schema created during first-time initialization.

The database is available on `localhost:5433`. The password in `compose.yaml` is for local development only.

To print a sample response:

```sh
docker compose exec db psql -U postgres -d category -q -tA \
  -v slug=japan:tokyo -v limit=2 -f /work/demo.sql
```

To print a sample response for Turkey:

```sh
docker compose exec db psql -U postgres -d category -q -tA \
  -v slug=turkey:183 -v limit=2 -f /work/demo.sql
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

The API listens on port `8080` inside its container; Compose exposes it on `localhost:8000`. When running the Go binary directly, `LISTEN_ADDR` defaults to `:8080`. `DATABASE_URL` can override the Compose default; for Compose, use `db` as the database hostname.

```sh
curl -H "x-api-key: development-only" \
  "http://localhost:8000/v1/category/details/japan:tokyo?items=1&limit=2"
```

To run the API directly with Go instead of Compose, set `DATABASE_URL` to the database's host URL, set `API_KEY`, then run `go run .` from `api/`.

## API reference

See the [complete API reference](./api/docs/api-reference.md) for endpoint routes, authentication, parameters, response shapes, examples, and errors.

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
- `db/migrations/`: upgrade scripts for existing database volumes
- `db/seed/full_snapshot.sql`: complete data-only snapshot for initializing the database
- `db/tests.sql`: schema and constraint tests
- `db/perf/`: optional synthetic-data benchmark and recorded output
- `compose.yaml`, `compose.perf.yaml`: local database and optional performance settings
- `api/`: Go HTTP API and tests
- `design.md`: detailed design and operating notes
