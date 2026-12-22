BEGIN;

ALTER TABLE listing
    ADD COLUMN IF NOT EXISTS pet_friendly boolean;

CREATE TABLE IF NOT EXISTS listing_availability (
    listing_id text    COLLATE "C" NOT NULL,
    stay_date  date    NOT NULL,
    available  boolean NOT NULL,

    CONSTRAINT listing_availability_pkey PRIMARY KEY (listing_id, stay_date),
    CONSTRAINT listing_availability_listing_fk FOREIGN KEY (listing_id)
        REFERENCES listing (listing_id)
);

CREATE INDEX IF NOT EXISTS listing_availability_date_idx
    ON listing_availability (stay_date, listing_id)
    WHERE available;

COMMIT;
