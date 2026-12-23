# Category Details API

Read-only category details API backed by PostgreSQL 16. The API returns location metadata and optionally a paginated list of property listings, with filters for pet policy, eco-friendliness, guest capacity, price, amenities, and property type. See [design.md](./design.md) for the database and performance design.

## Requirements

- Docker with the Compose plugin

## Run locally

```sh
docker compose up -d --wait db
```

On the first start, `db/init.sh` creates the schema and loads the complete data snapshot from `db/seed/full_snapshot.sql`. The snapshot contains example and synthetic records, not real accommodation offers, including Resort, Villa, Condo, Ski, Cabins and Beach Houses across the requested USA locations. Initialization scripts run only when PostgreSQL creates a new data volume; restarting with an existing volume does not reload the data.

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
  -v slug=turkey:istanbul -v limit=2 -f /work/demo.sql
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

### `GET /v1/category/details/{location}`

Returns the requested location's metadata and aggregate listing statistics. Set `items=1` to include property listings; otherwise the `Items` field is omitted. Location slugs use colons in the URL in place of their stored slash separators (for example, `usa:california:san-francisco`).

**Authentication:** send the configured API key in the `x-api-key` header. Missing or incorrect keys return `401`.

#### Query parameters

All parameters are optional unless stated. Listing filters are applied only when `items=1`; use `items=1` to receive filtered listings. Different filters combine with AND. For a filtered request, `Count` is the total number of matching listings in the location subtree, regardless of page size or cursor. Without listing filters, `Count` remains the location-wide listing count. Filters do not change the location metadata or average rating.

| Parameter | Format / range | Behavior |
|---|---|---|
| `items` | `0`, `1`, `false`, `true` | Default `0`. Set to `1` or `true` to include listing results. |
| `limit` | Integer `1`–`100` | Page size; default `20`. |
| `cursor` | Listing ID, max 100 bytes | Continue after the returned `NextCursor`; omit for the first page. |
| `pet_friendly` | `true` or `false` | Match listings with the requested pet policy. |
| `eco_friendly` | `true` or `false` | Match listings with the requested eco-friendly value. |
| `guests` | Integer `1`–`50` | Require listing occupancy to be at least this value. |
| `min_price` | Non-negative decimal | Inclusive minimum nightly price. |
| `max_price` | Non-negative decimal | Inclusive maximum nightly price. |
| `amenities` | Comma-separated positive 32-bit integer IDs, max 100 | A listing must have **all** selected amenities; for example, `10,27`. IDs come from `amenity`. |
| `property_type` | Hyphen-separated positive 32-bit integer IDs, max 100 | A listing must match **any** selected ID; for example, `1-2-4-5`. IDs and names are listed below. |

Boolean filters accept lowercase `true` or `false`. A listing with an unknown (`NULL`) value does not match either value. Price bounds are inclusive and use the database's USD-per-night amount. Guest count is matched against the listing's occupancy, which must be at least the requested number. ID lists allow up to 100 unique positive 32-bit integers; malformed lists, duplicates, and non-positive or out-of-range integer values return `400`. A syntactically valid ID that is absent from the corresponding lookup table simply matches no listings.

#### Property type IDs

| ID | Type |
|---:|---|
| `1` | Hotel |
| `2` | Aparthotel |
| `3` | Guesthouse |
| `4` | Inn |
| `5` | Resort |
| `6` | Villa |
| `7` | Condo |
| `8` | Ski |
| `9` | Cabins |
| `10` | Beach Houses |

The database stores these in `property_type` and references them from `listing.property_type_id`. Listings include both `PropertyTypeID` and the readable `PropertyType` name in responses. If an import needs a new type, add it to the lookup table and publish its assigned ID to API clients.

#### Amenity IDs

The current demo database seeds these amenity IDs:

| ID | Amenity |
|---:|---|
| `1` | Air Conditioner |
| `2` | Balcony/Terrace |
| `5` | Child Friendly |
| `7` | Internet |
| `9` | Laundry |
| `10` | Parking |
| `11` | Pet Friendly |
| `14` | TV |
| `15` | View |
| `16` | Wheelchair Accessible |
| `27` | EV Charge Station |
| `33` | Fireplace |
| `34` | Restaurant |
| `35` | Bar |
| `59` | Heating |

Amenity IDs are stored in `amenity`; an importer may provide additional IDs. Select multiple amenities with commas, and every selected amenity must be present on a matching listing. The `pet_friendly` filter is separate from the `11` Pet Friendly amenity.

Prices use the database's existing **USD per night** values. This endpoint does not convert currency; a client showing ৳ must convert the API's price values and filter bounds consistently.

Pet-policy data must be populated by the upstream data import. Check-in/check-out and date availability are not supported filters; `check_in` and `check_out` query parameters are ignored by the current API.

#### Example request

```sh
curl -G "http://localhost:8000/v1/category/details/usa:california:san-francisco" \
  -H "x-api-key: development-only" \
  --data-urlencode "items=1" \
  --data-urlencode "limit=20" \
  --data-urlencode "pet_friendly=true" \
  --data-urlencode "eco_friendly=true" \
  --data-urlencode "guests=2" \
  --data-urlencode "min_price=100" \
  --data-urlencode "max_price=250" \
  --data-urlencode "amenities=10,15" \
  --data-urlencode "property_type=1"
```

#### Response

Successful requests return `200 application/json`. The existing top-level response shape is:

```json
{
  "GeoInfo": {
    "LocationID": "178305",
    "LocationSlug": "usa/california/san-francisco",
    "LocationType": "city",
    "Name": "San Francisco, California, USA",
    "ShortName": "San Francisco",
    "Lat": "37.7874",
    "Lng": "-122.4082",
    "Center": { "Type": "Point", "Coordinates": [-122.4082, 37.7874] },
    "Display": ["usa", "california", "san-francisco"],
    "Breadcrumbs": [
      { "LocationID": "201", "Name": "USA", "Slug": "usa", "Type": "country" },
      { "LocationID": "206", "Name": "California", "Slug": "usa/california", "Type": "state" },
      { "LocationID": "178305", "Name": "San Francisco", "Slug": "usa/california/san-francisco", "Type": "city" }
    ],
    "Ancestors": ["201", "206", "178305"],
    "Country": "USA",
    "CountryCode": "US",
    "LocationList": { "Regions": [], "Cities": [], "Neighborhoods": [] }
  },
  "Result": {
    "Count": 1,
    "Items": [
      {
        "ID": "CAT-DEMO-WHARF-0001",
        "PropertyGroupID": "PG-020020",
        "Feed": 90,
        "GeoInfo": {
          "Categories": [],
          "LocationID": "800128",
          "City": "San Francisco",
          "Country": "USA"
        },
        "Property": {
          "PropertyName": "Demo Fishermans Wharf Hotel",
          "PropertySlug": "demo-fishermans-wharf-hotel",
          "PropertyTypeID": 1,
          "PropertyType": "Hotel",
          "Amenities": { "7": "Internet", "10": "Parking", "15": "View" },
          "TopAmenities": ["Internet", "Parking", "View"],
          "TopListedAmenities": [
            { "ID": "7", "Name": "Internet" },
            { "ID": "10", "Name": "Parking" },
            { "ID": "15", "Name": "View" }
          ],
          "Price": 205,
          "EcoFriendly": true,
          "PetFriendly": true
        },
        "Partner": {
          "ID": "CAT-DEMO-WHARF-0001",
          "Name": "Booking.com",
          "PropertyType": "Hotel",
          "URL": "https://www.booking.com/searchresults.html?ss=demo+fishermans+wharf+hotel"
        }
      }
    ],
    "AverageRating": 8.23,
    "UpdatedAt": "2026-12-22T06:31:18.631449+00:00"
  }
}
```

The sample is abbreviated: breadcrumb and listing category arrays may contain entries, and optional fields are omitted when not available. `NextCursor` appears only when another page exists. Each listing's `Property` includes `PetFriendly` when the source has provided a value. `Items` is omitted when `items=0`; with `items=1`, it is always an array, including when empty. `GeoInfo` and response field definitions are described in [design.md](./design.md).

#### Errors

Errors use JSON: `{"error":"message"}`.

| Status | Meaning |
|---|---|
| `400 Bad Request` | Invalid filter, `items`, `limit`, or cursor. |
| `401 Unauthorized` | Missing or invalid `x-api-key`. |
| `404 Not Found` | Unknown location slug. |
| `500 Internal Server Error` | Database or response encoding failure. |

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
