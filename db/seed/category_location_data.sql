\set ON_ERROR_STOP on
BEGIN;

INSERT INTO location (location_id, type, name, short_name, slug, parent_id, path,
                      country_code, lat, lng) VALUES
 (993000, 'state', 'Florida', 'Florida', 'usa/florida', 201, '201.993000', NULL, NULL, NULL),
 (993010, 'city', 'Destin, Florida, USA', 'Destin', 'usa/florida/destin',
  993000, '201.993000.993010', NULL, 30.3935, -86.4958),
 (993011, 'neighborhood', 'Crystal Beach, Destin, Florida, USA', 'Crystal Beach',
  'usa/florida/destin/crystal-beach', 993010, '201.993000.993010.993011',
  NULL, 30.3834, -86.4259),
 (993012, 'neighborhood', 'Holiday Isle, Destin, Florida, USA', 'Holiday Isle',
  'usa/florida/destin/holiday-isle', 993010, '201.993000.993010.993012',
  NULL, 30.3827, -86.5054)
ON CONFLICT (location_id) DO NOTHING;

INSERT INTO location_nearby (location_id, nearby_location_id) VALUES
    (993010, 993000),
    (993010, 993011),
    (993010, 993012)
ON CONFLICT DO NOTHING;

CREATE TEMP TABLE category_demo_listing (
    location_slug text NOT NULL,
    listing_id text NOT NULL,
    property_name text NOT NULL,
    property_type_id integer NOT NULL,
    lat numeric NOT NULL,
    lng numeric NOT NULL,
    price numeric NOT NULL,
    review_score numeric NOT NULL,
    review_count integer NOT NULL,
    star_rating numeric NOT NULL,
    occupancy integer NOT NULL,
    room_size_sqft numeric NOT NULL,
    eco_friendly boolean NOT NULL,
    pet_friendly boolean NOT NULL,
    amenity_ids integer[] NOT NULL
) ON COMMIT DROP;

INSERT INTO category_demo_listing VALUES
 ('usa', 'CAT-DEMO-USA-0001', 'Demo USA Stay', 1, 39.8283, -98.5795, 145, 8.1, 320, 3, 4, 420, true, true, ARRAY[7,10,11]),
 ('usa/california', 'CAT-DEMO-CA-0001', 'Demo California Guesthouse', 3, 36.7783, -119.4179, 125, 8.2, 180, 3, 3, 360, true, true, ARRAY[7,15,11]),
 ('usa/florida', 'CAT-DEMO-FL-0001', 'Demo Florida Aparthotel', 2, 27.6648, -81.5158, 155, 8.4, 210, 4, 4, 510, true, true, ARRAY[7,10,27]),
 ('usa/california/san-francisco', 'CAT-DEMO-SF-0001', 'Demo San Francisco Hotel', 1, 37.7749, -122.4194, 189, 8.6, 540, 4, 2, 390, true, false, ARRAY[7,10,27]),
 ('usa/california/los-angeles', 'CAT-DEMO-LA-0001', 'Demo Los Angeles Aparthotel', 2, 34.0522, -118.2437, 172, 8.3, 410, 4, 4, 580, false, true, ARRAY[7,10,14]),
 ('usa/florida/destin', 'CAT-DEMO-DESTIN-0001', 'Demo Destin Resort', 5, 30.3935, -86.4958, 215, 8.8, 620, 4, 6, 720, true, true, ARRAY[7,10,15,27]),
 ('usa/california/san-francisco/fisherman-s-wharf', 'CAT-DEMO-WHARF-0001', 'Demo Fishermans Wharf Hotel', 1, 37.8080, -122.4177, 205, 8.5, 370, 4, 3, 440, true, true, ARRAY[7,10,15]),
 ('usa/california/san-francisco/union-square', 'CAT-DEMO-UNION-0001', 'Demo Union Square Inn', 4, 37.7879, -122.4074, 168, 8.0, 295, 3, 2, 330, false, true, ARRAY[7,11,14]),
 ('usa/california/los-angeles/hollywood', 'CAT-DEMO-HOLLYWOOD-0001', 'Demo Hollywood Guesthouse', 3, 34.1022, -118.3267, 142, 8.1, 260, 3, 2, 350, true, false, ARRAY[7,15,59]),
 ('usa/california/los-angeles/venice', 'CAT-DEMO-VENICE-0001', 'Demo Venice Beach Resort', 5, 33.9850, -118.4695, 225, 8.7, 490, 5, 4, 640, true, true, ARRAY[7,10,15,27]),
 ('usa/florida/destin/crystal-beach', 'CAT-DEMO-CRYSTAL-0001', 'Demo Crystal Beach Resort', 5, 30.3834, -86.4259, 235, 9.0, 330, 5, 6, 760, true, true, ARRAY[7,10,15,27]),
 ('usa/florida/destin/holiday-isle', 'CAT-DEMO-HOLIDAY-0001', 'Demo Holiday Isle Inn', 4, 30.3827, -86.5054, 195, 8.5, 285, 4, 4, 520, false, true, ARRAY[7,10,11]);

INSERT INTO property (location_id, name, lat, lng)
SELECT loc.location_id, seed.property_name, seed.lat, seed.lng
FROM category_demo_listing seed
JOIN location loc ON loc.slug = seed.location_slug
WHERE NOT EXISTS (
    SELECT 1
    FROM property existing
    WHERE existing.location_id = loc.location_id
      AND existing.name = seed.property_name
);

INSERT INTO listing (
    listing_id, property_group_id, feed, partner_id, name, slug, property_type_id,
    lat, lng, price, partner_url, display_address, review_score, review_count,
    star_rating, bedrooms, bathrooms, occupancy, room_size_sqft, eco_friendly,
    pet_friendly, feature_image, partner_property_type, updated_at)
SELECT seed.listing_id, property.property_group_id, 90, seed.listing_id,
       seed.property_name,
       lower(regexp_replace(seed.property_name, '[^A-Za-z0-9]+', '-', 'g')),
       seed.property_type_id, seed.lat, seed.lng, seed.price,
       'https://example.com/demo/' || lower(seed.listing_id),
       CASE loc.type
           WHEN 'country' THEN loc.short_name
           WHEN 'state' THEN concat_ws(', ', loc.short_name, country.short_name)
           WHEN 'city' THEN concat_ws(', ', city.short_name, country.short_name)
           ELSE concat_ws(', ', loc.short_name, city.short_name, country.short_name)
       END,
       seed.review_score, seed.review_count, seed.star_rating,
       2, 1, seed.occupancy, seed.room_size_sqft, seed.eco_friendly,
       seed.pet_friendly, 'category-demo-' || lower(seed.listing_id),
       pt.name, timestamptz '2026-12-22 00:00:00+00'
FROM category_demo_listing seed
JOIN location loc ON loc.slug = seed.location_slug
JOIN property ON property.location_id = loc.location_id
              AND property.name = seed.property_name
JOIN property_type pt ON pt.property_type_id = seed.property_type_id
LEFT JOIN location_city nearest ON nearest.location_id = loc.location_id
LEFT JOIN location city ON city.location_id = nearest.city_id
LEFT JOIN location country ON country.location_id = (
    SELECT ancestor.location_id
    FROM unnest(string_to_array(loc.path::text, '.')) AS path_id(id)
    JOIN location ancestor ON ancestor.location_id = path_id.id::bigint
    WHERE ancestor.type = 'country'
)
WHERE NOT EXISTS (
    SELECT 1 FROM listing existing WHERE existing.listing_id = seed.listing_id
)
ON CONFLICT (feed, partner_id) DO NOTHING;

UPDATE listing existing
SET display_address = CASE loc.type
        WHEN 'country' THEN loc.short_name
        WHEN 'state' THEN concat_ws(', ', loc.short_name, country.short_name)
        WHEN 'city' THEN concat_ws(', ', city.short_name, country.short_name)
        ELSE concat_ws(', ', loc.short_name, city.short_name, country.short_name)
    END
FROM category_demo_listing seed
JOIN location loc ON loc.slug = seed.location_slug
LEFT JOIN location_city nearest ON nearest.location_id = loc.location_id
LEFT JOIN location city ON city.location_id = nearest.city_id
LEFT JOIN location country ON country.location_id = (
    SELECT ancestor.location_id
    FROM unnest(string_to_array(loc.path::text, '.')) AS path_id(id)
    JOIN location ancestor ON ancestor.location_id = path_id.id::bigint
    WHERE ancestor.type = 'country'
)
WHERE existing.listing_id = seed.listing_id;

INSERT INTO listing_amenity (listing_id, amenity_id, top_rank)
SELECT listing.listing_id, selected.amenity_id, selected.rank::smallint
FROM category_demo_listing seed
JOIN listing ON listing.listing_id = seed.listing_id
CROSS JOIN LATERAL unnest(seed.amenity_ids) WITH ORDINALITY
    AS selected(amenity_id, rank)
ON CONFLICT (listing_id, amenity_id) DO NOTHING;

DELETE FROM location_stats;
\ir ../queries.sql
SELECT check_import();
COMMIT;
