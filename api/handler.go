package main

import (
	"context"
	"crypto/subtle"
	"encoding/json"
	"errors"
	"log"
	"math"
	"net/http"
	"strconv"
	"strings"
	"time"
	"unicode/utf8"

	"github.com/jackc/pgx/v5"
	"github.com/jackc/pgx/v5/pgxpool"
)

const (
	requestTimeout    = 5 * time.Second
	maxSlugBytes      = 512
	maxListingIDBytes = 512
	maxCursorBytes    = 100
	maxAmenityIDs     = 100
	maxTypeIDs        = 100
)

type listingFilters struct {
	petFriendly   *bool
	ecoFriendly   *bool
	guests        *int
	minPrice      *string
	maxPrice      *string
	amenities     []int32
	propertyTypes []int32
}

type api struct {
	store store
	key   []byte
}

func newHandler(db *pgxpool.Pool, apiKey string) http.Handler {
	a := api{store: store{db: db}, key: []byte(apiKey)}
	mux := http.NewServeMux()
	mux.HandleFunc("GET /v1/category/details/{location}", a.details)
	mux.HandleFunc("GET /v1/listing/details/{id}", a.listingDetails)
	return mux
}

func writeError(w http.ResponseWriter, status int, message string) {
	w.Header().Set("Content-Type", "application/json")
	w.WriteHeader(status)
	if err := json.NewEncoder(w).Encode(map[string]string{"error": message}); err != nil {
		log.Printf("write error response: %v", err)
	}
}

func validText(value string) bool {
	return utf8.ValidString(value) && !strings.ContainsRune(value, 0)
}

func (a api) authorized(r *http.Request) bool {
	return subtle.ConstantTimeCompare([]byte(r.Header.Get("x-api-key")), a.key) == 1
}

func (a api) details(w http.ResponseWriter, r *http.Request) {
	if !a.authorized(r) {
		writeError(w, http.StatusUnauthorized, "missing or wrong API key")
		return
	}

	query := r.URL.Query()
	withItems, err := parseItems(query.Get("items"))
	if err != nil {
		writeError(w, http.StatusBadRequest, "items must be 0, 1, true or false")
		return
	}
	limit, err := parseLimit(query.Get("limit"))
	if err != nil {
		writeError(w, http.StatusBadRequest, "limit must be 1 to 100")
		return
	}
	cursor := query.Get("cursor")
	if len(cursor) > maxCursorBytes || !validText(cursor) {
		writeError(w, http.StatusBadRequest, "invalid cursor")
		return
	}
	filters, err := parseFilters(query)
	if err != nil {
		writeError(w, http.StatusBadRequest, err.Error())
		return
	}

	rawSlug := r.PathValue("location")
	if len(rawSlug) > maxSlugBytes || !validText(rawSlug) || strings.Contains(rawSlug, "/") {
		writeError(w, http.StatusNotFound, "unknown location")
		return
	}
	slug := strings.ReplaceAll(rawSlug, ":", "/")

	ctx, cancel := context.WithTimeout(r.Context(), requestTimeout)
	defer cancel()
	response, err := a.build(ctx, slug, withItems, cursor, limit, filters)
	if errors.Is(err, pgx.ErrNoRows) {
		writeError(w, http.StatusNotFound, "unknown location")
		return
	}
	if err != nil {
		log.Printf("request %s: %v", r.URL.Path, err)
		writeError(w, http.StatusInternalServerError, "internal error")
		return
	}
	body, err := json.Marshal(response)
	if err != nil {
		log.Printf("marshal response for %s: %v", r.URL.Path, err)
		writeError(w, http.StatusInternalServerError, "internal error")
		return
	}
	w.Header().Set("Content-Type", "application/json")
	if _, err := w.Write(append(body, '\n')); err != nil {
		log.Printf("write response for %s: %v", r.URL.Path, err)
	}
}

func (a api) listingDetails(w http.ResponseWriter, r *http.Request) {
	if !a.authorized(r) {
		writeError(w, http.StatusUnauthorized, "missing or wrong API key")
		return
	}

	id := r.PathValue("id")
	if id == "" || len(id) > maxListingIDBytes || !validText(id) {
		writeError(w, http.StatusNotFound, "unknown listing")
		return
	}

	ctx, cancel := context.WithTimeout(r.Context(), requestTimeout)
	defer cancel()
	item, err := a.store.listing(ctx, id)
	if errors.Is(err, pgx.ErrNoRows) {
		writeError(w, http.StatusNotFound, "unknown listing")
		return
	}
	if err != nil {
		log.Printf("request %s: %v", r.URL.Path, err)
		writeError(w, http.StatusInternalServerError, "internal error")
		return
	}
	items := []Item{item}
	if err := a.store.enrichItems(ctx, items); err != nil {
		log.Printf("request %s: %v", r.URL.Path, err)
		writeError(w, http.StatusInternalServerError, "internal error")
		return
	}

	body, err := json.Marshal(items[0])
	if err != nil {
		log.Printf("marshal response for %s: %v", r.URL.Path, err)
		writeError(w, http.StatusInternalServerError, "internal error")
		return
	}
	w.Header().Set("Content-Type", "application/json")
	if _, err := w.Write(append(body, '\n')); err != nil {
		log.Printf("write response for %s: %v", r.URL.Path, err)
	}
}

func parseFilters(query mapQuery) (listingFilters, error) {
	var filters listingFilters
	var err error
	if filters.petFriendly, err = parseOptionalBool(query.Get("pet_friendly"), "pet_friendly"); err != nil {
		return listingFilters{}, err
	}
	if filters.ecoFriendly, err = parseOptionalBool(query.Get("eco_friendly"), "eco_friendly"); err != nil {
		return listingFilters{}, err
	}

	if value := query.Get("guests"); value != "" {
		guests, err := strconv.Atoi(value)
		if err != nil || guests < 1 || guests > 50 {
			return listingFilters{}, errors.New("guests must be 1 to 50")
		}
		filters.guests = &guests
	}
	if filters.minPrice, err = parsePrice(query.Get("min_price"), "min_price"); err != nil {
		return listingFilters{}, err
	}
	if filters.maxPrice, err = parsePrice(query.Get("max_price"), "max_price"); err != nil {
		return listingFilters{}, err
	}
	if filters.minPrice != nil && filters.maxPrice != nil {
		minimum, _ := strconv.ParseFloat(*filters.minPrice, 64)
		maximum, _ := strconv.ParseFloat(*filters.maxPrice, 64)
		if minimum > maximum {
			return listingFilters{}, errors.New("min_price must not exceed max_price")
		}
	}
	if value := query.Get("amenities"); value != "" {
		filters.amenities, err = parseIDList(value, ",", maxAmenityIDs, "amenities")
		if err != nil {
			return listingFilters{}, err
		}
	}
	if value := query.Get("property_type"); value != "" {
		filters.propertyTypes, err = parseIDList(value, "-", maxTypeIDs, "property_type")
		if err != nil {
			return listingFilters{}, err
		}
	}
	return filters, nil
}

func parseIDList(value, separator string, maximum int, name string) ([]int32, error) {
	parts := strings.Split(value, separator)
	if len(parts) > maximum {
		return nil, errors.New(name + " must contain at most 100 IDs")
	}
	ids := make([]int32, 0, len(parts))
	seen := make(map[int32]struct{}, len(parts))
	for _, part := range parts {
		id, err := strconv.ParseInt(part, 10, 32)
		if err != nil || id < 1 {
			return nil, errors.New(name + " must contain positive IDs separated by " + separator)
		}
		parsedID := int32(id)
		if _, exists := seen[parsedID]; exists {
			return nil, errors.New(name + " must not contain duplicate IDs")
		}
		seen[parsedID] = struct{}{}
		ids = append(ids, parsedID)
	}
	return ids, nil
}

func (f listingFilters) active() bool {
	return f.petFriendly != nil || f.ecoFriendly != nil ||
		f.guests != nil || f.minPrice != nil || f.maxPrice != nil ||
		len(f.amenities) > 0 || len(f.propertyTypes) > 0
}

type mapQuery interface {
	Get(string) string
}

func parseOptionalBool(value, name string) (*bool, error) {
	if value == "" {
		return nil, nil
	}
	var parsed bool
	switch value {
	case "true":
		parsed = true
	case "false":
		parsed = false
	default:
		return nil, errors.New(name + " must be true or false")
	}
	return &parsed, nil
}

func parsePrice(value, name string) (*string, error) {
	if value == "" {
		return nil, nil
	}
	if len(value) > 64 {
		return nil, errors.New(name + " must be a non-negative number")
	}
	parsed, err := strconv.ParseFloat(value, 64)
	if err != nil || math.IsNaN(parsed) || math.IsInf(parsed, 0) || parsed < 0 {
		return nil, errors.New(name + " must be a non-negative number")
	}
	return &value, nil
}

func parseItems(value string) (bool, error) {
	switch value {
	case "", "0", "false":
		return false, nil
	case "1", "true":
		return true, nil
	default:
		return false, errors.New("invalid items value")
	}
}

func parseLimit(value string) (int, error) {
	if value == "" {
		return 20, nil
	}
	limit, err := strconv.Atoi(value)
	if err != nil || limit < 1 || limit > 100 {
		return 0, errors.New("invalid limit")
	}
	return limit, nil
}

func (a api) build(ctx context.Context, slug string, withItems bool, cursor string, limit int, filters listingFilters) (Response, error) {
	loc, err := a.store.location(ctx, slug)
	if err != nil {
		return Response{}, err
	}
	ancestors, err := a.store.ancestors(ctx, loc.path)
	if err != nil {
		return Response{}, err
	}
	nearby, err := a.store.nearby(ctx, loc.id)
	if err != nil {
		return Response{}, err
	}
	result, err := a.store.stats(ctx, loc.id)
	if err != nil {
		return Response{}, err
	}

	geo := GeoInfo{
		LocationID:    strconv.FormatInt(loc.id, 10),
		LocationSlug:  loc.slug,
		LocationType:  loc.locationType,
		Name:          loc.name,
		ShortName:     loc.shortName,
		GooglePlaceID: loc.googlePlaceID,
		Lat:           loc.lat,
		Lng:           loc.lng,
		Display:       strings.Split(loc.slug, "/"),
		Breadcrumbs:   make([]Place, 0, len(ancestors)),
		Ancestors:     make([]string, 0, len(ancestors)),
		LocationList:  nearby,
	}
	for _, ancestor := range ancestors {
		geo.Breadcrumbs = append(geo.Breadcrumbs, ancestor.place)
		geo.Ancestors = append(geo.Ancestors, ancestor.place.LocationID)
		switch ancestor.locationType {
		case "country":
			geo.Country = ancestor.place.Name
		case "state":
			geo.State = ancestor.place.Name
		case "city":
			geo.City = ancestor.place.Name
		}
		if ancestor.countryCode != nil {
			geo.CountryCode = *ancestor.countryCode
		}
	}
	if loc.lat != nil && loc.lng != nil {
		geo.Center = &Point{
			Type:        "Point",
			Coordinates: [2]json.Number{json.Number(*loc.lng), json.Number(*loc.lat)},
		}
	}

	response := Response{GeoInfo: geo, Result: result}
	if !withItems {
		return response, nil
	}

	if filters.active() {
		result.Count, err = a.store.matchingCount(ctx, loc.path, filters)
		if err != nil {
			return Response{}, err
		}
		response.Result.Count = result.Count
	}
	items, err := a.store.page(ctx, loc.path, cursor, limit+1, filters)
	if err != nil {
		return Response{}, err
	}
	if len(items) > limit {
		nextCursor := items[limit-1].ID
		response.Result.NextCursor = &nextCursor
		items = items[:limit]
	}
	if len(items) > 0 {
		if err := a.store.enrichItems(ctx, items); err != nil {
			return Response{}, err
		}
	}
	response.Result.Items = &items
	return response, nil
}
