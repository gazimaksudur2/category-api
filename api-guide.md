# Building the Category Details API in Go (`net/http` + `pgx`)

The SQL below is written from the table and column names in `design.md`. It has not been checked against `schema.sql` or `queries.sql`, and the code has not been compiled or run. Where `queries.sql` differs, trust `queries.sql`.

## 1. Setup

Go 1.22 or newer is required for method and path patterns in `net/http`.

```bash
sudo dnf install golang
mkdir api && cd api
go mod init category-api
go get github.com/jackc/pgx/v5
```

## 2. Layout

```
api/
  main.go          server, pool, shutdown
  handler.go       routing, auth, validation, response assembly
  store.go         SQL
  model.go         JSON shapes
  handler_test.go
```

One package is enough for one endpoint.

## 3. `model.go`

```go
package main

import "encoding/json"

type Response struct {
	GeoInfo GeoInfo
	Result  Result
}

type Place struct {
	LocationID string
	Name       string
	Slug       string
	Type       string
	Display    []string `json:",omitempty"`
}

type Point struct {
	Type        string
	Coordinates [2]json.Number // lng, lat
}

type LocationList struct {
	Regions, Cities, Neighborhoods []Place
}

type GeoInfo struct {
	LocationID    string
	LocationSlug  string
	LocationType  string
	Name          string
	ShortName     string
	GooglePlaceID *string `json:"GooglePlaceId,omitempty"`
	Lat           *string `json:",omitempty"`
	Lng           *string `json:",omitempty"`
	Center        *Point  `json:",omitempty"`
	Display       []string
	Breadcrumbs   []Place
	Ancestors     []string
	Country       string `json:",omitempty"`
	State         string `json:",omitempty"`
	City          string `json:",omitempty"`
	CountryCode   string `json:",omitempty"`
	LocationList  LocationList
}

type Result struct {
	Count         int64
	Items         *[]Item      `json:",omitempty"` // nil when items=0
	NextCursor    string       `json:",omitempty"`
	AverageRating *json.Number `json:",omitempty"`
	UpdatedAt     string
}

type Item struct {
	ID              string
	PropertyGroupID string
	Feed            int
	GeoInfo         ItemGeo
	Property        Property
	Partner         Partner

	locationID int64
}

type ItemGeo struct {
	Categories         []Place
	LocationID         string
	City               string  `json:",omitempty"`
	Country            string  `json:",omitempty"`
	CountryCode        string  `json:",omitempty"`
	Display            *string `json:",omitempty"`
	Lat                *string `json:",omitempty"`
	Lng                *string `json:",omitempty"`
	DistanceFromCenter *string `json:",omitempty"`
}

type Amenity struct {
	ID, Name string
}

type Counts struct {
	Bedroom   *int `json:",omitempty"`
	Bathroom  *int `json:",omitempty"`
	Reviews   *int `json:",omitempty"`
	Occupancy *int `json:",omitempty"`
}

type Property struct {
	PropertyName       string
	PropertySlug       string
	PropertyType       string
	Amenities          map[string]string
	TopListedAmenities []Amenity
	Counts             Counts
	Price              json.Number
	ReviewScore        *json.Number `json:",omitempty"`
	StarRating         *json.Number `json:",omitempty"`
	RoomSize           *json.Number `json:",omitempty"`
	EcoFriendly        *bool        `json:",omitempty"`
	FeatureImage       *string      `json:",omitempty"`
	UpdatedAt          *string      `json:",omitempty"`
}

type Partner struct {
	PropertyType *string `json:",omitempty"`
	URL          string
}
```

## 4. `store.go`

`json.Number` keeps PostgreSQL `numeric` values exact. Casting `$1::text::ltree` avoids registering the `ltree` type in pgx.

```go
package main

import (
	"context"
	"encoding/json"
	"strconv"
	"strings"
	"time"

	"github.com/jackc/pgx/v5"
	"github.com/jackc/pgx/v5/pgxpool"
)

type store struct{ db *pgxpool.Pool }

type location struct {
	ID                                  int64
	Path, Slug, Type, Name, ShortName   string
	GooglePlaceID, Lat, Lng             *string
}

type crumb struct {
	Place
	Code *string
}

const timeLayout = "2006-01-02T15:04:05.999999-07:00"

func (s store) location(ctx context.Context, slug string) (l location, err error) {
	err = s.db.QueryRow(ctx, `
		SELECT location_id, path::text, slug, type::text, name, short_name,
		       google_place_id, trim_scale(lat)::text, trim_scale(lng)::text
		FROM location WHERE slug = $1`, slug).
		Scan(&l.ID, &l.Path, &l.Slug, &l.Type, &l.Name, &l.ShortName,
			&l.GooglePlaceID, &l.Lat, &l.Lng)
	return l, err
}

func (s store) ancestors(ctx context.Context, path string) ([]crumb, error) {
	rows, _ := s.db.Query(ctx, `
		SELECT location_id::text, short_name, slug, type::text, country_code
		FROM location WHERE path @> $1::text::ltree
		ORDER BY nlevel(path)`, path)
	var out []crumb
	var c crumb
	_, err := pgx.ForEachRow(rows,
		[]any{&c.LocationID, &c.Name, &c.Slug, &c.Type, &c.Code},
		func() error {
			c.Display = strings.Split(c.Slug, "/")
			out = append(out, c)
			return nil
		})
	return out, err
}

func (s store) nearby(ctx context.Context, id int64) (LocationList, error) {
	list := LocationList{Regions: []Place{}, Cities: []Place{}, Neighborhoods: []Place{}}
	rows, _ := s.db.Query(ctx, `
		SELECT n.location_id::text, n.short_name, n.slug, n.type::text
		FROM location_nearby ln
		JOIN location n ON n.location_id = ln.nearby_location_id
		WHERE ln.location_id = $1
		ORDER BY n.location_id`, id)
	var p Place
	_, err := pgx.ForEachRow(rows, []any{&p.LocationID, &p.Name, &p.Slug, &p.Type},
		func() error {
			switch p.Type {
			case "city":
				list.Cities = append(list.Cities, p)
			case "neighborhood":
				list.Neighborhoods = append(list.Neighborhoods, p)
			default:
				list.Regions = append(list.Regions, p)
			}
			return nil
		})
	return list, err
}

func (s store) stats(ctx context.Context, id int64) (count int64, avg *json.Number, at time.Time, err error) {
	err = s.db.QueryRow(ctx, `
		SELECT listing_count,
		       round(review_score_total::numeric / nullif(scored_listing_count, 0), 2)::text,
		       updated_at
		FROM location_stats WHERE location_id = $1`, id).Scan(&count, &avg, &at)
	return
}

func (s store) page(ctx context.Context, path, cursor string, n int) ([]Item, error) {
	rows, _ := s.db.Query(ctx, `
		SELECT li.listing_id,
		       'PG-' || lpad(p.property_group_id::text,
		                     greatest(6, length(p.property_group_id::text)), '0'),
		       li.feed, p.location_id, li.display_address,
		       trim_scale(li.lat)::text, trim_scale(li.lng)::text,
		       round(li.distance_km, 2)::text || ' km',
		       li.name, li.slug, li.property_type,
		       li.bedrooms, li.bathrooms, li.review_count, li.occupancy,
		       trim_scale(li.price)::text, trim_scale(li.review_score)::text,
		       trim_scale(li.star_rating)::text, trim_scale(li.room_size_sqft)::text,
		       li.eco_friendly, li.feature_image, li.updated_at,
		       li.partner_property_type, li.partner_url
		FROM listing li
		JOIN property p USING (property_group_id)
		JOIN location loc ON loc.location_id = p.location_id
		WHERE loc.path <@ $1::text::ltree AND li.listing_id > $2
		ORDER BY li.listing_id
		LIMIT $3`, path, cursor, n)

	out := []Item{}
	var it Item
	var updated *time.Time
	g, p := &it.GeoInfo, &it.Property
	_, err := pgx.ForEachRow(rows, []any{
		&it.ID, &it.PropertyGroupID, &it.Feed, &it.locationID, &g.Display,
		&g.Lat, &g.Lng, &g.DistanceFromCenter,
		&p.PropertyName, &p.PropertySlug, &p.PropertyType,
		&p.Counts.Bedroom, &p.Counts.Bathroom, &p.Counts.Reviews, &p.Counts.Occupancy,
		&p.Price, &p.ReviewScore, &p.StarRating, &p.RoomSize,
		&p.EcoFriendly, &p.FeatureImage, &updated,
		&it.Partner.PropertyType, &it.Partner.URL,
	}, func() error {
		p.UpdatedAt = nil
		if updated != nil {
			s := updated.UTC().Format(timeLayout)
			p.UpdatedAt = &s
		}
		g.LocationID = strconv.FormatInt(it.locationID, 10)
		out = append(out, it)
		return nil
	})
	return out, err
}

// lineages returns root-first breadcrumbs for every location in one query.
func (s store) lineages(ctx context.Context, ids []int64) (map[int64][]crumb, error) {
	rows, _ := s.db.Query(ctx, `
		SELECT x.location_id, a.location_id::text, a.short_name, a.slug,
		       a.type::text, a.country_code
		FROM location x
		JOIN location a ON a.path @> x.path
		WHERE x.location_id = ANY($1)
		ORDER BY x.location_id, nlevel(a.path)`, ids)
	out := map[int64][]crumb{}
	var id int64
	var c crumb
	_, err := pgx.ForEachRow(rows,
		[]any{&id, &c.LocationID, &c.Name, &c.Slug, &c.Type, &c.Code},
		func() error {
			c.Display = strings.Split(c.Slug, "/")
			out[id] = append(out[id], c)
			return nil
		})
	return out, err
}

// addAmenities fills amenities for the whole page in one query.
func (s store) addAmenities(ctx context.Context, items []Item) error {
	ids := make([]string, len(items))
	byID := make(map[string]*Property, len(items))
	for i := range items {
		ids[i] = items[i].ID
		p := &items[i].Property
		p.Amenities, p.TopListedAmenities = map[string]string{}, []Amenity{}
		byID[ids[i]] = p
	}
	rows, _ := s.db.Query(ctx, `
		SELECT la.listing_id, a.amenity_id::text, a.name, la.top_rank
		FROM listing_amenity la
		JOIN amenity a USING (amenity_id)
		WHERE la.listing_id = ANY($1)
		ORDER BY la.listing_id, la.top_rank NULLS LAST`, ids)
	var listingID string
	var a Amenity
	var rank *int
	_, err := pgx.ForEachRow(rows, []any{&listingID, &a.ID, &a.Name, &rank},
		func() error {
			p := byID[listingID]
			p.Amenities[a.ID] = a.Name
			if rank != nil {
				p.TopListedAmenities = append(p.TopListedAmenities, a)
			}
			return nil
		})
	return err
}
```

## 5. `handler.go`

```go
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

type api struct {
	store store
	key   []byte
}

func newHandler(db *pgxpool.Pool, key string) http.Handler {
	a := &api{store: store{db}, key: []byte(key)}
	mux := http.NewServeMux()
	mux.HandleFunc("GET /v1/category/details/{location}", a.details)
	mux.HandleFunc("GET /healthz", func(w http.ResponseWriter, r *http.Request) {
		if err := db.Ping(r.Context()); err != nil {
			fail(w, http.StatusServiceUnavailable, "database unavailable")
			return
		}
		w.WriteHeader(http.StatusOK)
	})
	return mux
}

func fail(w http.ResponseWriter, code int, msg string) {
	w.Header().Set("Content-Type", "application/json")
	w.WriteHeader(code)
	json.NewEncoder(w).Encode(map[string]string{"error": msg})
}

func validText(s string) bool {
	return utf8.ValidString(s) && !strings.ContainsRune(s, 0)
}

func (a *api) details(w http.ResponseWriter, r *http.Request) {
	if subtle.ConstantTimeCompare([]byte(r.Header.Get("x-api-key")), a.key) != 1 {
		fail(w, http.StatusUnauthorized, "missing or wrong API key")
		return
	}

	q := r.URL.Query()
	var items bool
	switch q.Get("items") {
	case "", "0", "false":
	case "1", "true":
		items = true
	default:
		fail(w, http.StatusBadRequest, "items must be 0, 1, true or false")
		return
	}

	limit := 20
	if v := q.Get("limit"); v != "" {
		n, err := strconv.Atoi(v)
		if err != nil || n < 1 || n > 100 {
			fail(w, http.StatusBadRequest, "limit must be 1 to 100")
			return
		}
		limit = n
	}

	cursor := q.Get("cursor")
	if len(cursor) > 100 || !validText(cursor) {
		fail(w, http.StatusBadRequest, "invalid cursor")
		return
	}

	raw := r.PathValue("location")
	if strings.Contains(raw, "/") || !validText(raw) {
		fail(w, http.StatusNotFound, "unknown location")
		return
	}

	ctx, cancel := context.WithTimeout(r.Context(), 5*time.Second)
	defer cancel()

	res, err := a.build(ctx, strings.ReplaceAll(raw, ":", "/"), items, cursor, limit)
	if errors.Is(err, pgx.ErrNoRows) {
		fail(w, http.StatusNotFound, "unknown location")
		return
	}
	var body []byte
	if err == nil {
		body, err = json.Marshal(res)
	}
	if err != nil {
		log.Printf("%s: %v", r.URL.Path, err)
		fail(w, http.StatusInternalServerError, "internal error")
		return
	}
	w.Header().Set("Content-Type", "application/json")
	w.Write(body)
}

// names walks root first, so the nearest match wins.
func names(path []crumb) (country, state, city, code string) {
	for _, c := range path {
		switch c.Type {
		case "country":
			country = c.Name
		case "state":
			state = c.Name
		case "city":
			city = c.Name
		}
		if c.Code != nil {
			code = *c.Code
		}
	}
	return
}

func places(path []crumb) []Place {
	out := make([]Place, len(path))
	for i, c := range path {
		out[i] = c.Place
	}
	return out
}

func (a *api) build(ctx context.Context, slug string, withItems bool, cursor string, limit int) (*Response, error) {
	loc, err := a.store.location(ctx, slug)
	if err != nil {
		return nil, err
	}
	path, err := a.store.ancestors(ctx, loc.Path)
	if err != nil {
		return nil, err
	}
	nearby, err := a.store.nearby(ctx, loc.ID)
	if err != nil {
		return nil, err
	}
	count, avg, updated, err := a.store.stats(ctx, loc.ID)
	if err != nil {
		// A missing stats row is a server fault, not a 404.
		return nil, errors.New("read stats: " + err.Error())
	}

	g := GeoInfo{
		LocationID:    strconv.FormatInt(loc.ID, 10),
		LocationSlug:  loc.Slug,
		LocationType:  loc.Type,
		Name:          loc.Name,
		ShortName:     loc.ShortName,
		GooglePlaceID: loc.GooglePlaceID,
		Lat:           loc.Lat,
		Lng:           loc.Lng,
		Display:       strings.Split(loc.Slug, "/"),
		Breadcrumbs:   places(path),
		LocationList:  nearby,
	}
	g.Country, g.State, g.City, g.CountryCode = names(path)
	for _, c := range path {
		g.Ancestors = append(g.Ancestors, c.LocationID)
	}
	if loc.Lat != nil && loc.Lng != nil {
		g.Center = &Point{"Point", [2]json.Number{json.Number(*loc.Lng), json.Number(*loc.Lat)}}
	}

	res := &Response{GeoInfo: g, Result: Result{
		Count:         count,
		AverageRating: avg,
		UpdatedAt:     updated.UTC().Format(timeLayout),
	}}
	if !withItems {
		return res, nil
	}

	// One extra row tells us whether another page exists.
	items, err := a.store.page(ctx, loc.Path, cursor, limit+1)
	if err != nil {
		return nil, err
	}
	if len(items) > limit {
		items = items[:limit]
		res.Result.NextCursor = items[limit-1].ID
	}
	if len(items) > 0 {
		ids := make([]int64, len(items))
		for i := range items {
			ids[i] = items[i].locationID
		}
		lines, err := a.store.lineages(ctx, ids)
		if err != nil {
			return nil, err
		}
		for i := range items {
			line, gi := lines[items[i].locationID], &items[i].GeoInfo
			gi.Categories = places(line)
			gi.Country, _, gi.City, gi.CountryCode = names(line)
		}
		if err := a.store.addAmenities(ctx, items); err != nil {
			return nil, err
		}
	}
	res.Result.Items = &items
	return res, nil
}
```

## 6. `main.go`

```go
package main

import (
	"context"
	"errors"
	"log"
	"net/http"
	"os"
	"os/signal"
	"syscall"
	"time"

	"github.com/jackc/pgx/v5/pgxpool"
)

func main() {
	url, key := os.Getenv("DATABASE_URL"), os.Getenv("API_KEY")
	if url == "" || key == "" {
		log.Fatal("DATABASE_URL and API_KEY are required")
	}

	ctx, stop := signal.NotifyContext(context.Background(), os.Interrupt, syscall.SIGTERM)
	defer stop()

	db, err := newPool(ctx, url)
	if err != nil {
		log.Fatal(err)
	}
	defer db.Close()
	if err := db.Ping(ctx); err != nil {
		log.Fatal(err)
	}

	srv := &http.Server{
		Addr:              ":8080",
		Handler:           newHandler(db, key),
		ReadHeaderTimeout: 5 * time.Second,
		WriteTimeout:      10 * time.Second,
		IdleTimeout:       60 * time.Second,
	}
	done := make(chan struct{})
	go func() {
		defer close(done)
		<-ctx.Done()
		c, cancel := context.WithTimeout(context.Background(), 10*time.Second)
		defer cancel()
		if err := srv.Shutdown(c); err != nil {
			log.Print(err)
		}
	}()

	log.Print("listening on ", srv.Addr)
	if err := srv.ListenAndServe(); !errors.Is(err, http.ErrServerClosed) {
		log.Fatal(err)
	}
	<-done
}

// newPool forces a fresh plan for each request's parameters.
func newPool(ctx context.Context, url string) (*pgxpool.Pool, error) {
	cfg, err := pgxpool.ParseConfig(url)
	if err != nil {
		return nil, err
	}
	cfg.ConnConfig.RuntimeParams["plan_cache_mode"] = "force_custom_plan"
	return pgxpool.NewWithConfig(ctx, cfg)
}
```

**Keep `force_custom_plan`.** `pgx` prepares statements by default, and PostgreSQL may switch a repeated one to a generic plan that ignores the actual location. The best page query strategy depends on location size, so a wrong plan can be very slow (section 10). The cost is planning time on every query.

Pool size can be set in the URL, for example `?pool_max_conns=10`.

## 7. `handler_test.go`

These run against the seeded database.

```go
package main

import (
	"context"
	"net/http"
	"net/http/httptest"
	"os"
	"testing"
)

func TestDetails(t *testing.T) {
	url := os.Getenv("DATABASE_URL")
	if url == "" {
		t.Skip("DATABASE_URL not set")
	}
	db, err := newPool(context.Background(), url)
	if err != nil {
		t.Fatal(err)
	}
	defer db.Close()
	h := newHandler(db, "test-key")

	cases := []struct {
		name, target, key string
		want              int
	}{
		{"no key", "/v1/category/details/japan:tokyo", "", 401},
		{"bad items", "/v1/category/details/japan:tokyo?items=2", "test-key", 400},
		{"bad limit", "/v1/category/details/japan:tokyo?limit=101", "test-key", 400},
		{"unknown", "/v1/category/details/nowhere", "test-key", 404},
		{"ok", "/v1/category/details/japan:tokyo?items=1&limit=2", "test-key", 200},
	}
	for _, c := range cases {
		t.Run(c.name, func(t *testing.T) {
			req := httptest.NewRequest(http.MethodGet, c.target, nil)
			req.Header.Set("x-api-key", c.key)
			rec := httptest.NewRecorder()
			h.ServeHTTP(rec, req)
			if rec.Code != c.want {
				t.Errorf("got %d, want %d: %s", rec.Code, c.want, rec.Body)
			}
		})
	}
}
```

## 8. Run

Start the database from the project folder, then run these in `api/`. Take the password from `compose.yaml`.

```bash
export DATABASE_URL="postgres://postgres:<password>@localhost:5433/category"
export API_KEY="dev-secret-key"
gofmt -w . && go vet ./... && go test ./...
go run .
```

```bash
curl -s -H "x-api-key: dev-secret-key" \
  "http://localhost:8080/v1/category/details/japan:tokyo?items=1&limit=2"
```

## 9. Docker

`api/Dockerfile`:

```dockerfile
FROM golang:1.26-alpine AS build
WORKDIR /src
COPY go.mod go.sum ./
RUN go mod download
COPY . .
RUN CGO_ENABLED=0 go build -o /api .

FROM gcr.io/distroless/static-debian12:nonroot
COPY --from=build /api /api
ENTRYPOINT ["/api"]
```

Add under `services:` in `compose.yaml`:

```yaml
  api:
    build: ./api
    ports: ["127.0.0.1:8080:8080"]
    environment:
      DATABASE_URL: postgres://postgres:<password>@db:5432/category
      API_KEY: dev-secret-key
    depends_on:
      db:
        condition: service_healthy
```

`service_healthy` needs a `healthcheck` on `db`.

## 10. Database benchmark

Run on generated data (about 1 million properties and 2.5 million listings), with a warm cache and one location of each size.

| Page query, planner's choice | First page | Deep page |
|---|---|---|
| Small location | 0.22 ms | 0.27 ms |
| City | 7.66 ms | 6.92 ms |
| Country | 1.88 ms | 0.45 ms |

The schema needs no design change. Forced strategies show the cost of a wrong plan: reading in ID order took up to 9.4 s on a small location, and collect-then-sort about 0.6 s on a country.

Not covered: generic prepared plans, mid-sized or sparse locations, concurrent load, and this Go code.

## 11. Before calling it done

- Compare each response with `demo.sql` output for the same slug, and check `items=0`.
- Follow `NextCursor` to the last page and confirm no listing repeats or is missing.
- Run `SHOW plan_cache_mode` through the API's pool and expect `force_custom_plan`.
- Load test small, mid-sized and country locations with concurrent requests against the `perf` database.
- Use a real API key from the environment outside local development.