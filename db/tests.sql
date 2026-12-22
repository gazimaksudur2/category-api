\set ON_ERROR_STOP on
\o /dev/null
BEGIN;

CREATE FUNCTION pg_temp.expect_error(label text, stmt text, want_state text, want_name text DEFAULT NULL)
RETURNS void LANGUAGE plpgsql AS $$
DECLARE got_state text; got_name text;
BEGIN
    BEGIN
        EXECUTE stmt;
    EXCEPTION WHEN OTHERS THEN
        GET STACKED DIAGNOSTICS got_state = RETURNED_SQLSTATE, got_name = CONSTRAINT_NAME;
        IF got_state = want_state AND (want_name IS NULL OR got_name = want_name) THEN
            RAISE NOTICE 'PASS %', label;
            RETURN;
        END IF;
        RAISE EXCEPTION 'FAIL %: got % %', label, got_state, got_name;
    END;
    RAISE EXCEPTION 'FAIL %: statement was accepted', label;
END $$;

-- Valid data (full names are placeholders)
INSERT INTO location (location_id, type, name, short_name, slug, parent_id, path, lat, lng) VALUES
 (201,    'country', 'USA', 'USA', 'usa', NULL, '201', NULL, NULL),
 (206,    'state', 'California', 'California', 'usa/california', 201, '201.206', NULL, NULL),
 (178305, 'city', 'San Francisco, California, USA', 'San Francisco',
          'usa/california/san-francisco', 206, '201.206.178305', 37.7874, -122.4082),
 (9065,   'city', 'Pacifica', 'Pacifica', 'usa/california/pacifica', 206, '201.206.9065', NULL, NULL),
 (800128, 'neighborhood', 'Fisherman''s Wharf', 'Fisherman''s Wharf',
          'usa/california/san-francisco/fisherman-s-wharf', 178305, '201.206.178305.800128', NULL, NULL),
 (553248635976008500, 'neighborhood', 'Telegraph Hill', 'Telegraph Hill',
          'usa/california/san-francisco/telegraph-hill', 178305,
          '201.206.178305.553248635976008500', NULL, NULL);

INSERT INTO location_nearby VALUES (178305, 9065), (178305, 206);

DO $$ BEGIN
    ASSERT (SELECT count(*) FROM location WHERE path <@ '201.206.178305') = 3, 'subtree';
    ASSERT (SELECT location_id::text FROM location
            WHERE slug = 'usa/california/san-francisco/telegraph-hill') = '553248635976008500', 'large id';
    RAISE NOTICE 'PASS valid data, subtree and large ID';
END $$;

-- location: each statement must be rejected
SELECT pg_temp.expect_error(t.label, format(
    'INSERT INTO location (location_id, type, name, short_name, slug, parent_id, path, lat, lng, country_code) VALUES (%s)',
    t.vals), t.state, t.cname)
FROM (VALUES
 ('duplicate slug',   $v$1,'state','x','x','usa/california',201,'201.1',NULL,NULL,NULL$v$, '23505', 'location_slug_key'),
 ('duplicate id',     $v$9065,'city','x','x','usa/x',178305,'201.206.178305.9065',NULL,NULL,NULL$v$, '23505', 'location_pkey'),
 ('country w/ parent',$v$1,'country','x','x','x',201,'201.1',NULL,NULL,NULL$v$, '23514', 'location_parent_by_type'),
 ('missing parent',   $v$1,'state','x','x','x',NULL,'1',NULL,NULL,NULL$v$, '23514', 'location_parent_by_type'),
 ('own parent',       $v$1,'state','x','x','x',1,'1.1',NULL,NULL,NULL$v$, '23514', 'location_not_own_parent'),
 ('unknown parent',   $v$1,'state','x','x','x',999,'999.1',NULL,NULL,NULL$v$, '23503', 'location_parent_fk'),
 ('wrong ancestors',  $v$1,'city','x','x','x',178305,'201.178305.1',NULL,NULL,NULL$v$, '23503', 'location_parent_fk'),
 ('path not self',    $v$1,'state','x','x','x',201,'201.2',NULL,NULL,NULL$v$, '23514', 'location_path_ends_with_self'),
 ('lat range',        $v$1,'state','x','x','x',201,'201.1',91,0,NULL$v$, '23514', 'location_lat_range'),
 ('lng range',        $v$1,'state','x','x','x',201,'201.1',0,181,NULL$v$, '23514', 'location_lng_range'),
 ('half a center',    $v$1,'state','x','x','x',201,'201.1',10,NULL,NULL$v$, '23514', 'location_center_complete'),
 ('unknown type',     $v$1,'region','x','x','x',201,'201.1',NULL,NULL,NULL$v$, '22P02', NULL),
 ('missing name',     $v$1,'state',NULL,'x','x',201,'201.1',NULL,NULL,NULL$v$, '23502', NULL),
 ('blank short name', $v$1,'state','x',' ','x',201,'201.1',NULL,NULL,NULL$v$, '23514', 'location_short_name_not_blank'),
 ('colon in slug',    $v$1,'state','x','x','usa:x',201,'201.1',NULL,NULL,NULL$v$, '23514', 'location_slug_format'),
 ('bad country code', $v$1,'state','x','x','x',201,'201.1',NULL,NULL,'usa'$v$, '23514', 'location_country_code_format')
) AS t(label, vals, state, cname);

SELECT pg_temp.expect_error('cycle',
    $q$UPDATE location SET parent_id = 800128, path = '201.206.178305.800128.206' WHERE location_id = 206$q$,
    '23503', 'location_parent_fk');

-- location_nearby
SELECT pg_temp.expect_error('nearby self',
    'INSERT INTO location_nearby VALUES (206, 206)', '23514', 'location_nearby_not_self');
SELECT pg_temp.expect_error('nearby unknown source',
    'INSERT INTO location_nearby VALUES (999, 206)', '23503', 'location_nearby_location_fk');
SELECT pg_temp.expect_error('nearby unknown target',
    'INSERT INTO location_nearby VALUES (206, 999)', '23503', 'location_nearby_nearby_fk');
SELECT pg_temp.expect_error('nearby duplicate',
    'INSERT INTO location_nearby VALUES (178305, 9065)', '23505', 'location_nearby_pkey');

-- Step 2 valid data (EX-00001, feed 12 and group 123 are fake)
INSERT INTO property VALUES (123, 800128, 'Hotel Zoe Fisherman''s Wharf', 37.806415, -122.414234);
INSERT INTO amenity VALUES (1,'Air Conditioner'), (10,'Parking'), (15,'View'), (27,'EV Charge Station');
INSERT INTO property_type VALUES
    (1, 'Hotel'), (2, 'Aparthotel'), (3, 'Guesthouse'), (4, 'Inn'), (5, 'Resort');
INSERT INTO listing (listing_id, property_group_id, feed, partner_id, name, slug, property_type_id,
                     lat, lng, price, partner_url)
VALUES
 ('BC-57332', 123, 11, '57332', 'Hotel Zoe Fisherman''s Wharf', 'hotel-zoe-fisherman-s-wharf',
  1, 37.806415, -122.414234, 160.28, 'https://example.com/a'),
 ('EX-00001', 123, 12, '00001', 'Hotel Zoe Fisherman''s Wharf', 'hotel-zoe-fisherman-s-wharf',
  1, 37.806420, -122.414230, 171.5, 'https://example.com/b');
INSERT INTO listing_amenity VALUES
 ('BC-57332',27,1), ('BC-57332',10,2), ('BC-57332',1,NULL), ('BC-57332',15,NULL), ('EX-00001',10,1);

DO $$ BEGIN
    ASSERT (SELECT count(*) FROM listing WHERE property_group_id = 123) = 2, 'two offers';
    RAISE NOTICE 'PASS two listings share one property';
END $$;

SELECT pg_temp.expect_error(t.label, format(
    'INSERT INTO property VALUES (%s)', t.vals), t.state, t.cname)
FROM (VALUES
 ('property duplicate id',     $v$123,800128,'x',0,0$v$,  '23505', 'property_pkey'),
 ('property unknown location', $v$1,999,'x',0,0$v$,       '23503', 'property_location_fk'),
 ('property no location',      $v$1,NULL,'x',0,0$v$,      '23502', NULL),
 ('property no coordinates',   $v$1,800128,'x',NULL,0$v$, '23502', NULL),
 ('property lat range',        $v$1,800128,'x',91,0$v$,   '23514', 'property_lat_range'),
 ('property lng range',        $v$1,800128,'x',0,181$v$,  '23514', 'property_lng_range'),
 ('property blank name',       $v$1,800128,' ',0,0$v$,    '23514', 'property_name_not_blank')
) AS t(label, vals, state, cname);

SELECT pg_temp.expect_error(t.label, format(
    'INSERT INTO amenity VALUES (%s)', t.vals), t.state, t.cname)
FROM (VALUES
 ('amenity duplicate id', $v$10,'x'$v$,  '23505', 'amenity_pkey'),
 ('amenity no name',      $v$99,NULL$v$, '23502', NULL),
 ('amenity blank name',   $v$99,' '$v$,  '23514', 'amenity_name_not_blank')
) AS t(label, vals, state, cname);

SELECT pg_temp.expect_error(t.label, format(
    'INSERT INTO listing SELECT (jsonb_populate_record(l, %L::jsonb)).* FROM listing l WHERE listing_id = ''BC-57332''',
    '{"listing_id":"T-1","partner_id":"t1"}'::jsonb || t.patch::jsonb), t.state, t.cname)
FROM (VALUES
 ('duplicate listing id',  '{"listing_id":"BC-57332"}', '23505', 'listing_pkey'),
 ('duplicate feed offer',  '{"partner_id":"57332"}',    '23505', 'listing_feed_partner_key'),
 ('unknown property',      '{"property_group_id":999}', '23503', 'listing_property_fk'),
 ('missing price',         '{"price":null}',            '23502', NULL),
 ('missing partner url',   '{"partner_url":null}',      '23502', NULL),
 ('missing listing name',  '{"name":null}',             '23502', NULL),
 ('blank partner id',      '{"partner_id":" "}',        '23514', 'listing_text_not_blank'),
 ('negative price',        '{"price":-1}',              '23514', 'listing_price_valid'),
 ('NaN price',             '{"price":"NaN"}',           '23514', 'listing_price_valid'),
 ('score above 10',        '{"review_score":10.1}',     '23514', 'listing_review_score_range'),
 ('stars above 5',         '{"star_rating":5.1}',       '23514', 'listing_star_rating_range'),
 ('negative distance',     '{"distance_km":-1}',        '23514', 'listing_distance_valid'),
 ('negative room size',    '{"room_size_sqft":-1}',     '23514', 'listing_room_size_valid'),
 ('negative reviews',      '{"review_count":-1}',       '23514', 'listing_counts_not_negative'),
 ('negative bedrooms',     '{"bedrooms":-1}',           '23514', 'listing_counts_not_negative'),
 ('negative bathrooms',    '{"bathrooms":-1}',          '23514', 'listing_counts_not_negative'),
 ('negative occupancy',    '{"occupancy":-1}',          '23514', 'listing_counts_not_negative'),
 ('listing lat range',     '{"lat":91}',                '23514', 'listing_lat_range'),
 ('listing lng range',     '{"lng":181}',               '23514', 'listing_lng_range')
) AS t(label, patch, state, cname);

SELECT pg_temp.expect_error('unknown property type',
    $q$INSERT INTO listing SELECT (jsonb_populate_record(l, '{"listing_id":"T-2","partner_id":"t2","property_group_id":123,"property_type_id":999,"feed":99}'::jsonb)).* FROM listing l WHERE listing_id = 'BC-57332'$q$,
    '23503', 'listing_property_type_fk');

SELECT pg_temp.expect_error(t.label, format(
    'INSERT INTO listing_amenity VALUES (%s)', t.vals), t.state, t.cname)
FROM (VALUES
 ('duplicate amenity',     $v$'BC-57332',10,NULL$v$, '23505', 'listing_amenity_pkey'),
 ('duplicate top rank',    $v$'EX-00001',15,1$v$,    '23505', 'listing_amenity_rank_key'),
 ('rank zero',             $v$'EX-00001',15,0$v$,    '23514', 'listing_amenity_rank_positive'),
 ('unknown listing',       $v$'NOPE',10,NULL$v$,     '23503', 'listing_amenity_listing_fk'),
 ('unknown amenity',       $v$'EX-00001',999,NULL$v$,'23503', 'listing_amenity_amenity_fk')
) AS t(label, vals, state, cname);

-- Step 3
UPDATE listing SET review_score = 8.4, distance_km = 2.90 WHERE listing_id = 'BC-57332';
UPDATE listing SET review_score = 8.2, distance_km = 2.90 WHERE listing_id = 'EX-00001';
\ir queries.sql

DO $$ BEGIN
    ASSERT (SELECT count(*) FROM location_stats) = 6, 'row per location';
    ASSERT (SELECT count(*) FROM location_stats
            WHERE listing_count = 2 AND review_score_total = 16.6
              AND scored_listing_count = 2) = 4, 'rollup';
    ASSERT (SELECT count(*) FROM location_stats WHERE listing_count = 0) = 2, 'empty';
    RAISE NOTICE 'PASS stats roll up to ancestors';
    PERFORM check_import();
    RAISE NOTICE 'PASS valid data passes check_import';
    ASSERT NOT EXISTS (SELECT 1 FROM suspect_distance), 'false positive';
END $$;

SELECT pg_temp.expect_error(t.label, t.stmt, t.state, t.cname)
FROM (VALUES
 ('stats duplicate',        $q$INSERT INTO location_stats VALUES (201,0,0,0,now())$q$, '23505', 'location_stats_pkey'),
 ('stats unknown location', $q$INSERT INTO location_stats VALUES (999,0,0,0,now())$q$, '23503', 'location_stats_location_fk'),
 ('stats no timestamp',     $q$INSERT INTO location_stats VALUES (999,0,0,0,NULL)$q$,  '23502', NULL),
 ('stats negative count',   $q$UPDATE location_stats SET listing_count = -1 WHERE location_id = 9065$q$, '23514', 'location_stats_count_not_negative'),
 ('stats scored > count',   $q$UPDATE location_stats SET scored_listing_count = 1 WHERE location_id = 9065$q$, '23514', 'location_stats_scored_range'),
 ('stats total too high',   $q$UPDATE location_stats SET review_score_total = 1 WHERE location_id = 9065$q$, '23514', 'location_stats_total_range'),
 ('stats NaN total',        $q$UPDATE location_stats SET review_score_total = 'NaN' WHERE location_id = 9065$q$, '23514', 'location_stats_total_range'),
 ('orphan property',        $q$INSERT INTO property VALUES (999,800128,'Orphan',0,0); SELECT check_import()$q$, '23514', 'property_has_listing'),
 ('distance without city',  $q$UPDATE property SET location_id = 206 WHERE property_group_id = 123; SELECT check_import()$q$, '23514', 'distance_requires_city'),
 ('location without stats', $q$DELETE FROM location_stats WHERE location_id = 9065; SELECT check_import()$q$, '23514', 'location_has_stats')
) AS t(label, stmt, state, cname);

UPDATE listing SET distance_km = 0.32 WHERE listing_id = 'BC-57332';
DO $$ BEGIN
    ASSERT (SELECT straight_line_km FROM suspect_distance
            WHERE listing_id = 'BC-57332') BETWEEN 2.1 AND 2.3, 'not reported';
    RAISE NOTICE 'PASS impossible distance is reported';
END $$;

INSERT INTO location (location_id, type, name, short_name, slug, parent_id, path) VALUES
 (8250,   'city', 'Half Moon Bay', 'Half Moon Bay', 'usa/california/half-moon-bay', 206, '201.206.8250'),
 (179362, 'city', 'El Granada', 'El Granada', 'usa/california/half-moon-bay/el-granada', 8250, '201.206.8250.179362');
DO $$ BEGIN
    ASSERT (SELECT city_id FROM location_city WHERE location_id = 179362) = 179362, 'nearest';
    ASSERT (SELECT city_id FROM location_city WHERE location_id = 206) IS NULL, 'no city';
    RAISE NOTICE 'PASS nearest city is chosen';
END $$;

SELECT pg_temp.expect_error('country with deep path',
    $q$INSERT INTO location (location_id, type, name, short_name, slug, path)
       VALUES (1, 'country', 'x', 'x', 'x', '201.1')$q$,
    '23514', 'location_root_path');
    
ROLLBACK;