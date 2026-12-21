package main

import (
	"context"
	"crypto/subtle"
	"encoding/json"
	"errors"
	"log"
	"net/http"
	"strconv"
	"strings"
	"time"
	"unicode/utf8"

	"github.com/jackc/pgx/v5"
	"github.com/jackc/pgx/v5/pgxpool"
)

const (
	requestTimeout = 5 * time.Second
	maxSlugBytes   = 512
	maxCursorBytes = 100
)

type api struct {
	store store
	key   []byte
}

func newHandler(db *pgxpool.Pool, apiKey string) http.Handler {
	a := api{store: store{db: db}, key: []byte(apiKey)}
	mux := http.NewServeMux()
	mux.HandleFunc("GET /v1/category/details/{location}", a.details)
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

func (a api) details(w http.ResponseWriter, r *http.Request) {
	if subtle.ConstantTimeCompare([]byte(r.Header.Get("x-api-key")), a.key) != 1 {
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

	rawSlug := r.PathValue("location")
	if len(rawSlug) > maxSlugBytes || !validText(rawSlug) || strings.Contains(rawSlug, "/") {
		writeError(w, http.StatusNotFound, "unknown location")
		return
	}
	slug := strings.ReplaceAll(rawSlug, ":", "/")

	ctx, cancel := context.WithTimeout(r.Context(), requestTimeout)
	defer cancel()
	response, err := a.build(ctx, slug, withItems, cursor, limit)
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

func (a api) build(ctx context.Context, slug string, withItems bool, cursor string, limit int) (Response, error) {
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

	items, err := a.store.page(ctx, loc.path, cursor, limit+1)
	if err != nil {
		return Response{}, err
	}
	if len(items) > limit {
		nextCursor := items[limit-1].ID
		response.Result.NextCursor = &nextCursor
		items = items[:limit]
	}
	if len(items) > 0 {
		locationIDs := make([]int64, len(items))
		for i := range items {
			locationIDs[i] = items[i].locationID
		}
		lineages, err := a.store.lineages(ctx, locationIDs)
		if err != nil {
			return Response{}, err
		}
		for i := range items {
			entries, ok := lineages[items[i].locationID]
			if !ok {
				return Response{}, errors.New("missing listing location lineage")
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
		if err := a.store.addAmenities(ctx, items); err != nil {
			return Response{}, err
		}
	}
	response.Result.Items = &items
	return response, nil
}
