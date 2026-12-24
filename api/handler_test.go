package main

import (
	"context"
	"encoding/json"
	"fmt"
	"net/http"
	"net/http/httptest"
	"net/url"
	"os"
	"strings"
	"testing"
	"time"

	"github.com/jackc/pgx/v5/pgxpool"
)

func TestPoolConfigForcesCustomPlansAndUTC(t *testing.T) {
	config, err := poolConfig("postgres://postgres:postgres@localhost/category")
	if err != nil {
		t.Fatal(err)
	}
	if got := config.ConnConfig.RuntimeParams["plan_cache_mode"]; got != "force_custom_plan" {
		t.Fatalf("plan_cache_mode = %q, want force_custom_plan", got)
	}
	if got := config.ConnConfig.RuntimeParams["TimeZone"]; got != "UTC" {
		t.Fatalf("TimeZone = %q, want UTC", got)
	}
}

func TestDetailsAuthenticationAndValidation(t *testing.T) {
	handler := newHandler(nil, "test-key")
	tests := []struct {
		name   string
		target string
		key    string
		want   int
	}{
		{name: "missing key", target: "/v1/category/details/usa", want: http.StatusUnauthorized},
		{name: "bad key", target: "/v1/category/details/usa", key: "wrong", want: http.StatusUnauthorized},
		{name: "listing missing key", target: "/v1/listing/details/CAT-DEMO-WHARF-0001", want: http.StatusUnauthorized},
		{name: "bad items", target: "/v1/category/details/usa?items=2", key: "test-key", want: http.StatusBadRequest},
		{name: "invalid pet filter", target: "/v1/category/details/usa?pet_friendly=yes", key: "test-key", want: http.StatusBadRequest},
		{name: "invalid guests", target: "/v1/category/details/usa?guests=0", key: "test-key", want: http.StatusBadRequest},
		{name: "invalid price", target: "/v1/category/details/usa?min_price=-1", key: "test-key", want: http.StatusBadRequest},
		{name: "min price over max", target: "/v1/category/details/usa?min_price=200&max_price=100", key: "test-key", want: http.StatusBadRequest},
		{name: "invalid amenity", target: "/v1/category/details/usa?amenities=1,nope", key: "test-key", want: http.StatusBadRequest},
		{name: "duplicate amenity", target: "/v1/category/details/usa?amenities=1,1", key: "test-key", want: http.StatusBadRequest},
		{name: "invalid property type", target: "/v1/category/details/usa?property_type=1-x-3", key: "test-key", want: http.StatusBadRequest},
		{name: "duplicate property type", target: "/v1/category/details/usa?property_type=1-2-1", key: "test-key", want: http.StatusBadRequest},
		{name: "zero limit", target: "/v1/category/details/usa?limit=0", key: "test-key", want: http.StatusBadRequest},
		{name: "large limit", target: "/v1/category/details/usa?limit=101", key: "test-key", want: http.StatusBadRequest},
		{name: "invalid limit", target: "/v1/category/details/usa?limit=abc", key: "test-key", want: http.StatusBadRequest},
		{name: "long cursor", target: "/v1/category/details/usa?cursor=" + strings.Repeat("x", maxCursorBytes+1), key: "test-key", want: http.StatusBadRequest},
		{name: "long slug", target: "/v1/category/details/" + strings.Repeat("x", maxSlugBytes+1), key: "test-key", want: http.StatusNotFound},
		{name: "long listing ID", target: "/v1/listing/details/" + strings.Repeat("x", maxListingIDBytes+1), key: "test-key", want: http.StatusNotFound},
	}
	for _, test := range tests {
		t.Run(test.name, func(t *testing.T) {
			request := httptest.NewRequest(http.MethodGet, test.target, nil)
			if test.key != "" {
				request.Header.Set("x-api-key", test.key)
			}
			recorder := httptest.NewRecorder()
			handler.ServeHTTP(recorder, request)
			if recorder.Code != test.want {
				t.Fatalf("status = %d, want %d; body: %s", recorder.Code, test.want, recorder.Body)
			}
			if recorder.Header().Get("Content-Type") != "application/json" {
				t.Fatalf("Content-Type = %q, want application/json", recorder.Header().Get("Content-Type"))
			}
		})
	}
}

func TestParseListingFilters(t *testing.T) {
	query := url.Values{
		"pet_friendly":  {"true"},
		"eco_friendly":  {"false"},
		"guests":        {"3"},
		"min_price":     {"10.50"},
		"max_price":     {"200"},
		"amenities":     {"2,27"},
		"property_type": {"1-2-5"},
	}
	filters, err := parseFilters(query)
	if err != nil {
		t.Fatal(err)
	}
	if !filters.active() || filters.petFriendly == nil || !*filters.petFriendly ||
		filters.ecoFriendly == nil || *filters.ecoFriendly || filters.guests == nil ||
		*filters.guests != 3 || len(filters.amenities) != 2 || filters.amenities[1] != 27 ||
		len(filters.propertyTypes) != 3 || filters.propertyTypes[0] != 1 ||
		filters.propertyTypes[2] != 5 {
		t.Fatalf("unexpected parsed filters: %+v", filters)
	}
}

func TestListingDetailsByID(t *testing.T) {
	pool := integrationPool(t)
	handler := newHandler(pool, "test-key")

	request := httptest.NewRequest(
		http.MethodGet,
		"/v1/listing/details/CAT-DEMO-WHARF-0001",
		nil,
	)
	request.Header.Set("x-api-key", "test-key")
	recorder := httptest.NewRecorder()
	handler.ServeHTTP(recorder, request)
	if recorder.Code != http.StatusOK {
		t.Fatalf("status = %d, want 200; body: %s", recorder.Code, recorder.Body)
	}
	var item Item
	if err := json.Unmarshal(recorder.Body.Bytes(), &item); err != nil {
		t.Fatal(err)
	}
	if item.ID != "CAT-DEMO-WHARF-0001" ||
		item.Partner.ID != "CAT-DEMO-WHARF-0001" ||
		item.Partner.Name != "Booking.com" ||
		len(item.GeoInfo.Categories) == 0 ||
		len(item.Property.TopAmenities) == 0 {
		t.Fatalf("unexpected listing details: %+v", item)
	}

	request = httptest.NewRequest(http.MethodGet, "/v1/listing/details/unknown-listing", nil)
	request.Header.Set("x-api-key", "test-key")
	recorder = httptest.NewRecorder()
	handler.ServeHTTP(recorder, request)
	if recorder.Code != http.StatusNotFound {
		t.Fatalf("unknown listing status = %d, want 404; body: %s", recorder.Code, recorder.Body)
	}
}

func TestPartnerNameForFeed(t *testing.T) {
	tests := []struct {
		feed int
		want string
	}{
		{feed: 11, want: "Booking.com"},
		{feed: 12, want: "Expedia"},
		{feed: 13, want: "Vrbo"},
		{feed: 21, want: "Agoda"},
		{feed: 22, want: "Hotels.com"},
		{feed: 90, want: "Booking.com"},
		{feed: 999, want: ""},
	}
	for _, test := range tests {
		if got := partnerName(test.feed); got != test.want {
			t.Errorf("partnerName(%d) = %q, want %q", test.feed, got, test.want)
		}
	}
}

func integrationPool(t *testing.T) *pgxpool.Pool {
	t.Helper()
	databaseURL := os.Getenv("DATABASE_URL")
	if databaseURL == "" {
		t.Skip("DATABASE_URL is not set")
	}
	ctx, cancel := context.WithTimeout(context.Background(), 5*time.Second)
	defer cancel()
	pool, err := newPool(ctx, databaseURL)
	if err != nil {
		t.Fatal(err)
	}
	if err := pool.Ping(ctx); err != nil {
		pool.Close()
		t.Fatal(err)
	}
	t.Cleanup(pool.Close)
	return pool
}

func TestPoolConnectionUsesCustomPlanMode(t *testing.T) {
	pool := integrationPool(t)
	ctx, cancel := context.WithTimeout(context.Background(), 5*time.Second)
	defer cancel()
	var mode string
	if err := pool.QueryRow(ctx, "SHOW plan_cache_mode").Scan(&mode); err != nil {
		t.Fatal(err)
	}
	if mode != "force_custom_plan" {
		t.Fatalf("plan_cache_mode = %q, want force_custom_plan", mode)
	}
}

func TestDetailsUsesSeededLocationsAndPagination(t *testing.T) {
	pool := integrationPool(t)
	handler := newHandler(pool, "test-key")

	for _, slug := range []string{
		"usa",
		"usa:california",
		"usa:california:san-francisco",
		"usa:california:san-francisco:fisherman-s-wharf",
	} {
		t.Run(slug, func(t *testing.T) {
			request := httptest.NewRequest(
				http.MethodGet,
				"/v1/category/details/"+slug+"?items=0",
				nil,
			)
			request.Header.Set("x-api-key", "test-key")
			recorder := httptest.NewRecorder()
			handler.ServeHTTP(recorder, request)
			if recorder.Code != http.StatusOK {
				t.Fatalf("status = %d, want 200; body: %s", recorder.Code, recorder.Body)
			}
			var body map[string]json.RawMessage
			if err := json.Unmarshal(recorder.Body.Bytes(), &body); err != nil {
				t.Fatal(err)
			}
			if _, ok := body["GeoInfo"]; !ok {
				t.Fatal("response has no GeoInfo")
			}
			result, ok := body["Result"]
			if !ok {
				t.Fatal("response has no Result")
			}
			var resultFields map[string]json.RawMessage
			if err := json.Unmarshal(result, &resultFields); err != nil {
				t.Fatal(err)
			}
			if _, ok := resultFields["Items"]; ok {
				t.Fatal("Items must be omitted for items=0")
			}
		})
	}

	cursor := ""
	var count int64
	var listingIDs []string
	seen := make(map[string]struct{})
	for pageNumber := 0; pageNumber < 1000; pageNumber++ {
		target := "/v1/category/details/usa:california:san-francisco?items=1&limit=7"
		if cursor != "" {
			target += "&cursor=" + cursor
		}
		request := httptest.NewRequest(http.MethodGet, target, nil)
		request.Header.Set("x-api-key", "test-key")
		recorder := httptest.NewRecorder()
		handler.ServeHTTP(recorder, request)
		if recorder.Code != http.StatusOK {
			t.Fatalf("page %d: status = %d; body: %s", pageNumber, recorder.Code, recorder.Body)
		}
		var body struct {
			Result struct {
				Count      int64   `json:"Count"`
				Items      []Item  `json:"Items"`
				NextCursor *string `json:"NextCursor"`
			} `json:"Result"`
		}
		if err := json.Unmarshal(recorder.Body.Bytes(), &body); err != nil {
			t.Fatal(err)
		}
		if pageNumber == 0 {
			count = body.Result.Count
		} else if count != body.Result.Count {
			t.Fatalf("Count changed between pages: %d != %d", body.Result.Count, count)
		}
		for _, item := range body.Result.Items {
			if item.Partner.ID == "" {
				t.Fatalf("listing %q has no partner ID", item.ID)
			}
			if got, want := item.Partner.Name, partnerName(item.Feed); got != want {
				t.Fatalf("listing %q partner name = %q, want %q", item.ID, got, want)
			}
			if item.Property.TopListedAmenities != nil {
				if len(item.Property.TopAmenities) != len(*item.Property.TopListedAmenities) {
					t.Fatalf("listing %q TopAmenities does not match TopListedAmenities", item.ID)
				}
				for i, amenity := range *item.Property.TopListedAmenities {
					if item.Property.TopAmenities[i] != amenity.Name {
						t.Fatalf("listing %q TopAmenities[%d] = %q, want %q",
							item.ID, i, item.Property.TopAmenities[i], amenity.Name)
					}
				}
			}
			if _, ok := seen[item.ID]; ok {
				t.Fatalf("listing %q appeared more than once", item.ID)
			}
			seen[item.ID] = struct{}{}
			listingIDs = append(listingIDs, item.ID)
		}
		if body.Result.NextCursor == nil {
			break
		}
		cursor = *body.Result.NextCursor
		if pageNumber == 999 {
			t.Fatal("pagination did not terminate")
		}
	}
	if int64(len(listingIDs)) != count {
		t.Fatalf("paginated %d listings, Result.Count = %d", len(listingIDs), count)
	}
	if len(listingIDs) == 0 {
		t.Fatal("expected seeded listings for San Francisco")
	}

	pastEnd := listingIDs[len(listingIDs)-1] + "z"
	request := httptest.NewRequest(
		http.MethodGet,
		"/v1/category/details/usa:california:san-francisco?items=1&cursor="+pastEnd,
		nil,
	)
	request.Header.Set("x-api-key", "test-key")
	recorder := httptest.NewRecorder()
	handler.ServeHTTP(recorder, request)
	if recorder.Code != http.StatusOK {
		t.Fatalf("past-end cursor: status = %d; body: %s", recorder.Code, recorder.Body)
	}
	var emptyPage struct {
		Result struct {
			Items      []json.RawMessage `json:"Items"`
			NextCursor *string           `json:"NextCursor"`
		} `json:"Result"`
	}
	if err := json.Unmarshal(recorder.Body.Bytes(), &emptyPage); err != nil {
		t.Fatal(err)
	}
	if emptyPage.Result.Items == nil || len(emptyPage.Result.Items) != 0 {
		t.Fatalf("past-end Items = %v, want empty array", emptyPage.Result.Items)
	}
	if emptyPage.Result.NextCursor != nil {
		t.Fatalf("past-end NextCursor = %s, want omitted", *emptyPage.Result.NextCursor)
	}
}

func TestUnknownLocationReturnsNotFound(t *testing.T) {
	pool := integrationPool(t)
	handler := newHandler(pool, "test-key")
	request := httptest.NewRequest(http.MethodGet, "/v1/category/details/not-a-location", nil)
	request.Header.Set("x-api-key", "test-key")
	recorder := httptest.NewRecorder()
	handler.ServeHTTP(recorder, request)
	if recorder.Code != http.StatusNotFound {
		t.Fatalf("status = %d, want 404; body: %s", recorder.Code, recorder.Body)
	}
	var body map[string]string
	if err := json.Unmarshal(recorder.Body.Bytes(), &body); err != nil {
		t.Fatal(err)
	}
	if body["error"] == "" || strings.Contains(body["error"], "not-a-location") {
		t.Fatalf("unexpected error body: %s", fmt.Sprint(body))
	}
}

func TestDetailsFiltersSeededListings(t *testing.T) {
	pool := integrationPool(t)
	handler := newHandler(pool, "test-key")
	target := "/v1/category/details/usa:california:san-francisco?items=1&pet_friendly=true&eco_friendly=true&guests=2&min_price=200&max_price=210&amenities=10,15&property_type=1-2"
	request := httptest.NewRequest(
		http.MethodGet,
		target,
		nil,
	)
	request.Header.Set("x-api-key", "test-key")
	recorder := httptest.NewRecorder()
	handler.ServeHTTP(recorder, request)
	if recorder.Code != http.StatusOK {
		t.Fatalf("status = %d, want 200; body: %s", recorder.Code, recorder.Body)
	}
	var body struct {
		Result struct {
			Count int64  `json:"Count"`
			Items []Item `json:"Items"`
		} `json:"Result"`
	}
	if err := json.Unmarshal(recorder.Body.Bytes(), &body); err != nil {
		t.Fatal(err)
	}
	if body.Result.Count != 1 || len(body.Result.Items) != 1 {
		t.Fatalf("filtered Count/Items = %d/%d, want 1/1", body.Result.Count, len(body.Result.Items))
	}
	item := body.Result.Items[0]
	if item.ID != "CAT-DEMO-WHARF-0001" || item.Property.PropertyTypeID != 1 ||
		item.Property.PropertyType != "Hotel" || item.Property.PetFriendly == nil ||
		!*item.Property.PetFriendly {
		t.Fatalf("unexpected filtered listing: %+v", item)
	}

	request = httptest.NewRequest(
		http.MethodGet,
		"/v1/category/details/usa:california:san-francisco?items=1&property_type=2",
		nil,
	)
	request.Header.Set("x-api-key", "test-key")
	recorder = httptest.NewRecorder()
	handler.ServeHTTP(recorder, request)
	if recorder.Code != http.StatusOK {
		t.Fatalf("property type status = %d, want 200; body: %s", recorder.Code, recorder.Body)
	}
	if err := json.Unmarshal(recorder.Body.Bytes(), &body); err != nil {
		t.Fatal(err)
	}
	if body.Result.Count != 0 || len(body.Result.Items) != 0 {
		t.Fatalf("unmatched property type Count/Items = %d/%d, want 0/0", body.Result.Count, len(body.Result.Items))
	}
}

func TestDetailsFiltersMultiplePropertyTypes(t *testing.T) {
	pool := integrationPool(t)
	handler := newHandler(pool, "test-key")
	request := httptest.NewRequest(
		http.MethodGet,
		"/v1/category/details/usa?items=1&limit=100&property_type=5-6-7-8-9-10",
		nil,
	)
	request.Header.Set("x-api-key", "test-key")
	recorder := httptest.NewRecorder()
	handler.ServeHTTP(recorder, request)
	if recorder.Code != http.StatusOK {
		t.Fatalf("status = %d, want 200; body: %s", recorder.Code, recorder.Body)
	}
	var body struct {
		Result struct {
			Count int64  `json:"Count"`
			Items []Item `json:"Items"`
		} `json:"Result"`
	}
	if err := json.Unmarshal(recorder.Body.Bytes(), &body); err != nil {
		t.Fatal(err)
	}
	if body.Result.Count == 0 || int64(len(body.Result.Items)) != body.Result.Count {
		t.Fatalf("filtered Count/Items = %d/%d, want all matching listings", body.Result.Count, len(body.Result.Items))
	}
	seenTypes := make(map[int32]bool)
	for _, item := range body.Result.Items {
		if item.Property.PropertyTypeID < 5 || item.Property.PropertyTypeID > 10 {
			t.Fatalf("listing %q has unselected property type ID %d", item.ID, item.Property.PropertyTypeID)
		}
		seenTypes[item.Property.PropertyTypeID] = true
	}
	for propertyTypeID := int32(5); propertyTypeID <= 10; propertyTypeID++ {
		if !seenTypes[propertyTypeID] {
			t.Fatalf("no listing found for property type ID %d", propertyTypeID)
		}
	}
}
