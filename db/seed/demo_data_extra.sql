\set ON_ERROR_STOP on
BEGIN;

CREATE FUNCTION pg_temp.r(k text) RETURNS float8 LANGUAGE sql IMMUTABLE AS
$$ SELECT ('x' || substr(md5(k), 1, 8))::bit(32)::bigint / 4294967296.0 $$;

INSERT INTO location (location_id, type, name, short_name, slug, parent_id, path,
                      country_code, lat, lng) VALUES
 (991000, 'country', 'France', 'France', 'france', NULL, '991000', 'FR', NULL, NULL),
 (991001, 'state', 'Ile-de-France', 'Ile-de-France',
  'france/ile-de-france', 991000, '991000.991001', NULL, NULL, NULL),
 (991002, 'city', 'Paris, Ile-de-France, France', 'Paris',
  'france/ile-de-france/paris', 991001, '991000.991001.991002', NULL, 48.8566, 2.3522),
 (991003, 'neighborhood', 'Le Marais, Paris', 'Le Marais',
  'france/ile-de-france/paris/le-marais', 991002, '991000.991001.991002.991003',
  NULL, 48.8566, 2.3622),
 (991004, 'neighborhood', 'Latin Quarter, Paris', 'Latin Quarter',
  'france/ile-de-france/paris/latin-quarter', 991002, '991000.991001.991002.991004',
  NULL, 48.8500, 2.3440),
 (991005, 'neighborhood', 'Montmartre, Paris', 'Montmartre',
  'france/ile-de-france/paris/montmartre', 991002, '991000.991001.991002.991005',
  NULL, 48.8867, 2.3431),
 (991006, 'country', 'Italy', 'Italy', 'italy', NULL, '991006', 'IT', NULL, NULL),
 (991007, 'state', 'Lazio', 'Lazio', 'italy/lazio', 991006, '991006.991007',
  NULL, NULL, NULL),
 (991008, 'city', 'Rome, Lazio, Italy', 'Rome',
  'italy/lazio/rome', 991007, '991006.991007.991008', NULL, 41.9028, 12.4964),
 (991009, 'neighborhood', 'Trastevere, Rome', 'Trastevere',
  'italy/lazio/rome/trastevere', 991008, '991006.991007.991008.991009',
  NULL, 41.8897, 12.4692),
 (991010, 'neighborhood', 'Centro Storico, Rome', 'Centro Storico',
  'italy/lazio/rome/centro-storico', 991008, '991006.991007.991008.991010',
  NULL, 41.8992, 12.4731),
 (991011, 'country', 'Portugal', 'Portugal', 'portugal', NULL, '991011', 'PT', NULL, NULL),
 (991012, 'city', 'Lisbon, Portugal', 'Lisbon',
  'portugal/lisbon', 991011, '991011.991012', NULL, 38.7223, -9.1393);

INSERT INTO location_nearby (location_id, nearby_location_id)
SELECT c.location_id, x.location_id
FROM location c
JOIN location x ON x.location_id <> c.location_id AND (
       (x.parent_id = c.location_id AND x.type = 'neighborhood')
    OR (x.parent_id = c.parent_id AND x.type = 'city')
    OR (x.location_id = c.parent_id AND x.type IN ('country', 'state')))
WHERE c.location_id IN (991002, 991008, 991012)
ON CONFLICT DO NOTHING;

DO $$
DECLARE
    properties_needed bigint;
    listings_needed bigint;
BEGIN
    SELECT 1000 - count(*) INTO properties_needed FROM property;
    SELECT 2000 - count(*) INTO listings_needed FROM listing;
    IF properties_needed < 1 OR listings_needed < properties_needed
       OR listings_needed > properties_needed * 3 THEN
        RAISE EXCEPTION 'Cannot reach requested totals from current data: need % properties and % listings',
            properties_needed, listings_needed;
    END IF;
    IF (SELECT count(*) FROM location
        WHERE location_id IN (990012, 990013, 990014, 990015, 990016, 990017,
                              990020, 990022, 991003, 991004, 991005,
                              991009, 991010)) <> 13 THEN
        RAISE EXCEPTION 'Expected property target locations are missing';
    END IF;
END $$;

CREATE TEMP TABLE extra_property ON COMMIT DROP AS
WITH targets AS (
    SELECT loc.location_id, loc.short_name, loc.lat, loc.lng,
           city.lat AS city_lat, city.lng AS city_lng,
           row_number() OVER (ORDER BY loc.location_id) AS target_no,
           count(*) OVER () AS target_count
    FROM location loc
    JOIN location_city nearest ON nearest.location_id = loc.location_id
    JOIN location city ON city.location_id = nearest.city_id
    WHERE loc.location_id IN (990012, 990013, 990014, 990015, 990016, 990017,
                              990020, 990022, 991003, 991004, 991005,
                              991009, 991010)
), requested AS (
    SELECT 1000 - count(*) AS property_count FROM property
), numbered AS (
    SELECT n AS property_no
    FROM requested
    CROSS JOIN LATERAL generate_series(1, requested.property_count) AS n
)
SELECT 9999 + n.property_no AS property_group_id,
       t.location_id,
       (ARRAY['Cedar', 'Harbor', 'Willow', 'Copper', 'Maple', 'Lantern', 'Juniper', 'Silver'])
           [1 + ((n.property_no * 7 + t.location_id) % 8)::int]
       || ' ' ||
       (ARRAY['Lantern', 'House', 'Garden', 'Bridge', 'Crown', 'Square', 'Riverside', 'Market'])
           [1 + ((n.property_no * 11 + t.location_id) % 8)::int]
       || ' ' ||
       (ARRAY['Hotel', 'Inn', 'Suites', 'Residence'])
           [1 + ((n.property_no + t.location_id) % 4)::int]
       || ' ' || t.short_name || ' ' || lpad(n.property_no::text, 5, '0') AS name,
       CASE WHEN pg_temp.r('type-' || n.property_no) < 0.55 THEN 'Hotel'
            WHEN pg_temp.r('type-' || n.property_no) < 0.76 THEN 'Aparthotel'
            WHEN pg_temp.r('type-' || n.property_no) < 0.90 THEN 'Guesthouse'
            ELSE 'Inn' END AS property_type,
       round((t.lat + (pg_temp.r('lat-' || n.property_no) - 0.5) * 0.016)::numeric, 6) AS lat,
       round((t.lng + (pg_temp.r('lng-' || n.property_no) - 0.5) * 0.016)::numeric, 6) AS lng,
       t.city_lat, t.city_lng
FROM numbered n
JOIN targets t ON t.target_no = ((n.property_no - 1) % t.target_count) + 1;

INSERT INTO property (property_group_id, location_id, name, lat, lng)
SELECT property_group_id, location_id, name, lat, lng
FROM extra_property;

CREATE TEMP TABLE extra_listing ON COMMIT DROP AS
WITH need AS (
    SELECT 2000 - count(*) AS listing_count FROM listing
), ranked AS (
    SELECT p.*,
           row_number() OVER (ORDER BY p.property_group_id) AS property_no,
           count(*) OVER () AS property_count,
           need.listing_count
    FROM extra_property p
    CROSS JOIN need
), allocated AS (
    SELECT ranked.*,
           listing_count - property_count AS additional_slots
    FROM ranked
)
SELECT a.*, slot AS listing_slot
FROM allocated a
CROSS JOIN LATERAL generate_series(
    1,
    1
      + (a.property_no <= least(a.additional_slots, a.property_count))::int
      + (a.property_no <= greatest(a.additional_slots - a.property_count, 0))::int
) AS slot;

INSERT INTO listing (
    listing_id, property_group_id, feed, partner_id, name, slug, property_type_id,
    lat, lng, price, partner_url, display_address, distance_km, review_score,
    review_count, star_rating, bedrooms, bathrooms, occupancy, room_size_sqft,
    eco_friendly, feature_image, partner_property_type, updated_at)
SELECT prefix || '-X' || x.property_group_id,
       x.property_group_id,
       10 + x.listing_slot,
       'EXTRA-' || x.property_group_id || '-' || x.listing_slot,
       x.name,
       lower(regexp_replace(x.name, '[^A-Za-z0-9]+', '-', 'g')),
       pt.property_type_id,
       x.lat,
       x.lng,
       round(((75 + 365 * pg_temp.r('price-' || x.property_group_id || '-' || x.listing_slot))
           * CASE x.listing_slot WHEN 1 THEN 1.00 WHEN 2 THEN 1.07 ELSE 0.96 END)::numeric, 2),
       'https://example.com/stays/' || x.property_group_id || '/' || lower(prefix),
       CASE WHEN pg_temp.r('address-' || x.property_group_id) < 0.08 THEN NULL
            ELSE concat_ws(', ', loc.short_name, city.short_name, country.short_name) END,
       round((12742 * asin(sqrt(least(1.0,
           sin(radians((x.lat - x.city_lat)::float8) / 2) ^ 2
           + cos(radians(x.city_lat::float8)) * cos(radians(x.lat::float8))
           * sin(radians((x.lng - x.city_lng)::float8) / 2) ^ 2))) + 0.35)::numeric, 2),
       CASE WHEN pg_temp.r('score-null-' || x.property_group_id || '-' || x.listing_slot) < 0.08
            THEN NULL
            ELSE round((6.7 + 3.2 * pg_temp.r('score-' || x.property_group_id || '-' || x.listing_slot))::numeric, 1)
       END,
       CASE WHEN pg_temp.r('reviews-null-' || x.property_group_id || '-' || x.listing_slot) < 0.10
            THEN NULL
            ELSE 5 + floor(2500 * pg_temp.r('reviews-' || x.property_group_id || '-' || x.listing_slot))::int
       END,
       CASE WHEN pg_temp.r('stars-null-' || x.property_group_id) < 0.06
            THEN NULL
            ELSE 2 + floor(4 * pg_temp.r('stars-' || x.property_group_id))::int
       END,
       1 + floor(3 * pg_temp.r('bedrooms-' || x.property_group_id))::int,
       1 + floor(3 * pg_temp.r('bathrooms-' || x.property_group_id))::int,
       1 + floor(5 * pg_temp.r('occupancy-' || x.property_group_id))::int,
       round((180 + 360 * pg_temp.r('room-size-' || x.property_group_id))::numeric, 2),
       CASE WHEN pg_temp.r('eco-null-' || x.property_group_id) < 0.12 THEN NULL
            ELSE pg_temp.r('eco-' || x.property_group_id) < 0.35 END,
       CASE WHEN pg_temp.r('image-null-' || x.property_group_id) < 0.18 THEN NULL
            ELSE 'extra-image-' || x.property_group_id END,
       CASE WHEN pg_temp.r('partner-type-null-' || x.property_group_id) < 0.15 THEN NULL
            ELSE 'Hotels' END,
       CASE WHEN pg_temp.r('updated-null-' || x.property_group_id) < 0.08 THEN NULL
            ELSE timestamptz '2026-01-01 00:00:00+00'
                 + floor(330 * pg_temp.r('updated-day-' || x.property_group_id))::int * interval '1 day'
                 + floor(86400 * pg_temp.r('updated-time-' || x.property_group_id))::int * interval '1 second'
       END
FROM extra_listing x
JOIN property_type pt ON pt.name = x.property_type
JOIN location loc ON loc.location_id = x.location_id
JOIN location_city nearest ON nearest.location_id = x.location_id
JOIN location city ON city.location_id = nearest.city_id
JOIN location country ON country.location_id = (
    SELECT a.id::bigint
    FROM unnest(string_to_array(loc.path::text, '.')) AS a(id)
    JOIN location ancestor ON ancestor.location_id = a.id::bigint
    WHERE ancestor.type = 'country'
)
CROSS JOIN LATERAL (
    SELECT CASE x.listing_slot WHEN 1 THEN 'BC' WHEN 2 THEN 'EX' ELSE 'FK' END AS prefix
) feed;

WITH ranked AS (
    SELECT (CASE l.listing_slot WHEN 1 THEN 'BC' WHEN 2 THEN 'EX' ELSE 'FK' END)
               || '-X' || l.property_group_id AS listing_id,
           a.amenity_id,
           row_number() OVER (
               PARTITION BY l.property_group_id, l.listing_slot
               ORDER BY pg_temp.r(l.property_group_id || '-' || l.listing_slot || '-' || a.amenity_id),
                        a.amenity_id) AS amenity_no
    FROM extra_listing l
    CROSS JOIN amenity a
)
INSERT INTO listing_amenity (listing_id, amenity_id, top_rank)
SELECT listing_id, amenity_id, CASE WHEN amenity_no <= 4 THEN amenity_no END
FROM ranked
WHERE amenity_no <= 3 + floor(5 * pg_temp.r(listing_id || '-amenities'))::int;

SELECT setval(pg_get_serial_sequence('property', 'property_group_id')::regclass,
              (SELECT max(property_group_id) FROM property), true);

DELETE FROM location_stats;
\ir ../queries.sql
SELECT check_import();
COMMIT;
