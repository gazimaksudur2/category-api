package main

import "encoding/json"

type Response struct {
	GeoInfo GeoInfo `json:"GeoInfo"`
	Result  Result  `json:"Result"`
}

type Place struct {
	LocationID string   `json:"LocationID"`
	Name       string   `json:"Name"`
	Slug       string   `json:"Slug"`
	Type       string   `json:"Type"`
	Display    []string `json:"Display,omitempty"`
}

type Point struct {
	Type        string         `json:"Type"`
	Coordinates [2]json.Number `json:"Coordinates"`
}

type LocationList struct {
	Regions       []Place `json:"Regions"`
	Cities        []Place `json:"Cities"`
	Neighborhoods []Place `json:"Neighborhoods"`
}

type GeoInfo struct {
	LocationID    string       `json:"LocationID"`
	LocationSlug  string       `json:"LocationSlug"`
	LocationType  string       `json:"LocationType"`
	Name          string       `json:"Name"`
	ShortName     string       `json:"ShortName"`
	GooglePlaceID *string      `json:"GooglePlaceId,omitempty"`
	Lat           *string      `json:"Lat,omitempty"`
	Lng           *string      `json:"Lng,omitempty"`
	Center        *Point       `json:"Center,omitempty"`
	Display       []string     `json:"Display"`
	Breadcrumbs   []Place      `json:"Breadcrumbs"`
	Ancestors     []string     `json:"Ancestors"`
	Country       string       `json:"Country,omitempty"`
	State         string       `json:"State,omitempty"`
	City          string       `json:"City,omitempty"`
	CountryCode   string       `json:"CountryCode,omitempty"`
	LocationList  LocationList `json:"LocationList"`
}

type Result struct {
	Count         int64        `json:"Count"`
	Items         *[]Item      `json:"Items,omitempty"`
	NextCursor    *string      `json:"NextCursor,omitempty"`
	AverageRating *json.Number `json:"AverageRating,omitempty"`
	UpdatedAt     string       `json:"UpdatedAt"`
}

type Item struct {
	ID              string      `json:"ID"`
	PropertyGroupID string      `json:"PropertyGroupID"`
	Feed            int         `json:"Feed"`
	GeoInfo         ItemGeoInfo `json:"GeoInfo"`
	Property        Property    `json:"Property"`
	Partner         Partner     `json:"Partner"`

	locationID int64
}

type ItemGeoInfo struct {
	Categories         []Place `json:"Categories"`
	LocationID         string  `json:"LocationID"`
	City               string  `json:"City,omitempty"`
	Country            string  `json:"Country,omitempty"`
	CountryCode        string  `json:"CountryCode,omitempty"`
	Display            *string `json:"Display,omitempty"`
	Lat                *string `json:"Lat,omitempty"`
	Lng                *string `json:"Lng,omitempty"`
	DistanceFromCenter *string `json:"DistanceFromCenter,omitempty"`
}

type Amenity struct {
	ID   string `json:"ID"`
	Name string `json:"Name"`
}

type Counts struct {
	Bedroom   *int `json:"Bedroom,omitempty"`
	Bathroom  *int `json:"Bathroom,omitempty"`
	Reviews   *int `json:"Reviews,omitempty"`
	Occupancy *int `json:"Occupancy,omitempty"`
}

type Property struct {
	PropertyName       string            `json:"PropertyName"`
	PropertySlug       string            `json:"PropertySlug"`
	PropertyTypeID     int32             `json:"PropertyTypeID"`
	PropertyType       string            `json:"PropertyType"`
	Amenities          map[string]string `json:"Amenities,omitempty"`
	TopAmenities       []string          `json:"TopAmenities,omitempty"`
	TopListedAmenities *[]Amenity        `json:"TopListedAmenities,omitempty"`
	Counts             *Counts           `json:"Counts,omitempty"`
	Price              json.Number       `json:"Price"`
	ReviewScore        *json.Number      `json:"ReviewScore,omitempty"`
	StarRating         *json.Number      `json:"StarRating,omitempty"`
	RoomSize           *json.Number      `json:"RoomSize,omitempty"`
	EcoFriendly        *bool             `json:"EcoFriendly,omitempty"`
	PetFriendly        *bool             `json:"PetFriendly,omitempty"`
	FeatureImage       *string           `json:"FeatureImage,omitempty"`
	UpdatedAt          *string           `json:"UpdatedAt,omitempty"`
}

type Partner struct {
	ID           string  `json:"ID"`
	Name         string  `json:"Name,omitempty"`
	PropertyType *string `json:"PropertyType,omitempty"`
	URL          string  `json:"URL"`
}

type lineage struct {
	place        Place
	locationType string
	countryCode  *string
}

func jsonNumber(value *string) *json.Number {
	if value == nil {
		return nil
	}
	number := json.Number(*value)
	return &number
}
