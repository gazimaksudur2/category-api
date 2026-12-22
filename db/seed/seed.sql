\set ON_ERROR_STOP on
BEGIN;

-- Full names other than San Francisco's are placeholders
INSERT INTO location (location_id, type, name, short_name, slug, parent_id, path,
                      country_code, lat, lng, google_place_id) VALUES
 (201, 'country', 'USA', 'USA', 'usa', NULL, '201', 'US', NULL, NULL, NULL),
 (206, 'state', 'California', 'California', 'usa/california', 201, '201.206', NULL, NULL, NULL, NULL),
 (178305, 'city', 'San Francisco, California, USA', 'San Francisco', 'usa/california/san-francisco',
  206, '201.206.178305', NULL, 37.7874, -122.4082, 'ChIJIQBpAG2ahYAR_6128GcTUEo'),
 (9065, 'city', 'Pacifica', 'Pacifica', 'usa/california/pacifica', 206, '201.206.9065',
  NULL, NULL, NULL, NULL),
 (800128, 'neighborhood', 'Fisherman''s Wharf', 'Fisherman''s Wharf',
  'usa/california/san-francisco/fisherman-s-wharf', 178305, '201.206.178305.800128',
  NULL, NULL, NULL, NULL);

INSERT INTO location_nearby VALUES (178305, 206), (178305, 9065), (178305, 800128);

-- PG-000123, EX-00001, feed 12 and the distances are FAKE demo values
INSERT INTO property VALUES (123, 800128, 'Hotel Zoe Fisherman''s Wharf', 37.806415, -122.414234);

INSERT INTO amenity VALUES (1, 'Air Conditioner'), (2, 'Balcony/Terrace'),
    (10, 'Parking'), (15, 'View'), (27, 'EV Charge Station');

INSERT INTO listing (listing_id, property_group_id, feed, partner_id, name, slug, property_type,
    lat, lng, price, partner_url, display_address, distance_km, review_score, review_count,
    star_rating, bedrooms, bathrooms, occupancy, room_size_sqft, eco_friendly, pet_friendly, feature_image,
    partner_property_type, updated_at)
VALUES
 ('BC-57332', 123, 11, '57332', 'Hotel Zoe Fisherman''s Wharf', 'hotel-zoe-fisherman-s-wharf',
  'Hotel', 37.806415, -122.414234, 160.28,
  'https://www.booking.com/hotel/us/zoe-fishermanswharf.html?aid=affiliate_id',
  'San Francisco, CA, USA', 2.90, 8.4, 1203, 4, 11, 11, 34, 316.07, true, true, 'sample-image-key',
  'Hotels', '2026-12-10T16:10:25.373762+00:00'),
 ('EX-00001', 123, 12, '00001', 'Hotel Zoe Fisherman''s Wharf', 'hotel-zoe-fisherman-s-wharf',
  'Hotel', 37.806420, -122.414230, 171.5, 'https://example.com/partner-listing',
  'San Francisco, CA, USA', 2.90, 8.2, 640, 4, 11, 11, 34, 316.07, true, false, 'sample-image-key-2',
  'Hotels', '2026-12-10T16:10:25+00:00');

INSERT INTO listing_availability (listing_id, stay_date, available)
SELECT 'BC-57332', stay_date::date, true
FROM generate_series('2026-12-24'::date, '2026-12-26'::date, interval '1 day') stay_date;

INSERT INTO listing_amenity VALUES
 ('BC-57332', 27, 1), ('BC-57332', 10, 2), ('BC-57332', 2, 3), ('BC-57332', 15, 4),
 ('BC-57332', 1, NULL), ('EX-00001', 10, 1);

\ir ../queries.sql
SELECT check_import();
COMMIT;