// A small HTTP service that exercises the three things a scratch image lacks:
// CA certificates (/fetch), time zone data (/time) and a user database (/).
package main

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"log/slog"
	"net/http"
	"os"
	"os/signal"
	"runtime"
	"syscall"
	"time"
)

// Set at build time: go build -ldflags "-X main.version=1.2.3"
var version = "dev"

type config struct {
	port     string
	timeZone string
	fetchURL string
}

func loadConfig() config {
	return config{
		port:     getenv("PORT", "8080"),
		timeZone: getenv("TIME_ZONE", "Asia/Kolkata"),
		// Operator-configured only. The URL is never taken from the request,
		// so this endpoint cannot be used to reach arbitrary hosts (SSRF).
		fetchURL: getenv("FETCH_URL", "https://example.com/"),
	}
}

func getenv(key, fallback string) string {
	if v := os.Getenv(key); v != "" {
		return v
	}
	return fallback
}

func writeJSON(w http.ResponseWriter, status int, body any) {
	w.Header().Set("Content-Type", "application/json")
	w.WriteHeader(status)
	_ = json.NewEncoder(w).Encode(body)
}

func newMux(cfg config, logger *slog.Logger) *http.ServeMux {
	client := &http.Client{Timeout: 5 * time.Second}
	mux := http.NewServeMux()

	mux.HandleFunc("GET /health", func(w http.ResponseWriter, r *http.Request) {
		writeJSON(w, http.StatusOK, map[string]string{"status": "ok"})
	})

	mux.HandleFunc("GET /{$}", func(w http.ResponseWriter, r *http.Request) {
		writeJSON(w, http.StatusOK, map[string]any{
			"service":   "week06-hello",
			"version":   version,
			"goVersion": runtime.Version(),
			"os":        runtime.GOOS,
			"arch":      runtime.GOARCH,
			"uid":       os.Getuid(),
			"gid":       os.Getgid(),
		})
	})

	mux.HandleFunc("GET /time", func(w http.ResponseWriter, r *http.Request) {
		loc, err := time.LoadLocation(cfg.timeZone)
		if err != nil {
			logger.Error("time zone lookup failed", "zone", cfg.timeZone, "err", err)
			writeJSON(w, http.StatusInternalServerError, map[string]string{"zone": cfg.timeZone, "error": err.Error()})
			return
		}
		writeJSON(w, http.StatusOK, map[string]string{
			"zone":  cfg.timeZone,
			"local": time.Now().In(loc).Format(time.RFC3339),
		})
	})

	mux.HandleFunc("GET /fetch", func(w http.ResponseWriter, r *http.Request) {
		req, err := http.NewRequestWithContext(r.Context(), http.MethodGet, cfg.fetchURL, nil)
		if err != nil {
			writeJSON(w, http.StatusInternalServerError, map[string]string{"error": "invalid FETCH_URL"})
			return
		}
		start := time.Now()
		resp, err := client.Do(req)
		if err != nil {
			logger.Error("fetch failed", "url", cfg.fetchURL, "err", err)
			writeJSON(w, http.StatusBadGateway, map[string]string{"url": cfg.fetchURL, "error": err.Error()})
			return
		}
		resp.Body.Close()
		writeJSON(w, http.StatusOK, map[string]any{
			"url":    cfg.fetchURL,
			"status": resp.StatusCode,
			"ms":     time.Since(start).Milliseconds(),
		})
	})

	return mux
}

// healthcheck lets a shell-less image run HEALTHCHECK ["/hello", "healthcheck"].
func healthcheck(port string) int {
	client := &http.Client{Timeout: 2 * time.Second}
	resp, err := client.Get("http://127.0.0.1:" + port + "/health")
	if err != nil {
		fmt.Fprintln(os.Stderr, "unhealthy:", err)
		return 1
	}
	defer resp.Body.Close()
	if resp.StatusCode != http.StatusOK {
		fmt.Fprintln(os.Stderr, "unhealthy: status", resp.StatusCode)
		return 1
	}
	return 0
}

func main() {
	cfg := loadConfig()
	if len(os.Args) > 1 && os.Args[1] == "healthcheck" {
		os.Exit(healthcheck(cfg.port))
	}

	logger := slog.New(slog.NewJSONHandler(os.Stdout, nil))
	srv := &http.Server{
		Addr:              ":" + cfg.port,
		Handler:           newMux(cfg, logger),
		ReadHeaderTimeout: 5 * time.Second,
		ReadTimeout:       10 * time.Second,
		WriteTimeout:      15 * time.Second,
		IdleTimeout:       60 * time.Second,
	}

	ctx, stop := signal.NotifyContext(context.Background(), syscall.SIGINT, syscall.SIGTERM)
	defer stop()

	go func() {
		logger.Info("listening", "port", cfg.port, "version", version, "arch", runtime.GOARCH, "uid", os.Getuid())
		if err := srv.ListenAndServe(); err != nil && !errors.Is(err, http.ErrServerClosed) {
			logger.Error("server failed", "err", err)
			os.Exit(1)
		}
	}()

	<-ctx.Done()
	logger.Info("shutting down")
	shutdownCtx, cancel := context.WithTimeout(context.Background(), 5*time.Second)
	defer cancel()
	if err := srv.Shutdown(shutdownCtx); err != nil {
		logger.Error("shutdown failed", "err", err)
		os.Exit(1)
	}
}
