package store

import (
	"encoding/json"
	"errors"
	"fmt"
	"sort"
	"time"

	"example.com/shortlink/internal/links"
)

// The data file of 1.0, before the format had a version: the links by code, with their target, owner, creation
// time and visits. 1.0 had no expiries, notes or disabled links. Such a file is read as it is, and written in the
// current format the next time the store is saved.
type legacyFile struct {
	Links map[string]legacyLink `json:"links"`
}

type legacyLink struct {
	Target  string    `json:"target"`
	Owner   string    `json:"owner"`
	Created time.Time `json:"created"`
	Hits    int64     `json:"hits"`
}

// isLegacy says whether data is a 1.0 file: a JSON object with no "version".
func isLegacy(data []byte) (bool, error) {
	var probe struct {
		Version *int `json:"version"`
	}
	if err := json.Unmarshal(data, &probe); err != nil {
		return false, err
	}
	return probe.Version == nil, nil
}

// readLegacy reads a 1.0 file's links, by code.
func readLegacy(data []byte) ([]links.Link, error) {
	var old legacyFile
	if err := json.Unmarshal(data, &old); err != nil {
		return nil, fmt.Errorf("not a 1.0 links file either: %w", err)
	}
	if old.Links == nil {
		return nil, errors.New("no version and no links: not a links file")
	}
	all := make([]links.Link, 0, len(old.Links))
	for code, l := range old.Links {
		if code == "" || l.Target == "" {
			return nil, fmt.Errorf("a 1.0 link without a code or a target: %q", code)
		}
		all = append(all, links.Link{Code: code, URL: l.Target, Owner: l.Owner, CreatedAt: l.Created, Clicks: l.Hits})
	}
	sort.Slice(all, func(i, j int) bool { return all[i].Code < all[j].Code })
	return all, nil
}
