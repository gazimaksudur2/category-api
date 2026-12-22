\set ON_ERROR_STOP on
BEGIN;

INSERT INTO location (location_id, type, name, short_name, slug, parent_id, path)
SELECT 900000000+c, 'country', 'FAKE country '||c, 'FAKE country '||c, 'fake-'||c,
       NULL, (900000000+c)::text::ltree
FROM generate_series(1,10) c;

INSERT INTO location (location_id, type, name, short_name, slug, parent_id, path)
SELECT 901000000+s, 'state', 'FAKE state '||s, 'FAKE state '||s, p.slug||'/s'||s,
       p.location_id, p.path || (901000000+s)::text
FROM generate_series(1,100) s
JOIN location p ON p.location_id = 900000000+(s-1)/10+1;

INSERT INTO location (location_id, type, name, short_name, slug, parent_id, path)
SELECT 902000000+t, 'city', 'FAKE city '||t, 'FAKE city '||t, p.slug||'/c'||t,
       p.location_id, p.path || (902000000+t)::text
FROM generate_series(1,2000) t
JOIN location p ON p.location_id = 901000000+(t-1)/20+1;

INSERT INTO location (location_id, type, name, short_name, slug, parent_id, path)
SELECT 903000000+n, 'neighborhood', 'FAKE area '||n, 'FAKE area '||n, p.slug||'/n'||n,
       p.location_id, p.path || (903000000+n)::text
FROM generate_series(1,20000) n
JOIN location p ON p.location_id = 902000000+(n-1)/10+1;

INSERT INTO location_nearby
SELECT parent_id, location_id FROM location
WHERE location_id BETWEEN 903000001 AND 903020000;

-- Country 1 gets half of all properties
INSERT INTO property
SELECT g, 903000000 + CASE WHEN g%2 = 0 THEN 1 + (g/2)%2000 ELSE 2001 + (g/2)%18000 END,
       'FAKE hotel '||g, 10, 20
FROM generate_series(1,1000000) g;

INSERT INTO property_type (property_type_id, name) VALUES (1, 'Hotel');

-- 1 to 4 listings each; hashed IDs don't follow location order
INSERT INTO listing (listing_id, property_group_id, feed, partner_id, name, slug,
    property_type_id, lat, lng, price, partner_url, review_score, distance_km)
SELECT 'SY-'||md5(g||'-'||k), g, 90+k, g::text, 'FAKE hotel '||g, 'fake-hotel-'||g,
       1, 10, 20, 100, 'https://example.com/'||g, (g%101)/10.0, 1.5
FROM generate_series(1,1000000) g
CROSS JOIN LATERAL generate_series(1, 1 + (hashint4(g) & 2147483647) % 4) k;

INSERT INTO amenity SELECT 9000+a, 'FAKE amenity '||a FROM generate_series(1,10) a;

INSERT INTO listing_amenity
SELECT listing_id, 9000+a, CASE WHEN a <= 4 THEN a END
FROM listing CROSS JOIN generate_series(1,5) a;

ANALYZE;
\ir ../queries.sql
SELECT check_import();
COMMIT;