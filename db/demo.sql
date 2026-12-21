\set ON_ERROR_STOP on
\if :{?slug} \else \set slug 'usa:california:san-francisco' \endif
\if :{?cursor} \else \set cursor '' \endif
\if :{?limit} \else \set limit 20 \endif
\o /dev/null
\ir queries.sql
\o
EXECUTE get_location(replace(:'slug', ':', '/')) \gset
EXECUTE get_ancestors(:location_id) \gset
EXECUTE get_nearby(:location_id) \gset
EXECUTE get_stats(:location_id) \gset
CREATE TEMP TABLE page AS EXECUTE get_page(:'path', :'cursor', :limit + 1);
SELECT coalesce(array_agg(listing_id), '{}')::text AS ids
FROM (SELECT listing_id FROM page ORDER BY listing_id LIMIT :limit) s \gset
CREATE TEMP TABLE amen AS EXECUTE get_amenities(:'ids');

SELECT jsonb_pretty(jsonb_build_object(
    'GeoInfo', :'geo'::jsonb || :'anc'::jsonb || :'nearby'::jsonb,
    'Result', :'stats'::jsonb
        || jsonb_build_object('Items', coalesce((
               SELECT jsonb_agg(jsonb_set(s.item, '{Property}',
                          (s.item->'Property') || coalesce(a.amenities, '{}'))
                      ORDER BY s.listing_id)
               FROM (SELECT * FROM page ORDER BY listing_id LIMIT :limit) s
               LEFT JOIN amen a USING (listing_id)), '[]'))
        || CASE WHEN (SELECT count(*) FROM page) > :limit
                THEN jsonb_build_object('NextCursor',
                     (SELECT listing_id FROM page ORDER BY listing_id OFFSET :limit - 1 LIMIT 1))
                ELSE '{}' END));