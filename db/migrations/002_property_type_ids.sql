BEGIN;

CREATE TABLE property_type (
    property_type_id integer NOT NULL,
    name             text    NOT NULL,

    CONSTRAINT property_type_pkey PRIMARY KEY (property_type_id),
    CONSTRAINT property_type_name_key UNIQUE (name),
    CONSTRAINT property_type_id_positive CHECK (property_type_id > 0),
    CONSTRAINT property_type_name_not_blank CHECK (btrim(name) <> '')
);

INSERT INTO property_type (property_type_id, name) VALUES
    (1, 'Hotel'),
    (2, 'Aparthotel'),
    (3, 'Guesthouse'),
    (4, 'Inn'),
    (5, 'Resort');

INSERT INTO property_type (property_type_id, name)
WITH unknown_types AS (
    SELECT DISTINCT l.property_type AS name
    FROM listing l
    WHERE NOT EXISTS (
        SELECT 1 FROM property_type pt WHERE pt.name = l.property_type
    )
), numbered AS (
    SELECT name,
           (SELECT max(property_type_id) FROM property_type)
               + row_number() OVER (ORDER BY name)::integer AS property_type_id
    FROM unknown_types
)
SELECT property_type_id, name
FROM numbered;

ALTER TABLE listing ADD COLUMN property_type_id integer;

UPDATE listing l
SET property_type_id = pt.property_type_id
FROM property_type pt
WHERE pt.name = l.property_type;

ALTER TABLE listing DROP CONSTRAINT listing_text_not_blank;

ALTER TABLE listing
    ALTER COLUMN property_type_id SET NOT NULL,
    ADD CONSTRAINT listing_property_type_fk
        FOREIGN KEY (property_type_id) REFERENCES property_type (property_type_id),
    DROP COLUMN property_type;

ALTER TABLE listing ADD CONSTRAINT listing_text_not_blank CHECK (
    btrim(listing_id) <> '' AND btrim(partner_id) <> '' AND btrim(name) <> ''
    AND btrim(slug) <> '' AND btrim(partner_url) <> '');

CREATE INDEX listing_property_type_idx ON listing (property_type_id);

DROP TABLE IF EXISTS listing_availability;

COMMIT;