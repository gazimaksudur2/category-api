-- Run once, after the import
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
LEFT JOIN rolled r USING (location_id);