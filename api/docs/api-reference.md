# API reference

## `GET /v1/category/details/{location}`

Returns the requested location's metadata and aggregate listing statistics. Set `items=1` to include property listings; otherwise the `Items` field is omitted. Location slugs use colons in the URL in place of their stored slash separators (for example, `usa:california:san-francisco`).

**Authentication:** send the configured API key in the `x-api-key` header. Missing or incorrect keys return `401`.

### Query parameters

All parameters are optional unless stated. Listing filters are applied only when `items=1`; use `items=1` to receive filtered listings. Different filters combine with AND. For a filtered request, `Count` is the total number of matching listings in the location subtree, regardless of page size or cursor. Without listing filters, `Count` remains the location-wide listing count. Filters do not change the location metadata or average rating.

| Parameter | Format / range | Behavior |
|---|---|---|
| `items` | `0`, `1`, `false`, `true` | Default `0`. Set to `1` or `true` to include listing results. |
| `limit` | Integer `1`–`100` | Page size; default `20`. |
| `cursor` | Listing ID, max 100 bytes | Continue after the returned `NextCursor`; omit for the first page. |
| `pet_friendly` | `true` or `false` | Match listings with the requested pet policy. |
| `eco_friendly` | `true` or `false` | Match listings with the requested eco-friendly value. |
| `guests` | Integer `1`–`50` | Require listing occupancy to be at least this value. |
| `min_price` | Non-negative decimal | Inclusive minimum nightly price. |
| `max_price` | Non-negative decimal | Inclusive maximum nightly price. |
| `amenities` | Comma-separated positive 32-bit integer IDs, max 100 | A listing must have **all** selected amenities; for example, `10,27`. IDs come from `amenity`. |
| `property_type` | Hyphen-separated positive 32-bit integer IDs, max 100 | A listing must match **any** selected ID; for example, `1-2-4-5`. IDs and names are listed below. |

Boolean filters accept lowercase `true` or `false`. A listing with an unknown (`NULL`) value does not match either value. Price bounds are inclusive and use the database's USD-per-night amount. Guest count is matched against the listing's occupancy, which must be at least the requested number. ID lists allow up to 100 unique positive 32-bit integers; malformed lists, duplicates, and non-positive or out-of-range integer values return `400`. A syntactically valid ID that is absent from the corresponding lookup table simply matches no listings.

### Property type IDs

| ID | Type |
|---:|---|
| `1` | Hotel |
| `2` | Aparthotel |
| `3` | Guesthouse |
| `4` | Inn |
| `5` | Resort |
| `6` | Villa |
| `7` | Condo |
| `8` | Ski |
| `9` | Cabins |
| `10` | Beach Houses |

The database stores these in `property_type` and references them from `listing.property_type_id`. Listings include both `PropertyTypeID` and the readable `PropertyType` name in responses. If an import needs a new type, add it to the lookup table and publish its assigned ID to API clients.

### Amenity IDs

The current demo database seeds these amenity IDs:

| ID | Amenity |
|---:|---|
| `1` | Air Conditioner |
| `2` | Balcony/Terrace |
| `5` | Child Friendly |
| `7` | Internet |
| `9` | Laundry |
| `10` | Parking |
| `11` | Pet Friendly |
| `14` | TV |
| `15` | View |
| `16` | Wheelchair Accessible |
| `27` | EV Charge Station |
| `33` | Fireplace |
| `34` | Restaurant |
| `35` | Bar |
| `59` | Heating |

Amenity IDs are stored in `amenity`; an importer may provide additional IDs. Select multiple amenities with commas, and every selected amenity must be present on a matching listing. The `pet_friendly` filter is separate from the `11` Pet Friendly amenity.

Prices use the database's existing **USD per night** values. This endpoint does not convert currency; a client showing ৳ must convert the API's price values and filter bounds consistently.

Pet-policy data must be populated by the upstream data import. Check-in/check-out and date availability are not supported filters; `check_in` and `check_out` query parameters are ignored by the current API.

### Example request

```sh
curl -G "http://localhost:8000/v1/category/details/usa:california:san-francisco" \
  -H "x-api-key: development-only" \
  --data-urlencode "items=1" \
  --data-urlencode "limit=20" \
  --data-urlencode "pet_friendly=true" \
  --data-urlencode "eco_friendly=true" \
  --data-urlencode "guests=2" \
  --data-urlencode "min_price=100" \
  --data-urlencode "max_price=250" \
  --data-urlencode "amenities=10,15" \
  --data-urlencode "property_type=1"
```

### Response

Successful requests return `200 application/json`. The existing top-level response shape is:

```json
{
  "GeoInfo": {
    "LocationID": "178305",
    "LocationSlug": "usa/california/san-francisco",
    "LocationType": "city",
    "Name": "San Francisco, California, USA",
    "ShortName": "San Francisco",
    "Lat": "37.7874",
    "Lng": "-122.4082",
    "Center": { "Type": "Point", "Coordinates": [-122.4082, 37.7874] },
    "Display": ["usa", "california", "san-francisco"],
    "Breadcrumbs": [
      { "LocationID": "201", "Name": "USA", "Slug": "usa", "Type": "country" },
      { "LocationID": "206", "Name": "California", "Slug": "usa/california", "Type": "state" },
      { "LocationID": "178305", "Name": "San Francisco", "Slug": "usa/california/san-francisco", "Type": "city" }
    ],
    "Ancestors": ["201", "206", "178305"],
    "Country": "USA",
    "CountryCode": "US",
    "LocationList": { "Regions": [], "Cities": [], "Neighborhoods": [] }
  },
  "Result": {
    "Count": 1,
    "Items": [
      {
        "ID": "CAT-DEMO-WHARF-0001",
        "PropertyGroupID": "PG-020020",
        "Feed": 90,
        "GeoInfo": {
          "Categories": [],
          "LocationID": "800128",
          "City": "San Francisco",
          "Country": "USA"
        },
        "Property": {
          "PropertyName": "Demo Fishermans Wharf Hotel",
          "PropertySlug": "demo-fishermans-wharf-hotel",
          "PropertyTypeID": 1,
          "PropertyType": "Hotel",
          "Amenities": { "7": "Internet", "10": "Parking", "15": "View" },
          "TopAmenities": ["Internet", "Parking", "View"],
          "TopListedAmenities": [
            { "ID": "7", "Name": "Internet" },
            { "ID": "10", "Name": "Parking" },
            { "ID": "15", "Name": "View" }
          ],
          "Price": 205,
          "EcoFriendly": true,
          "PetFriendly": true
        },
        "Partner": {
          "ID": "CAT-DEMO-WHARF-0001",
          "Name": "Booking.com",
          "PropertyType": "Hotel",
          "URL": "https://www.booking.com/searchresults.html?ss=demo+fishermans+wharf+hotel"
        }
      }
    ],
    "AverageRating": 8.23,
    "UpdatedAt": "2026-12-22T06:31:18.631449+00:00"
  }
}
```

The sample is abbreviated: breadcrumb and listing category arrays may contain entries, and optional fields are omitted when not available. `NextCursor` appears only when another page exists. Each listing's `Property` includes `PetFriendly` when the source has provided a value. `Items` is omitted when `items=0`; with `items=1`, it is always an array, including when empty. `GeoInfo` and response field definitions are described in [design.md](../../design.md).

### Errors

Errors use JSON: `{"error":"message"}`.

| Status | Meaning |
|---|---|
| `400 Bad Request` | Invalid filter, `items`, `limit`, or cursor. |
| `401 Unauthorized` | Missing or invalid `x-api-key`. |
| `404 Not Found` | Unknown location slug or listing ID. |
| `500 Internal Server Error` | Database or response encoding failure. |

## `GET /v1/listing/details/{id}`

Returns one listing using the `ID` value from a category response. This is the listing ID, not `PropertyGroupID`; offers for the same property from different partners have different listing IDs. The endpoint uses the same API-key authentication and returns the listing object directly, with the same fields as an entry in `Result.Items`.

```sh
curl -H "x-api-key: development-only" \
  "http://localhost:8000/v1/listing/details/CAT-DEMO-WHARF-0001"
```
### Sample response

```json
{
    "ID": "CAT-DEMO-WHARF-0001",
    "PropertyGroupID": "PG-020020",
    "Feed": 90,
    "GeoInfo": {
        "Categories": [
            {
                "LocationID": "201",
                "Name": "USA",
                "Slug": "usa",
                "Type": "country",
                "Display": [
                    "usa"
                ]
            },
            {
                "LocationID": "206",
                "Name": "California",
                "Slug": "usa/california",
                "Type": "state",
                "Display": [
                    "usa",
                    "california"
                ]
            },
            {
                "LocationID": "178305",
                "Name": "San Francisco",
                "Slug": "usa/california/san-francisco",
                "Type": "city",
                "Display": [
                    "usa",
                    "california",
                    "san-francisco"
                ]
            },
            {
                "LocationID": "800128",
                "Name": "Fisherman's Wharf",
                "Slug": "usa/california/san-francisco/fisherman-s-wharf",
                "Type": "neighborhood",
                "Display": [
                    "usa",
                    "california",
                    "san-francisco",
                    "fisherman-s-wharf"
                ]
            }
        ],
        "LocationID": "800128",
        "City": "San Francisco",
        "Country": "USA",
        "CountryCode": "US",
        "Display": "Fisherman's Wharf, San Francisco, USA",
        "Lat": "37.8080",
        "Lng": "-122.4177"
    },
    "Property": {
        "PropertyName": "Demo Fishermans Wharf Hotel",
        "PropertySlug": "demo-fishermans-wharf-hotel",
        "PropertyTypeID": 1,
        "PropertyType": "Hotel",
        "Amenities": {
            "10": "Parking",
            "15": "View",
            "7": "Internet"
        },
        "TopAmenities": [
            "Internet",
            "Parking",
            "View"
        ],
        "TopListedAmenities": [
            {
                "ID": "7",
                "Name": "Internet"
            },
            {
                "ID": "10",
                "Name": "Parking"
            },
            {
                "ID": "15",
                "Name": "View"
            }
        ],
        "Counts": {
            "Bedroom": 2,
            "Bathroom": 1,
            "Reviews": 370,
            "Occupancy": 3
        },
        "Price": 205,
        "ReviewScore": 8.5,
        "StarRating": 4,
        "RoomSize": 440,
        "EcoFriendly": true,
        "PetFriendly": true,
        "FeatureImage": "category-demo-cat-demo-wharf-0001",
        "UpdatedAt": "2026-12-22T00:00:00+00:00"
    },
    "Partner": {
        "ID": "CAT-DEMO-WHARF-0001",
        "Name": "Booking.com",
        "PropertyType": "Hotel",
        "URL": "https://www.booking.com/searchresults.html?ss=demo+fishermans+wharf+hotel"
    }
}
```


An unknown ID returns `404` with `{"error":"unknown listing"}`.
