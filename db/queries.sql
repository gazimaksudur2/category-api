SET TIME ZONE 'UTC';

-- Stats: run after import. Re-running leaves existing rows alone.
INSERT INTO location_stats
WITH direct AS (
    SELECT p.location_id, count(*) AS n,
           coalesce(sum(l.review_score), 0) AS total,
           count(l.review_score) AS scored
    FROM listing l
    JOIN property p USING (property_group_id)
    GROUP BY p.location_id
), rolled AS (
    SELECT a.id::bigint AS location_id,
           sum(d.n) AS n, sum(d.total) AS total, sum(d.scored) AS scored
    FROM direct d
    JOIN location loc USING (location_id)
    CROSS JOIN LATERAL unnest(string_to_array(loc.path::text, '.')) AS a(id)
    GROUP BY a.id
)
SELECT loc.location_id, coalesce(r.n, 0), coalesce(r.total, 0), coalesce(r.scored, 0), now()
FROM location loc
LEFT JOIN rolled r USING (location_id)
ON CONFLICT (location_id) DO NOTHING;

-- 1. Location by slug (no row = 404)
PREPARE get_location(text) AS
SELECT location_id, path::text AS path,
       jsonb_strip_nulls(jsonb_build_object(
           'Center', CASE WHEN lat IS NOT NULL THEN jsonb_build_object(
                         'Type', 'Point', 'Coordinates', jsonb_build_array(lng, lat)) END,
           'Display', to_jsonb(string_to_array(slug, '/')),
           'GooglePlaceId', google_place_id,
           'LocationID', location_id::text,
           'Lat', lat::text, 'Lng', lng::text,
           'LocationSlug', slug, 'LocationType', type,
           'ShortName', short_name, 'Name', name)) AS geo
FROM location WHERE slug = $1;

-- 2. Ancestors
PREPARE get_ancestors(bigint) AS
SELECT jsonb_strip_nulls(jsonb_build_object(
           'Breadcrumbs', crumbs, 'Ancestors', ids,
           'Country', country, 'State', state, 'City', city,
           'CountryCode', country_code)) AS anc
FROM location_lineage WHERE location_id = $1;

-- 3. Nearby places
PREPARE get_nearby(bigint) AS
SELECT jsonb_build_object('LocationList', jsonb_build_object(
           'Regions', coalesce(jsonb_agg(entry ORDER BY location_id)
                          FILTER (WHERE type IN ('country', 'state')), '[]'),
           'Cities', coalesce(jsonb_agg(entry ORDER BY location_id)
                          FILTER (WHERE type = 'city'), '[]'),
           'Neighborhoods', coalesce(jsonb_agg(entry ORDER BY location_id)
                          FILTER (WHERE type = 'neighborhood'), '[]'))) AS nearby
FROM (
    SELECT x.location_id, x.type, jsonb_build_object(
               'LocationID', x.location_id::text, 'Name', x.short_name,
               'Slug', x.slug, 'Type', x.type) AS entry
    FROM location_nearby n
    JOIN location x ON x.location_id = n.nearby_location_id
    WHERE n.location_id = $1
) t;

-- 4. Stats
PREPARE get_stats(bigint) AS
SELECT jsonb_strip_nulls(jsonb_build_object(
           'Count', listing_count,
           'AverageRating', round(review_score_total / nullif(scored_listing_count, 0), 2),
           'UpdatedAt', updated_at)) AS stats
FROM location_stats WHERE location_id = $1;

-- 5. One page: (subtree path, cursor or '', limit + 1)
PREPARE get_page(ltree, text, integer) AS
WITH page AS MATERIALIZED (
    SELECT l.listing_id
    FROM listing l
    JOIN property p USING (property_group_id)
    JOIN location loc USING (location_id)
    WHERE loc.path <@ $1 AND l.listing_id > $2
    ORDER BY l.listing_id
    LIMIT $3
)
SELECT l.listing_id,
       jsonb_strip_nulls(jsonb_build_object(
           'ID', l.listing_id,
           'PropertyGroupID', 'PG-' || lpad(p.property_group_id::text,
               greatest(6, length(p.property_group_id::text)), '0'),
           'Feed', l.feed,
           'GeoInfo', jsonb_build_object(
               'Categories', g.crumbs, 'City', g.city, 'Country', g.country,
               'CountryCode', g.country_code, 'Display', l.display_address,
               'LocationID', p.location_id::text,
               'Lat', l.lat::text, 'Lng', l.lng::text,
               'DistanceFromCenter', to_char(l.distance_km, 'FM999999990.00') || ' km'),
           'Property', jsonb_build_object(
               'PropertyName', l.name, 'PropertySlug', l.slug,
               'PropertyTypeID', pt.property_type_id,
               'PropertyType', pt.name,
               'Counts', nullif(jsonb_strip_nulls(jsonb_build_object(
                   'Bedroom', l.bedrooms, 'Bathroom', l.bathrooms,
                   'Reviews', l.review_count, 'Occupancy', l.occupancy)), '{}'),
               'EcoFriendly', l.eco_friendly, 'PetFriendly', l.pet_friendly,
               'FeatureImage', l.feature_image,
               'Price', l.price, 'ReviewScore', l.review_score,
               'RoomSize', l.room_size_sqft, 'StarRating', l.star_rating,
               'UpdatedAt', l.updated_at),
           'Partner', jsonb_build_object(
               'ID', l.partner_id,
               'Name', CASE l.feed
                   WHEN 11 THEN 'Booking.com'
                   WHEN 12 THEN 'Expedia'
                   WHEN 13 THEN 'Vrbo'
                   WHEN 21 THEN 'Agoda'
                   WHEN 22 THEN 'Hotels.com'
                   WHEN 90 THEN 'Booking.com'
               END,
               'PropertyType', l.partner_property_type, 'URL', l.partner_url))) AS item
FROM page
JOIN listing l USING (listing_id)
JOIN property p USING (property_group_id)
JOIN property_type pt USING (property_type_id)
JOIN location_lineage g ON g.location_id = p.location_id
ORDER BY l.listing_id;

-- 6. Amenities for the whole page
PREPARE get_amenities(text[]) AS
SELECT la.listing_id, jsonb_build_object(
           'Amenities', jsonb_object_agg(a.amenity_id::text, a.name),
           'TopAmenities', coalesce(jsonb_agg(a.name
               ORDER BY la.top_rank) FILTER (WHERE la.top_rank IS NOT NULL), '[]'),
           'TopListedAmenities', coalesce(jsonb_agg(
               jsonb_build_object('ID', a.amenity_id::text, 'Name', a.name)
               ORDER BY la.top_rank) FILTER (WHERE la.top_rank IS NOT NULL), '[]')) AS amenities
FROM listing_amenity la
JOIN amenity a USING (amenity_id)
WHERE la.listing_id = ANY ($1)
GROUP BY la.listing_id;