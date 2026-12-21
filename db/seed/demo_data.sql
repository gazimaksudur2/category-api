\set ON_ERROR_STOP on
BEGIN;

-- Repeatable "random" number in [0,1)
CREATE FUNCTION pg_temp.r(k text) RETURNS float8 LANGUAGE sql IMMUTABLE AS
$$ SELECT ('x' || substr(md5(k), 1, 8))::bit(32)::bigint / 4294967296.0 $$;

CREATE TEMP TABLE d (id bigint, type location_type, short_name text, slug text,
                     parent bigint, lat numeric, lng numeric, cc text) ON COMMIT DROP;
INSERT INTO d VALUES
(990001,'state','New York','usa/new-york',201,NULL,NULL,NULL),
(990002,'country','United Kingdom','uk',NULL,NULL,NULL,'GB'),
(990003,'state','England','uk/england',990002,NULL,NULL,NULL),
(990004,'country','Japan','japan',NULL,NULL,NULL,'JP'),
(990005,'city','Los Angeles','usa/california/los-angeles',206,34.0522,-118.2437,NULL),
(990006,'city','San Diego','usa/california/san-diego',206,32.7157,-117.1611,NULL),
(990007,'city','New York City','usa/new-york/new-york-city',990001,40.7128,-74.0060,NULL),
(990008,'city','London','uk/england/london',990003,51.5072,-0.1276,NULL),
(990009,'city','Manchester','uk/england/manchester',990003,53.4808,-2.2426,NULL),
(990010,'city','Tokyo','japan/tokyo',990004,35.6762,139.6503,NULL),
(990011,'city','Kyoto','japan/kyoto',990004,35.0116,135.7681,NULL),
(800129,'neighborhood','Union Square','usa/california/san-francisco/union-square',178305,37.7880,-122.4075,NULL),
(6203136,'neighborhood','Tenderloin','usa/california/san-francisco/tenderloin',178305,37.7847,-122.4145,NULL),
(138629,'neighborhood','Nob Hill','usa/california/san-francisco/nob-hill',178305,37.7930,-122.4161,NULL),
(6056710,'neighborhood','Financial District','usa/california/san-francisco/financial-district',178305,37.7946,-122.3999,NULL),
(553248635976008500,'neighborhood','Telegraph Hill','usa/california/san-francisco/telegraph-hill',178305,37.8025,-122.4058,NULL),
(9465,'city','Redwood City','usa/california/redwood-city',206,37.4852,-122.2364,NULL),
(8250,'city','Half Moon Bay','usa/california/half-moon-bay',206,37.4636,-122.4286,NULL),
(179362,'city','El Granada','usa/california/half-moon-bay/el-granada',8250,37.5027,-122.4694,NULL),
(8945,'city','Newark','usa/california/newark',206,NULL,NULL,NULL),
(553248635975876491,'city','Belvedere Tiburon','usa/california/tiburon/belvedere-tiburon',206,NULL,NULL,NULL),
(990012,'neighborhood','Hollywood','usa/california/los-angeles/hollywood',990005,34.0928,-118.3287,NULL),
(990013,'neighborhood','Venice','usa/california/los-angeles/venice',990005,33.9850,-118.4695,NULL),
(990014,'neighborhood','Gaslamp Quarter','usa/california/san-diego/gaslamp-quarter',990006,32.7114,-117.1599,NULL),
(990015,'neighborhood','Midtown','usa/new-york/new-york-city/midtown',990007,40.7549,-73.9840,NULL),
(990016,'neighborhood','SoHo','usa/new-york/new-york-city/soho',990007,40.7233,-74.0030,NULL),
(990017,'neighborhood','Soho','uk/england/london/soho',990008,51.5136,-0.1365,NULL),
(990018,'neighborhood','Camden','uk/england/london/camden',990008,51.5390,-0.1426,NULL),
(990019,'neighborhood','Northern Quarter','uk/england/manchester/northern-quarter',990009,53.4848,-2.2355,NULL),
(990020,'neighborhood','Shinjuku','japan/tokyo/shinjuku',990010,35.6938,139.7034,NULL),
(990021,'neighborhood','Asakusa','japan/tokyo/asakusa',990010,35.7148,139.7967,NULL),
(990022,'neighborhood','Gion','japan/kyoto/gion',990011,35.0037,135.7750,NULL);

WITH RECURSIVE t AS (
    SELECT d.*, coalesce(p.path || d.id::text, d.id::text::ltree) AS path,
           concat_ws(', ', d.short_name, p.name) AS name
    FROM d LEFT JOIN location p ON p.location_id = d.parent
    WHERE d.parent IS NULL OR p.location_id IS NOT NULL
    UNION ALL
    SELECT d.*, t.path || d.id::text, d.short_name || ', ' || t.name
    FROM d JOIN t ON d.parent = t.id
)
INSERT INTO location (location_id, type, name, short_name, slug, parent_id, path,
                      lat, lng, country_code)
SELECT id, type, name, short_name, slug, parent, path, lat, lng, cc FROM t;

-- Nearby: own neighborhoods, sibling cities, own state
INSERT INTO location_nearby
SELECT c.location_id, x.location_id
FROM location c
JOIN location x ON x.location_id <> c.location_id AND (
       (x.parent_id = c.location_id AND x.type = 'neighborhood')
    OR (x.parent_id = c.parent_id AND x.type = 'city')
    OR (x.location_id = c.parent_id AND x.type = 'state'))
WHERE c.type = 'city'
ON CONFLICT DO NOTHING;

INSERT INTO amenity VALUES (5,'Child Friendly'), (7,'Internet'), (9,'Laundry'),
    (11,'Pet Friendly'), (14,'TV'), (16,'Wheelchair Accessible'), (33,'Fireplace'),
    (34,'Restaurant'), (35,'Bar'), (59,'Heating');

-- 25 hotels in each of 20 places
INSERT INTO property
SELECT 999 + row_number() OVER (ORDER BY h.location_id, i), h.location_id,
       (ARRAY['Harbor','Golden','Maple','Lantern','Cedar','Skyline','Willow','Copper'])[1 + i % 8]
       || ' ' || (ARRAY['Inn','Suites','House','Lodge','Hotel'])[1 + i / 8]
       || ' ' || h.short_name,
       round((coalesce(h.lat, 37.8080) + (pg_temp.r('a' || h.location_id || '-' || i) - 0.5) * 0.008)::numeric, 6),
       round((coalesce(h.lng, -122.4150) + (pg_temp.r('o' || h.location_id || '-' || i) - 0.5) * 0.008)::numeric, 6)
FROM location h CROSS JOIN generate_series(0, 24) i
WHERE h.type = 'neighborhood' OR h.location_id IN (9465, 8250, 179362);

INSERT INTO listing (listing_id, property_group_id, feed, partner_id, name, slug,
    property_type, lat, lng, price, partner_url, display_address, distance_km,
    review_score, review_count, star_rating, bedrooms, bathrooms, occupancy,
    room_size_sqft, eco_friendly, feature_image, partner_property_type, updated_at)
SELECT k.id, p.property_group_id, f.feed, (100000 + p.property_group_id)::text, p.name,
       lower(regexp_replace(p.name, '[^A-Za-z0-9]+', '-', 'g')), 'Hotel', p.lat, p.lng,
       round((60 + 340 * pg_temp.r('p' || k.id))::numeric, 2),
       'https://example.com/hotel/' || k.id,
       concat_ws(', ', g.city, g.state, g.country),
       round((1.3 * 12742 * asin(sqrt(
           sin(radians((p.lat - c.city_lat)::float8) / 2) ^ 2 +
           cos(radians(c.city_lat::float8)) * cos(radians(p.lat::float8)) *
           sin(radians((p.lng - c.city_lng)::float8) / 2) ^ 2)))::numeric, 2),
       CASE WHEN pg_temp.r('n' || k.id) > 0.1
            THEN round((6.5 + 3.4 * pg_temp.r('s' || k.id))::numeric, 1) END,
       CASE WHEN pg_temp.r('n' || k.id) > 0.1
            THEN 1 + floor(2000 * pg_temp.r('c' || k.id))::int END,
       2 + floor(4 * pg_temp.r('t' || p.property_group_id))::int,
       b.rooms, b.rooms, b.rooms * 2,
       round((200 + 300 * pg_temp.r('z' || k.id))::numeric, 2),
       pg_temp.r('e' || p.property_group_id) < 0.3,
       'dummy-image-' || k.id, 'Hotels',
       timestamptz '2026-12-01 00:00+00' + pg_temp.r('u' || k.id) * interval '14 days'
FROM property p
CROSS JOIN (VALUES (11, 'BC'), (12, 'EX'), (13, 'FK')) f(feed, prefix)
CROSS JOIN LATERAL (SELECT f.prefix || '-' || (100000 + p.property_group_id) AS id) k
CROSS JOIN LATERAL (SELECT 5 + floor(80 * pg_temp.r('b' || p.property_group_id))::int AS rooms) b
JOIN location_city c ON c.location_id = p.location_id
JOIN location_lineage g ON g.location_id = p.location_id
WHERE p.property_group_id >= 1000
  AND (f.feed = 11 OR pg_temp.r('f' || f.feed || '-' || p.property_group_id) < 0.45);

INSERT INTO listing_amenity
SELECT listing_id, amenity_id, CASE WHEN rn <= 4 THEN rn END
FROM (
    SELECT l.listing_id, a.amenity_id,
           row_number() OVER (PARTITION BY l.listing_id
                              ORDER BY pg_temp.r(l.listing_id || '-' || a.amenity_id)) AS rn
    FROM listing l CROSS JOIN amenity a
    WHERE l.property_group_id >= 1000
      AND pg_temp.r(l.listing_id || '-' || a.amenity_id) < 0.45
) s;

DELETE FROM location_stats;
\ir ../queries.sql
SELECT check_import();

SELECT (SELECT count(*) FROM location) AS locations,
       (SELECT count(*) FROM property) AS properties,
       (SELECT count(*) FROM listing) AS listings,
       (SELECT count(*) FROM suspect_distance) AS suspect_distances;
COMMIT;