package main

import (
	"encoding/json"
	"io"
	"log/slog"
	"net/http"
	"net/http/httptest"
	"testing"
)

func TestEndpoints(t *testing.T) {
	cfg := config{port: "0", timeZone: "UTC", fetchURL: "http://127.0.0.1:1/unused"}
	srv := httptest.NewServer(newMux(cfg, slog.New(slog.NewTextHandler(io.Discard, nil))))
	defer srv.Close()

	cases := []struct {
		path string
		want int
	}{
		{"/health", http.StatusOK},
		{"/", http.StatusOK},
		{"/time", http.StatusOK},
		{"/fetch", http.StatusBadGateway},
		{"/missing", http.StatusNotFound},
	}
	for _, c := range cases {
		resp, err := http.Get(srv.URL + c.path)
		if err != nil {
			t.Fatalf("%s: %v", c.path, err)
		}
		resp.Body.Close()
		if resp.StatusCode != c.want {
			t.Errorf("%s: status %d, want %d", c.path, resp.StatusCode, c.want)
		}
	}
}

func TestUnknownTimeZone(t *testing.T) {
	cfg := config{timeZone: "Not/AZone"}
	srv := httptest.NewServer(newMux(cfg, slog.New(slog.NewTextHandler(io.Discard, nil))))
	defer srv.Close()

	resp, err := http.Get(srv.URL + "/time")
	if err != nil {
		t.Fatal(err)
	}
	defer resp.Body.Close()
	var body map[string]string
	if err := json.NewDecoder(resp.Body).Decode(&body); err != nil {
		t.Fatal(err)
	}
	if resp.StatusCode != http.StatusInternalServerError || body["error"] == "" {
		t.Errorf("got %d %v, want 500 with an error", resp.StatusCode, body)
	}
}
