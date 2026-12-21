package main

import (
	"context"
	"encoding/json"
	"fmt"
	"net/http"
	"net/http/httptest"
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
		{name: "bad items", target: "/v1/category/details/usa?items=2", key: "test-key", want: http.StatusBadRequest},
		{name: "zero limit", target: "/v1/category/details/usa?limit=0", key: "test-key", want: http.StatusBadRequest},
		{name: "large limit", target: "/v1/category/details/usa?limit=101", key: "test-key", want: http.StatusBadRequest},
		{name: "invalid limit", target: "/v1/category/details/usa?limit=abc", key: "test-key", want: http.StatusBadRequest},
		{name: "long cursor", target: "/v1/category/details/usa?cursor=" + strings.Repeat("x", maxCursorBytes+1), key: "test-key", want: http.StatusBadRequest},
		{name: "long slug", target: "/v1/category/details/" + strings.Repeat("x", maxSlugBytes+1), key: "test-key", want: http.StatusNotFound},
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
