\set ON_ERROR_STOP on
CREATE FUNCTION pg_temp.bench(q text, OUT ms numeric, OUT hit bigint,
                              OUT disk bigint, OUT pkey_scan boolean)
LANGUAGE plpgsql AS $$
DECLARE j json;
BEGIN
    EXECUTE 'EXPLAIN (ANALYZE, BUFFERS, FORMAT JSON) ' || q INTO j;  -- warm-up
    EXECUTE 'EXPLAIN (ANALYZE, BUFFERS, FORMAT JSON) ' || q INTO j;
    ms   := round((j->0->>'Execution Time')::numeric, 2);
    hit  := (j->0->'Plan'->>'Shared Hit Blocks')::bigint;
    disk := (j->0->'Plan'->>'Shared Read Blocks')::bigint;
    pkey_scan := j::text LIKE '%listing_pkey%';
END $$;

SELECT l.size, c.page, v.variant, b.*
FROM (VALUES ('1 small',   '900000002.901000011.902000201.903002001'),
             ('2 city',    '900000001.901000001.902000001'),
             ('3 country', '900000001')) AS l(size, path)
CROSS JOIN (VALUES ('first', ''), ('deep', 'SY-e')) AS c(page, after_id)
CROSS JOIN (VALUES
  ('planner', $q$SELECT l.listing_id FROM listing l
      JOIN property p USING (property_group_id) JOIN location loc USING (location_id)
      WHERE loc.path <@ %1$L::ltree AND l.listing_id > %2$L
      ORDER BY l.listing_id LIMIT 21$q$),
  ('walk', $q$SELECT l.listing_id FROM listing l
      WHERE l.listing_id > %2$L AND EXISTS (
          SELECT 1 FROM property p JOIN location loc USING (location_id)
          WHERE p.property_group_id = l.property_group_id
            AND loc.path <@ %1$L::ltree OFFSET 0)
      ORDER BY l.listing_id LIMIT 21$q$),
  ('gather', $q$WITH s AS MATERIALIZED (
          SELECT l.listing_id FROM listing l
          JOIN property p USING (property_group_id) JOIN location loc USING (location_id)
          WHERE loc.path <@ %1$L::ltree)
      SELECT listing_id FROM s WHERE listing_id > %2$L
      ORDER BY listing_id LIMIT 21$q$)
) AS v(variant, sql)
CROSS JOIN LATERAL pg_temp.bench(format(v.sql, l.path, c.after_id)) b
ORDER BY 1, 2 DESC, 3;

-- Real endpoint queries
\ir ../queries.sql
EXPLAIN (ANALYZE, BUFFERS, COSTS OFF) EXECUTE get_location('fake-1');
EXPLAIN (ANALYZE, BUFFERS, COSTS OFF) EXECUTE get_ancestors(902000001);
EXPLAIN (ANALYZE, BUFFERS, COSTS OFF) EXECUTE get_nearby(902000001);
EXPLAIN (ANALYZE, BUFFERS, COSTS OFF) EXECUTE get_stats(900000001);
EXPLAIN (ANALYZE, BUFFERS, COSTS OFF) EXECUTE get_page('900000001', 'SY-e', 21);
SELECT array_agg(listing_id)::text AS ids
FROM (SELECT listing_id FROM listing ORDER BY listing_id LIMIT 20) s \gset
EXPLAIN (ANALYZE, BUFFERS, COSTS OFF) EXECUTE get_amenities(:'ids');