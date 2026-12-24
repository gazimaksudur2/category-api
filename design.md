# Category Details API: Database Design

PostgreSQL 16 with `ltree`. The Go API serves two read-only endpoints:

    GET /v1/category/details/{location}
    GET /v1/listing/details/{id}

Data is loaded once and never changed. There are no updates, history, soft deletes, users, bookings or translations.

## 1. Getting started

| File | Purpose |
|---|---|
| `compose.yaml`, `db/init.sh` | Local PostgreSQL that loads the schema and data on first start |
| `db/schema.sql` | Extension, tables, constraints, indexes, views and `check_import()` |
| `db/queries.sql` | Stats calculation and the six prepared endpoint queries |
| `db/seed/full_snapshot.sql` | Complete data-only snapshot of the current demo database |
| `db/demo.sql` | Builds a full response in SQL, standing in for the API server |
| `db/tests.sql` | Valid and invalid data tests (needs an empty database with the schema) |
| `db/perf/volume.sql`, `db/perf/bench.sql`, `db/perf/bench_result.txt`, `compose.perf.yaml` | Optional performance test and recorded output (section 9) |

```bash
docker compose up -d --wait     # start; first start loads everything
docker compose down             # stop, keep data
docker compose down -v          # stop, delete data (reloads on next start)

# A response (slug, limit and cursor are optional)
docker compose exec db psql -U postgres -d category -q -tA \
  -v slug=japan:tokyo -v limit=2 -f /work/demo.sql

# Tests
docker compose exec db createdb -U postgres scratch
docker compose exec db psql -U postgres -d scratch -v ON_ERROR_STOP=1 -q -f /work/schema.sql
docker compose exec db psql -U postgres -d scratch -q -f /work/tests.sql
docker compose exec db dropdb -U postgres scratch
```

Local port: `5433`. The password in `compose.yaml` is for local development only.

## 2. Data model

```mermaid
erDiagram
    location ||--o{ location : "parent of"
    location ||--o{ location_nearby : "lists"
    location ||--o{ location_nearby : "is listed by"
    location ||--|| location_stats : "summarised by"
    location ||--o{ property : "contains"
    property ||--|{ listing : "offered as"
    property_type ||--o{ listing : "classifies"
    listing ||--o{ listing_amenity : "has"
    amenity ||--o{ listing_amenity : "used in"
```

| Table | One row is | Key |
|---|---|---|
| `location` | A country, state, city or neighborhood | `location_id` (supplied) |
| `location_nearby` | A one-way "nearby" link | `(location_id, nearby_location_id)` |
| `property` | A physical hotel | `property_group_id` (ours) |
| `property_type` | A normalized listing type with a stable ID | `property_type_id` |
| `listing` | One feed's or partner's offer for a hotel, referencing a property type | `listing_id` (supplied) |
| `amenity` | An amenity | `amenity_id` (supplied) |
| `listing_amenity` | An amenity on a listing, with optional top rank | `(listing_id, amenity_id)` |
| `location_stats` | Precomputed totals for a location and its descendants | `location_id` |

| View | Gives |
|---|---|
| `location_lineage` | Breadcrumbs, ancestor IDs and country, state and city names |
| `location_city` | The nearest city on a location's path, including itself |
| `suspect_distance` | Listings whose road distance is shorter than the straight line |

### Key choices

- **Hotel and offer are separate.** One `property` has one or more `listing` rows, so the same hotel from three feeds gives three items sharing a `PropertyGroupID`.
- **Hierarchy** is a `parent_id` plus an `ltree` `path` of location IDs, root first. Slugs are never used as labels. A slug may skip a level that the path does not have.
- **A property belongs to the most specific location known.** Listings have no location of their own.
- **Exact values.** Money, ratings and coordinates are `numeric`; distance is in km; times are `timestamptz`.
- **Large IDs** are `bigint` in storage and strings in responses.

## 3. Rules and where they are enforced

### By the database, on every write

| Rule | Enforced by |
|---|---|
| Unique IDs and slugs | Primary keys, `location_slug_key` |
| Required values | `NOT NULL` and non-blank checks |
| Only countries lack a parent | `location_parent_by_type` |
| A root path has one label | `location_root_path` |
| A path ends with its own ID | `location_path_ends_with_self` |
| A path equals the parent's path plus itself; no cycles | Generated `parent_path` and `location_parent_fk`. A child's path is always longer than its parent's, so a loop cannot form |
| Coordinates in range; a center is complete or empty | Range checks, `location_center_complete` |
| Nearby places exist and differ from the source | Foreign keys, `location_nearby_not_self` |
| One offer per feed and partner ID | `listing_feed_partner_key` |
| Price, distance and room size are finite and not negative | `listing_*_valid` checks |
| Review score 0–10, star rating 0–5, counts not negative | Range checks on `listing` |
| One listing per top rank | `listing_amenity_rank_key` |
| Stats totals are consistent | Checks on `location_stats` |

### After import, by `SELECT check_import();`

These span several tables. A set-based check is cheaper than a trigger on every row of a one-time load. Call it inside the import transaction so that a failure rolls everything back.

- Every property has at least one listing.
- A listing with a distance has a city on its path.
- Every location has a stats row.

It does not recompute the stats or check that their values are right.

### By review

- `SELECT * FROM suspect_distance;` reports impossible distances. They are stored as supplied.
- Sample merged hotels and near misses to check the matching rule.

### By the API server

API key (`401`), parameter validation (`400`), unknown location slug or listing ID (`404`), `limit` default 20 and maximum 100. Pet policy, eco-friendly, guest count, price, amenities and property type filters run before pagination; check-in/check-out and date availability are not supported.

## 4. Indexes

| Index | Serves |
|---|---|
| `location_slug_key` | Location by slug |
| `location_pkey` | Ancestor and nearby lookups |
| `location_path_gist` | Subtree filter when paging |
| `location_nearby_pkey` | Nearby places of a location |
| `location_stats_pkey` | Count and rating |
| `property_location_idx` | Properties in a location |
| `property_pkey` | A listing's property |
| `listing_property_idx` | Listings of a property; the orphan check |
| `listing_pkey` | Keyset order and cursor |
| `listing_amenity_pkey` | Amenities for a page |
| `listing_property_type_idx` | Listings of a selected property type |
| `amenity_pkey` | Amenity names |
| `location_id_path_key` | Target of `location_parent_fk` (integrity only) |
| `listing_feed_partner_key`, `listing_amenity_rank_key` | Uniqueness only |

Which indexes PostgreSQL actually picks depends on data size. On the small demo set it may prefer sequential scans.

## 5. Request flow

1. `get_location(slug)`: the URL's colons become slashes. No row means `404`.
2. `get_ancestors(id)`, `get_nearby(id)`, `get_stats(id)`.
3. Only when `items=1`: if filters are present, count matching listings; then fetch `get_page(path, cursor, limit + 1, filters)`, using `''` as the first cursor.
4. `get_amenities(ids)` once for the whole page.

The extra row in step 3 shows whether another page exists. If it does, return `limit` items and set `NextCursor` to the last returned ID. IDs compare byte by byte (`COLLATE "C"`). Order has no business meaning.

`GET /v1/listing/details/{id}` looks up one `listing.listing_id`, then returns the same listing object shape used in `Result.Items`. It uses the listing ID (one partner offer), not `PropertyGroupID` (the shared property); it adds the location lineage and amenities and returns `404` when no listing matches.

Supported listing filters are `pet_friendly`, `eco_friendly`, `guests`, `min_price`/`max_price`, comma-separated `amenities` IDs and hyphen-separated `property_type` IDs. Filters combine with AND; every requested amenity must match, while a listing may match any selected property type. Prices and price bounds use the stored USD/night values. `guests` requires `listing.occupancy` to be at least the requested count. Check-in/check-out and date availability filtering are not supported. Filtered `Count` reflects the matching results; location `AverageRating` remains the unfiltered location statistic. `items=0` omits listings and does not run listing filters.

Set the session time zone to UTC. `db/demo.sql` always returns items, so it does not show the `items=0` case.

## 6. Response fields

Missing optional values are omitted, not returned as `null`. Empty lists in `LocationList` are returned as `[]`.

### `GeoInfo`

| Field | Source |
|---|---|
| `LocationID`, `LocationSlug`, `LocationType` | `location.location_id` (string), `slug`, `type` |
| `Name`, `ShortName`, `GooglePlaceId` | `name`, `short_name`, `google_place_id` |
| `Lat`, `Lng` | `lat`, `lng` as strings |
| `Center.Type`, `Center.Coordinates` | `Point`, `[lng, lat]` |
| `Display` | Slug segments |
| `Breadcrumbs[]` (`Name`, `Slug`, `Type`, `Display`, `LocationID`) | Each location on the path, root first |
| `Ancestors` | IDs on the path, including this location |
| `Country`, `State`, `City` | Short name of that type on the path; nearest wins for state and city |
| `CountryCode` | Nearest `country_code` on the path |
| `LocationList.Regions`, `.Cities`, `.Neighborhoods` (`LocationID`, `Name`, `Slug`, `Type`) | `location_nearby`, grouped by type (countries and states are regions), ordered by ID |

### `Result`

| Field | Source |
|---|---|
| `Count` | `location_stats.listing_count` without listing filters; otherwise the matching listing count |
| `AverageRating` | `review_score_total / scored_listing_count`, 2 decimals |
| `UpdatedAt` | `location_stats.updated_at` (when stats were calculated) |
| `NextCursor` | Last returned ID, only if another page exists |

### `Result.Items[]`

| Field | Source |
|---|---|
| `ID`, `Feed` | `listing.listing_id`, `feed` |
| `PropertyGroupID` | `PG-` plus `property_group_id`, at least 6 digits |
| `GeoInfo.Categories` | Path of the property's location |
| `GeoInfo.City`, `Country`, `CountryCode` | Same rules as above |
| `GeoInfo.LocationID` | `property.location_id` |
| `GeoInfo.Display` | `listing.display_address` |
| `GeoInfo.Lat`, `Lng` | `listing.lat`, `lng` as strings |
| `GeoInfo.DistanceFromCenter` | `listing.distance_km`, formatted as `2.90 km` |
| `Property.PropertyName`, `PropertySlug` | `listing.name`, `slug` |
| `Property.PropertyTypeID`, `PropertyType` | `listing.property_type_id`, the matching `property_type.name` |
| `Property.Amenities` | Map of amenity ID to name |
| `Property.TopListedAmenities[]` (`ID`, `Name`) | Ranked amenities, in `top_rank` order |
| `Property.Counts.Bedroom`, `Bathroom`, `Reviews`, `Occupancy` | `bedrooms`, `bathrooms`, `review_count`, `occupancy` |
| `Property.Price`, `ReviewScore`, `StarRating`, `RoomSize` | `price` (USD per night), `review_score`, `star_rating`, `room_size_sqft` |
| `Property.EcoFriendly`, `PetFriendly`, `FeatureImage`, `UpdatedAt` | `eco_friendly`, `pet_friendly`, `feature_image`, `updated_at` |
| `Partner.PropertyType`, `URL` | `partner_property_type`, `partner_url` |

`listing.partner_id` is stored but not returned. `FeatureImage` is appended to an image base URL by the client. `PropertyCount`, `PropertyCountByDistances`, `ActivityCount` and `CachePrice` are not stored.

## 7. Import guide

The import pipeline is not built. It must:

1. Run in one transaction.
2. Insert locations parents first, building `path` from the parent's path and the new ID.
3. Attach a location whose slug implies a missing parent to the nearest existing ancestor. Do not invent locations.
4. Skip known faults, such as the Pacifica neighborhood in San Francisco's nearby list.
5. Treat two listings as one property when normalized names match and they are within 100 m.
6. Insert property types, amenities, properties, listings and listing amenities. Populate `pet_friendly` when the source provides it; retain `NULL` when unknown.
7. Run the stats statement at the top of `db/queries.sql`.
8. Run `check_import()`.
9. Reject and log records that break a constraint. Do not silently repair them.

If the importer supplies `property_group_id` values itself, it must advance the identity sequence afterwards.

## 8. Status and limitations

- **Performance results are indicative only.** `db/perf/bench_result.txt` contains a run with `EXPLAIN (ANALYZE, BUFFERS)` output, but does not record the machine details or measure concurrent API traffic.
- **Country-level pagination is the main risk.** A page needs listings in ID order across a whole subtree, which no single index provides. `db/perf/bench.sql` compares the planner's plan with two alternatives at first and deep pages.
- **Demo data is not real.** Hotels, prices and scores are invented. Some full location names in the seed are placeholders.

## 9. Performance test

The test runs in a separate `perf` database, so the demo data is not touched. It creates fake data: 22,110 locations, 1 million properties, about 2.5 million listings and 12.5 million amenity links.

**Requirements:** about 15 GB of free disk and ideally 8 GB of RAM.

The existing `compose.perf.yaml` override sets `shared_buffers` to `512MB`.

### Run

```bash
docker compose -f compose.yaml -f compose.perf.yaml up -d --wait
docker compose exec db createdb -U postgres perf
docker compose exec db psql -U postgres -d perf -v ON_ERROR_STOP=1 -q -f /work/schema.sql
docker compose exec db psql -U postgres -d perf -q -f /work/perf/volume.sql
docker compose exec db psql -U postgres -d perf -c "VACUUM ANALYZE;"
nproc; free -h
docker compose exec -T db psql -U postgres -d perf -f /work/perf/bench.sql 2>&1 | tee db/perf/bench_result.txt
```

### Reading the results

The recorded output compares three ways to page, for a small location, a city and a country, on the first and a deep page.

| Column | Meaning |
|---|---|
| `variant` | `planner` (PostgreSQL chooses), `walk` (read in ID order and filter), `gather` (collect, then sort) |
| `ms` | Execution time of the second run (warm cache) |
| `hit`, `disk` | Blocks read from shared buffers and from outside them |
| `pkey_scan` | Whether the plan used `listing_pkey` |

The `EXPLAIN` output that follows covers the real endpoint queries. Record the results with the machine's CPU and RAM. If no variant is fast enough for a country, decide on a design change before adding any denormalized table or column.

### Cleanup

```bash
docker compose exec db dropdb -U postgres --if-exists perf
docker compose up -d --wait     # recreates the container with normal settings
```

Demo data is kept. If a load fails, it rolls back; drop `perf` and start again. `docker compose down -v` also removes `perf`, but deletes the demo database too, which reloads on the next start.