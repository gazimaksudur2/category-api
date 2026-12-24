package main

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"strconv"
	"strings"
	"time"

	"github.com/jackc/pgx/v5"
	"github.com/jackc/pgx/v5/pgxpool"
)

const timestampLayout = "2006-01-02T15:04:05.999999-07:00"

type store struct {
	db *pgxpool.Pool
}

func partnerName(feed int) string {
	switch feed {
	case 11, 90:
		return "Booking.com"
	case 12:
		return "Expedia"
	case 13:
		return "Vrbo"
	case 21:
		return "Agoda"
	case 22:
		return "Hotels.com"
	default:
		return ""
	}
}

type location struct {
	id            int64
	path          string
	slug          string
	locationType  string
	name          string
	shortName     string
	googlePlaceID *string
	lat           *string
	lng           *string
}

func (s store) location(ctx context.Context, slug string) (location, error) {
	var loc location
	err := s.db.QueryRow(ctx, `
		SELECT location_id, path::text, slug, type::text, name, short_name,
		       google_place_id, lat::text, lng::text
		FROM location
		WHERE slug = $1`, slug).Scan(
		&loc.id, &loc.path, &loc.slug, &loc.locationType, &loc.name, &loc.shortName,
		&loc.googlePlaceID, &loc.lat, &loc.lng)
	return loc, err
}

func (s store) ancestors(ctx context.Context, path string) ([]lineage, error) {
	rows, err := s.db.Query(ctx, `
		SELECT location_id::text, short_name, slug, type::text, country_code
		FROM location
		WHERE path @> $1::text::ltree
		ORDER BY nlevel(path)`, path)
	if err != nil {
		return nil, err
	}
	defer rows.Close()

	var result []lineage
	for rows.Next() {
		var entry lineage
		if err := rows.Scan(
			&entry.place.LocationID, &entry.place.Name, &entry.place.Slug,
			&entry.locationType, &entry.countryCode,
		); err != nil {
			return nil, err
		}
		entry.place.Type = entry.locationType
		entry.place.Display = strings.Split(entry.place.Slug, "/")
		result = append(result, entry)
	}
	if err := rows.Err(); err != nil {
		return nil, err
	}
	return result, nil
}

func (s store) nearby(ctx context.Context, locationID int64) (LocationList, error) {
	list := LocationList{
		Regions:       []Place{},
		Cities:        []Place{},
		Neighborhoods: []Place{},
	}
	rows, err := s.db.Query(ctx, `
		SELECT x.location_id::text, x.short_name, x.slug, x.type::text
		FROM location_nearby n
		JOIN location x ON x.location_id = n.nearby_location_id
		WHERE n.location_id = $1
		ORDER BY x.location_id`, locationID)
	if err != nil {
		return LocationList{}, err
	}
	defer rows.Close()

	for rows.Next() {
		var place Place
		if err := rows.Scan(&place.LocationID, &place.Name, &place.Slug, &place.Type); err != nil {
			return LocationList{}, err
		}
		switch place.Type {
		case "city":
			list.Cities = append(list.Cities, place)
		case "neighborhood":
			list.Neighborhoods = append(list.Neighborhoods, place)
		default:
			list.Regions = append(list.Regions, place)
		}
	}
	if err := rows.Err(); err != nil {
		return LocationList{}, err
	}
	return list, nil
}

func (s store) stats(ctx context.Context, locationID int64) (Result, error) {
	var result Result
	var average *string
	var updatedAt time.Time
	err := s.db.QueryRow(ctx, `
		SELECT listing_count,
		       round(review_score_total / nullif(scored_listing_count, 0), 2)::text,
		       updated_at
		FROM location_stats
		WHERE location_id = $1`, locationID).Scan(
		&result.Count, &average, &updatedAt)
	if err != nil {
		return Result{}, err
	}
	result.AverageRating = jsonNumber(average)
	result.UpdatedAt = updatedAt.UTC().Format(timestampLayout)
	return result, nil
}

const listingFilterSQL = `
		AND ($3::boolean IS NULL OR l.pet_friendly = $3)
		AND ($4::boolean IS NULL OR l.eco_friendly = $4)
		AND ($5::integer IS NULL OR l.occupancy >= $5)
		AND ($6::numeric IS NULL OR l.price >= $6)
		AND ($7::numeric IS NULL OR l.price <= $7)
		AND NOT EXISTS (
			SELECT 1 FROM unnest($8::integer[]) selected(amenity_id)
			WHERE NOT EXISTS (
				SELECT 1 FROM listing_amenity la
				WHERE la.listing_id = l.listing_id
				  AND la.amenity_id = selected.amenity_id
			)
		)
		AND (
			coalesce(cardinality($9::integer[]), 0) = 0
			OR l.property_type_id = ANY($9::integer[])
		)`

func filterArgs(filters listingFilters) []any {
	return []any{
		filters.petFriendly, filters.ecoFriendly, filters.guests,
		filters.minPrice, filters.maxPrice, filters.amenities, filters.propertyTypes,
	}
}

const listingSelect = `
	SELECT l.listing_id,
	       'PG-' || lpad(p.property_group_id::text,
	                     greatest(6, length(p.property_group_id::text)), '0'),
	       l.feed, l.partner_id, p.location_id, l.display_address,
	       l.lat::text, l.lng::text,
	       CASE WHEN l.distance_km IS NULL THEN NULL
	            ELSE to_char(l.distance_km, 'FM999999990.00') || ' km' END,
	       l.name, l.slug, pt.property_type_id, pt.name,
	       l.bedrooms, l.bathrooms, l.review_count, l.occupancy,
	       l.price::text, l.review_score::text, l.star_rating::text,
	       l.room_size_sqft::text, l.eco_friendly, l.pet_friendly,
	       l.feature_image, l.updated_at,
	       l.partner_property_type, l.partner_url
	FROM listing l
	JOIN property p USING (property_group_id)
	JOIN property_type pt USING (property_type_id)
	JOIN location loc ON loc.location_id = p.location_id`

func (s store) matchingCount(ctx context.Context, path string, filters listingFilters) (int64, error) {
	args := append([]any{path, ""}, filterArgs(filters)...)
	var count int64
	err := s.db.QueryRow(ctx, `
		SELECT count(*)
		FROM listing l
		JOIN property p USING (property_group_id)
		JOIN location loc ON loc.location_id = p.location_id
		WHERE loc.path <@ $1::text::ltree AND l.listing_id > $2`+listingFilterSQL, args...).Scan(&count)
	return count, err
}

func (s store) page(ctx context.Context, path, cursor string, limit int, filters listingFilters) ([]Item, error) {
	args := append([]any{path, cursor}, filterArgs(filters)...)
	args = append(args, limit)
	rows, err := s.db.Query(ctx, listingSelect+`
		WHERE loc.path <@ $1::text::ltree AND l.listing_id > $2`+listingFilterSQL+`
		ORDER BY l.listing_id
		LIMIT $10`, args...)
	if err != nil {
		return nil, err
	}
	defer rows.Close()

	items := make([]Item, 0, limit)
	for rows.Next() {
		item, err := scanItem(rows)
		if err != nil {
			return nil, err
		}
		items = append(items, item)
	}
	if err := rows.Err(); err != nil {
		return nil, err
	}
	return items, nil
}

func (s store) listing(ctx context.Context, id string) (Item, error) {
	return scanItem(s.db.QueryRow(ctx, listingSelect+`
		WHERE l.listing_id = $1`, id))
}

func scanItem(row pgx.Row) (Item, error) {
	var item Item
	var display, lat, lng, distance *string
	var bedrooms, bathrooms, reviews, occupancy *int
	var propertyTypeID int32
	var price string
	var reviewScore, starRating, roomSize *string
	var ecoFriendly, petFriendly *bool
	var featureImage, partnerPropertyType *string
	var updatedAt *time.Time
	if err := row.Scan(
		&item.ID, &item.PropertyGroupID, &item.Feed, &item.Partner.ID,
		&item.locationID, &display,
		&lat, &lng, &distance, &item.Property.PropertyName,
		&item.Property.PropertySlug, &propertyTypeID, &item.Property.PropertyType,
		&bedrooms, &bathrooms, &reviews, &occupancy,
		&price, &reviewScore, &starRating, &roomSize, &ecoFriendly,
		&petFriendly, &featureImage, &updatedAt, &partnerPropertyType, &item.Partner.URL,
	); err != nil {
		return Item{}, err
	}

	item.GeoInfo = ItemGeoInfo{
		LocationID:         strconv.FormatInt(item.locationID, 10),
		Display:            display,
		Lat:                lat,
		Lng:                lng,
		DistanceFromCenter: distance,
	}
	item.Property.Price = json.Number(price)
	item.Property.PropertyTypeID = propertyTypeID
	item.Property.ReviewScore = jsonNumber(reviewScore)
	item.Property.StarRating = jsonNumber(starRating)
	item.Property.RoomSize = jsonNumber(roomSize)
	item.Property.EcoFriendly = ecoFriendly
	item.Property.PetFriendly = petFriendly
	item.Property.FeatureImage = featureImage
	item.Partner.Name = partnerName(item.Feed)
	item.Partner.PropertyType = partnerPropertyType
	if bedrooms != nil || bathrooms != nil || reviews != nil || occupancy != nil {
		item.Property.Counts = &Counts{
			Bedroom: bedrooms, Bathroom: bathrooms, Reviews: reviews, Occupancy: occupancy,
		}
	}
	if updatedAt != nil {
		formatted := updatedAt.UTC().Format(timestampLayout)
		item.Property.UpdatedAt = &formatted
	}
	return item, nil
}

func (s store) lineages(ctx context.Context, locationIDs []int64) (map[int64][]lineage, error) {
	result := make(map[int64][]lineage, len(locationIDs))
	if len(locationIDs) == 0 {
		return result, nil
	}
	rows, err := s.db.Query(ctx, `
		SELECT x.location_id, a.location_id::text, a.short_name, a.slug,
		       a.type::text, a.country_code
		FROM location x
		JOIN location a ON a.path @> x.path
		WHERE x.location_id = ANY($1)
		ORDER BY x.location_id, nlevel(a.path)`, locationIDs)
	if err != nil {
		return nil, err
	}
	defer rows.Close()

	for rows.Next() {
		var locationID int64
		var entry lineage
		if err := rows.Scan(
			&locationID, &entry.place.LocationID, &entry.place.Name,
			&entry.place.Slug, &entry.locationType, &entry.countryCode,
		); err != nil {
			return nil, err
		}
		entry.place.Type = entry.locationType
		entry.place.Display = strings.Split(entry.place.Slug, "/")
		result[locationID] = append(result[locationID], entry)
	}
	if err := rows.Err(); err != nil {
		return nil, err
	}
	return result, nil
}

func (s store) enrichItems(ctx context.Context, items []Item) error {
	if len(items) == 0 {
		return nil
	}
	locationIDs := make([]int64, len(items))
	for i := range items {
		locationIDs[i] = items[i].locationID
	}
	lineages, err := s.lineages(ctx, locationIDs)
	if err != nil {
		return err
	}
	for i := range items {
		entries, ok := lineages[items[i].locationID]
		if !ok {
			return errors.New("missing listing location lineage")
		}
		items[i].GeoInfo.Categories = make([]Place, 0, len(entries))
		for _, entry := range entries {
			items[i].GeoInfo.Categories = append(items[i].GeoInfo.Categories, entry.place)
			switch entry.locationType {
			case "country":
				items[i].GeoInfo.Country = entry.place.Name
			case "city":
				items[i].GeoInfo.City = entry.place.Name
			}
			if entry.countryCode != nil {
				items[i].GeoInfo.CountryCode = *entry.countryCode
			}
		}
	}
	return s.addAmenities(ctx, items)
}

func (s store) addAmenities(ctx context.Context, items []Item) error {
	if len(items) == 0 {
		return nil
	}
	ids := make([]string, len(items))
	itemIndexes := make(map[string]int, len(items))
	for i := range items {
		ids[i] = items[i].ID
		itemIndexes[items[i].ID] = i
	}

	rows, err := s.db.Query(ctx, `
		SELECT la.listing_id, a.amenity_id::text, a.name, la.top_rank
		FROM listing_amenity la
		JOIN amenity a USING (amenity_id)
		WHERE la.listing_id = ANY($1)
		ORDER BY la.listing_id, la.top_rank NULLS LAST`, ids)
	if err != nil {
		return err
	}
	defer rows.Close()

	for rows.Next() {
		var listingID, amenityID, name string
		var rank *int16
		if err := rows.Scan(&listingID, &amenityID, &name, &rank); err != nil {
			return err
		}
		index, ok := itemIndexes[listingID]
		if !ok {
			return fmt.Errorf("amenity query returned unexpected listing %q", listingID)
		}
		property := &items[index].Property
		if property.Amenities == nil {
			property.Amenities = make(map[string]string)
			topAmenities := []Amenity{}
			property.TopListedAmenities = &topAmenities
		}
		property.Amenities[amenityID] = name
		if rank != nil {
			*property.TopListedAmenities = append(*property.TopListedAmenities, Amenity{
				ID: amenityID, Name: name,
			})
			property.TopAmenities = append(property.TopAmenities, name)
		}
	}
	return rows.Err()
}
