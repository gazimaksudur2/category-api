CREATE INDEX location_path_gist ON location USING gist (path);
CREATE INDEX property_location_idx ON property (location_id);
CREATE INDEX listing_property_idx ON listing (property_group_id) INCLUDE (listing_id);