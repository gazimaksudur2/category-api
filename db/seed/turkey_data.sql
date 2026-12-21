\set ON_ERROR_STOP on
BEGIN;

-- These properties and listings are synthetic demo data.
INSERT INTO location (location_id, type, name, short_name, slug, parent_id, path,
                      country_code, lat, lng) VALUES
 (992000, 'country', 'Turkey', 'Turkey', 'turkey', NULL, '992000', 'TR', NULL, NULL),
 (992001, 'state', 'Istanbul Province', 'Istanbul', 'turkey/istanbul', 992000,
  '992000.992001', NULL, NULL, NULL),
 (992010, 'city', 'Istanbul, Turkey', 'Istanbul', 'turkey/istanbul/istanbul', 992001,
  '992000.992001.992010', NULL, 41.0082, 28.9784),
 (992011, 'neighborhood', 'Sultanahmet, Istanbul', 'Sultanahmet',
  'turkey/istanbul/istanbul/sultanahmet', 992010, '992000.992001.992010.992011',
  NULL, 41.0054, 28.9768),
 (992012, 'neighborhood', 'Taksim, Istanbul', 'Taksim',
  'turkey/istanbul/istanbul/taksim', 992010, '992000.992001.992010.992012',
  NULL, 41.0370, 28.9850),
 (992013, 'neighborhood', 'Karakoy, Istanbul', 'Karakoy',
  'turkey/istanbul/istanbul/karakoy', 992010, '992000.992001.992010.992013',
  NULL, 41.0226, 28.9744),
 (992002, 'state', 'Antalya Province', 'Antalya', 'turkey/antalya', 992000,
  '992000.992002', NULL, NULL, NULL),
 (992020, 'city', 'Antalya, Turkey', 'Antalya', 'turkey/antalya/antalya', 992002,
  '992000.992002.992020', NULL, 36.8969, 30.7133),
 (992021, 'neighborhood', 'Kaleici, Antalya', 'Kaleici',
  'turkey/antalya/antalya/kaleici', 992020, '992000.992002.992020.992021',
  NULL, 36.8841, 30.7056),
 (992022, 'neighborhood', 'Lara, Antalya', 'Lara',
  'turkey/antalya/antalya/lara', 992020, '992000.992002.992020.992022',
  NULL, 36.8579, 30.7900),
 (992003, 'state', 'Nevsehir Province', 'Nevsehir', 'turkey/nevsehir', 992000,
  '992000.992003', NULL, NULL, NULL),
 (992030, 'city', 'Goreme, Turkey', 'Goreme', 'turkey/nevsehir/goreme', 992003,
  '992000.992003.992030', NULL, 38.6431, 34.8280),
 (992031, 'neighborhood', 'Goreme Center', 'Goreme Center',
  'turkey/nevsehir/goreme/center', 992030, '992000.992003.992030.992031',
  NULL, 38.6435, 34.8283)
ON CONFLICT (location_id) DO NOTHING;

INSERT INTO location_nearby (location_id, nearby_location_id) VALUES
 (992010, 992001), (992010, 992011), (992010, 992012), (992010, 992013),
 (992020, 992002), (992020, 992021), (992020, 992022),
 (992030, 992003), (992030, 992031)
ON CONFLICT DO NOTHING;

INSERT INTO property (property_group_id, location_id, name, lat, lng) VALUES
 (20001, 992011, 'Sultanahmet Garden Hotel', 41.0058, 28.9774),
 (20002, 992011, 'Blue Mosque Guesthouse', 41.0061, 28.9759),
 (20003, 992012, 'Taksim Square Suites', 41.0365, 28.9842),
 (20004, 992013, 'Karakoy Harbor Inn', 41.0221, 28.9751),
 (20005, 992021, 'Kaleici Stone House', 36.8845, 30.7062),
 (20006, 992022, 'Lara Coast Hotel', 36.8585, 30.7890),
 (20007, 992031, 'Goreme Cave Suites', 38.6437, 34.8278),
 (20008, 992031, 'Cappadocia View Inn', 38.6428, 34.8291)
ON CONFLICT (property_group_id) DO NOTHING;

INSERT INTO listing (listing_id, property_group_id, feed, partner_id, name, slug,
    property_type, lat, lng, price, partner_url, display_address, distance_km,
    review_score, review_count, star_rating, bedrooms, bathrooms, occupancy,
    room_size_sqft, eco_friendly, feature_image, partner_property_type, updated_at)
VALUES
 ('TR-00001', 20001, 21, 'TR-DEMO-00001', 'Sultanahmet Garden Hotel', 'sultanahmet-garden-hotel',
  'Hotel', 41.0058, 28.9774, 112.00, 'https://example.com/turkey/sultanahmet-garden',
  'Sultanahmet, Istanbul, Turkey', 1.2, 8.7, 428, 4, 18, 18, 36, 420, true,
  'dummy-turkey-00001', 'Hotels', '2026-12-01T10:00:00+00'),
 ('TR-00002', 20001, 22, 'TR-DEMO-00002', 'Sultanahmet Garden Hotel', 'sultanahmet-garden-hotel',
  'Hotel', 41.0059, 28.9775, 119.50, 'https://example.com/partner/turkey/sultanahmet-garden',
  'Sultanahmet, Istanbul, Turkey', 1.3, 8.5, 217, 4, 18, 18, 36, 420, true,
  'dummy-turkey-00002', 'Hotels', '2026-12-02T10:00:00+00'),
 ('TR-00003', 20002, 21, 'TR-DEMO-00003', 'Blue Mosque Guesthouse', 'blue-mosque-guesthouse',
  'Guesthouse', 41.0061, 28.9759, 76.00, 'https://example.com/turkey/blue-mosque-guesthouse',
  'Sultanahmet, Istanbul, Turkey', 1.1, 9.0, 164, 3, 8, 8, 16, 260, false,
  'dummy-turkey-00003', 'Guesthouses', '2026-12-03T10:00:00+00'),
 ('TR-00004', 20003, 21, 'TR-DEMO-00004', 'Taksim Square Suites', 'taksim-square-suites',
  'Aparthotel', 41.0365, 28.9842, 138.00, 'https://example.com/turkey/taksim-square-suites',
  'Taksim, Istanbul, Turkey', 4.0, 8.3, 306, 4, 12, 12, 24, 510, false,
  'dummy-turkey-00004', 'Aparthotels', '2026-12-04T10:00:00+00'),
 ('TR-00005', 20004, 22, 'TR-DEMO-00005', 'Karakoy Harbor Inn', 'karakoy-harbor-inn',
  'Hotel', 41.0221, 28.9751, 95.00, 'https://example.com/partner/turkey/karakoy-harbor',
  'Karakoy, Istanbul, Turkey', 2.0, 8.1, 192, 3, 10, 10, 20, 330, true,
  'dummy-turkey-00005', 'Hotels', '2026-12-05T10:00:00+00'),
 ('TR-00006', 20005, 21, 'TR-DEMO-00006', 'Kaleici Stone House', 'kaleici-stone-house',
  'Guesthouse', 36.8845, 30.7062, 88.00, 'https://example.com/turkey/kaleici-stone-house',
  'Kaleici, Antalya, Turkey', 2.0, 9.1, 251, 4, 7, 7, 14, 290, true,
  'dummy-turkey-00006', 'Guesthouses', '2026-12-06T10:00:00+00'),
 ('TR-00007', 20006, 21, 'TR-DEMO-00007', 'Lara Coast Hotel', 'lara-coast-hotel',
  'Resort', 36.8585, 30.7890, 164.00, 'https://example.com/turkey/lara-coast-hotel',
  'Lara, Antalya, Turkey', 9.5, 8.6, 783, 5, 42, 42, 84, 640, true,
  'dummy-turkey-00007', 'Resorts', '2026-12-07T10:00:00+00'),
 ('TR-00008', 20006, 22, 'TR-DEMO-00008', 'Lara Coast Hotel', 'lara-coast-hotel',
  'Resort', 36.8586, 30.7891, 172.00, 'https://example.com/partner/turkey/lara-coast-hotel',
  'Lara, Antalya, Turkey', 9.6, 8.4, 529, 5, 42, 42, 84, 640, true,
  'dummy-turkey-00008', 'Resorts', '2026-12-08T10:00:00+00'),
 ('TR-00009', 20007, 21, 'TR-DEMO-00009', 'Goreme Cave Suites', 'goreme-cave-suites',
  'Hotel', 38.6437, 34.8278, 128.00, 'https://example.com/turkey/goreme-cave-suites',
  'Goreme, Nevsehir, Turkey', 1.0, 9.3, 604, 4, 14, 14, 28, 380, true,
  'dummy-turkey-00009', 'Hotels', '2026-12-09T10:00:00+00'),
 ('TR-00010', 20008, 22, 'TR-DEMO-00010', 'Cappadocia View Inn', 'cappadocia-view-inn',
  'Inn', 38.6428, 34.8291, 103.00, 'https://example.com/partner/turkey/cappadocia-view',
  'Goreme, Nevsehir, Turkey', 1.1, 8.9, 338, 3, 9, 9, 18, 310, false,
  'dummy-turkey-00010', 'Inns', '2026-12-10T10:00:00+00')
ON CONFLICT (listing_id) DO NOTHING;

INSERT INTO listing_amenity (listing_id, amenity_id, top_rank) VALUES
 ('TR-00001', 7, 1), ('TR-00001', 10, 2), ('TR-00001', 34, 3), ('TR-00001', 15, 4),
 ('TR-00002', 7, 1), ('TR-00002', 10, 2), ('TR-00003', 7, 1), ('TR-00003', 14, 2),
 ('TR-00004', 7, 1), ('TR-00004', 10, 2), ('TR-00005', 7, 1), ('TR-00005', 15, 2),
 ('TR-00006', 7, 1), ('TR-00006', 34, 2), ('TR-00007', 7, 1), ('TR-00007', 10, 2),
 ('TR-00008', 7, 1), ('TR-00009', 7, 1), ('TR-00009', 15, 2), ('TR-00010', 7, 1)
ON CONFLICT (listing_id, amenity_id) DO NOTHING;

SELECT setval(pg_get_serial_sequence('property', 'property_group_id')::regclass,
              (SELECT max(property_group_id) FROM property), true);

DELETE FROM location_stats;
\ir ../queries.sql
SELECT check_import();
COMMIT;
