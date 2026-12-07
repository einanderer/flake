// llama-idle-proxy: reverse proxy in front of a model server that starts the
// backend on first request and stops it after an idle timeout, so the GPU
// VRAM is only occupied while the model is actually in use.
//
// Single backend (llama-server in router mode): the proxy listens on --listen
// (what clients already target, 127.0.0.1:8080) and forwards to --backend
// (127.0.0.1:8081). It manages the systemd service --service via
// `systemctl start/stop`.
//
// Routed backends (servers that hold one model each): every
// --route MODEL=SERVICE=BACKEND names the service and address that serve
// MODEL. The request's JSON "model" field picks the route. The services are
// expected to conflict with each other in systemd, so starting one stops the
// others; a switch waits until the requests of the other route have finished.
package main

import (
	"bytes"
	"encoding/json"
	"flag"
	"fmt"
	"io"
	"log"
	"net/http"
	"net/http/httputil"
	"net/url"
	"os/exec"
	"strings"
	"sync"
	"time"
)

type route struct {
	model   string
	service string
	backend string
	proxy   *httputil.ReverseProxy
}

// routeFlags collects repeated --route MODEL=SERVICE=BACKEND flags.
type routeFlags []*route

func (f *routeFlags) String() string { return fmt.Sprint(len(*f), " routes") }

func (f *routeFlags) Set(v string) error {
	parts := strings.Split(v, "=")
	if len(parts) != 3 || parts[0] == "" || parts[1] == "" || parts[2] == "" {
		return fmt.Errorf("want MODEL=SERVICE=BACKEND, got %q", v)
	}
	*f = append(*f, &route{model: parts[0], service: parts[1], backend: parts[2]})
	return nil
}

var (
	listenAddr = flag.String("listen", "127.0.0.1:8080", "address to listen on (client-facing)")
	backend    = flag.String("backend", "127.0.0.1:8081", "backend address (single-backend mode)")
	svcName    = flag.String("service", "llama-cpp.service", "systemd service to manage (single-backend mode)")
	idleSec    = flag.Int("idle", 300, "stop backend after this many seconds without requests")
	startupSec = flag.Int("startup", 90, "max seconds to wait for backend readiness")
	routes     routeFlags
)

// state is guarded by mu.
var (
	mu          = sync.Mutex{}
	lastRequest = time.Time{}
	// active is the route whose backend was started last; serving counts the
	// requests that hold a route (being proxied, or waiting for its start).
	active  *route
	serving = map[*route]int{}
	// switchMu serialises route switches, so two backends are never started at once.
	switchMu = sync.Mutex{}
)

func systemctl(args ...string) error {
	cmd := exec.Command("systemctl", args...)
	out, err := cmd.CombinedOutput()
	if err != nil {
		return fmt.Errorf("systemctl %v: %v: %s", args, err, strings.TrimSpace(string(out)))
	}
	return nil
}

func svcActive(service string) bool {
	out, err := exec.Command("systemctl", "is-active", service).CombinedOutput()
	if err != nil {
		return false
	}
	return strings.TrimSpace(string(out)) == "active"
}

func probeBackend(rt *route) bool {
	client := &http.Client{Timeout: 1 * time.Second}
	resp, err := client.Get("http://" + rt.backend + "/health")
	if err != nil {
		return false
	}
	resp.Body.Close()
	return resp.StatusCode == http.StatusOK
}

// release gives up a request's hold on rt.
func release(rt *route) {
	mu.Lock()
	defer mu.Unlock()
	if serving[rt] > 0 {
		serving[rt]--
	}
	lastRequest = time.Now()
}

// acquire returns nil once rt's backend is healthy and the request holds rt
// (the caller releases it). It starts the service if necessary. Starting it
// stops the services it conflicts with, so a switch to another route waits
// until no request holds the previous one. Safe for concurrent callers.
func acquire(r *http.Request, rt *route) error {
	mu.Lock()
	lastRequest = time.Now()
	if active == rt {
		serving[rt]++
		mu.Unlock()
		if probeBackend(rt) {
			return nil
		}
		release(rt)
	} else {
		mu.Unlock()
	}

	switchMu.Lock()
	defer switchMu.Unlock()
	for {
		mu.Lock()
		busy := false
		for other, n := range serving {
			if other != rt && n > 0 {
				busy = true
			}
		}
		if !busy {
			active = rt
			serving[rt]++
			mu.Unlock()
			break
		}
		mu.Unlock()
		select {
		case <-r.Context().Done():
			return r.Context().Err()
		case <-time.After(200 * time.Millisecond):
		}
	}
	if probeBackend(rt) {
		return nil
	}
	if err := systemctl("start", rt.service); err != nil {
		release(rt)
		return err
	}
	log.Printf("started %s, waiting for readiness", rt.service)
	deadline := time.Now().Add(time.Duration(*startupSec) * time.Second)
	for time.Now().Before(deadline) {
		if probeBackend(rt) {
			return nil
		}
		time.Sleep(1 * time.Second)
	}
	release(rt)
	return fmt.Errorf("%s not ready after %ds", rt.service, *startupSec)
}

// maybeStop stops every managed backend that is still running if no request
// holds a route and the proxy has been idle long enough. Runs periodically.
func maybeStop() {
	mu.Lock()
	defer mu.Unlock()
	for _, n := range serving {
		if n > 0 {
			return
		}
	}
	idle := time.Since(lastRequest)
	if idle < time.Duration(*idleSec)*time.Second {
		return
	}
	for _, rt := range routes {
		if !svcActive(rt.service) {
			continue
		}
		log.Printf("idle for %v, stopping %s (freeing VRAM)", idle.Round(time.Second), rt.service)
		if err := systemctl("stop", rt.service); err != nil {
			log.Printf("stop failed: %v", err)
		}
	}
}

func apiError(w http.ResponseWriter, status int, msg string) {
	w.Header().Set("Content-Type", "application/json")
	w.WriteHeader(status)
	json.NewEncoder(w).Encode(map[string]any{"error": map[string]any{"message": msg, "type": "invalid_request_error"}})
}

// listModels answers /v1/models from the route table, without starting anything.
func listModels(w http.ResponseWriter) {
	data := []map[string]any{}
	for _, rt := range routes {
		data = append(data, map[string]any{"id": rt.model, "object": "model", "owned_by": "llama-idle-proxy"})
	}
	w.Header().Set("Content-Type", "application/json")
	json.NewEncoder(w).Encode(map[string]any{"object": "list", "data": data})
}

// pickRoute returns the route a request belongs to. With --route flags that is
// the route of the body's "model"; the body is read and put back for the proxy.
func pickRoute(r *http.Request, routed bool) (*route, error) {
	if !routed {
		return routes[0], nil
	}
	body, err := io.ReadAll(r.Body)
	if err != nil {
		return nil, fmt.Errorf("reading the request body: %v", err)
	}
	r.Body = io.NopCloser(bytes.NewReader(body))
	var req struct {
		Model string `json:"model"`
	}
	_ = json.Unmarshal(body, &req)
	names := []string{}
	for _, rt := range routes {
		if rt.model == req.Model {
			return rt, nil
		}
		names = append(names, rt.model)
	}
	return nil, fmt.Errorf("unknown model %q; this endpoint serves: %s", req.Model, strings.Join(names, ", "))
}

func main() {
	flag.Var(&routes, "route", "MODEL=SERVICE=BACKEND: serve MODEL from BACKEND, managed as SERVICE (repeatable; replaces --backend/--service)")
	flag.Parse()
	routed := len(routes) > 0
	if !routed {
		routes = routeFlags{{service: *svcName, backend: *backend}}
	}
	for _, rt := range routes {
		backendURL, err := url.Parse("http://" + rt.backend)
		if err != nil {
			log.Fatalf("invalid backend URL: %v", err)
		}
		rt.proxy = &httputil.ReverseProxy{
			Rewrite: func(r *httputil.ProxyRequest) {
				r.SetURL(backendURL)
			},
			ErrorHandler: func(w http.ResponseWriter, r *http.Request, err error) {
				log.Printf("proxy error: %v", err)
				http.Error(w, "backend error", http.StatusBadGateway)
			},
		}
		log.Printf("llama-idle-proxy: %s -> %s (service=%s model=%q idle=%ds)",
			*listenAddr, rt.backend, rt.service, rt.model, *idleSec)
	}

	// periodic idle stopper
	go func() {
		tick := time.NewTicker(15 * time.Second)
		for range tick.C {
			maybeStop()
		}
	}()

	handler := http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if routed && r.Method == http.MethodGet && (r.URL.Path == "/v1/models" || r.URL.Path == "/models") {
			listModels(w)
			return
		}
		rt, err := pickRoute(r, routed)
		if err != nil {
			apiError(w, http.StatusNotFound, err.Error())
			return
		}
		if err := acquire(r, rt); err != nil {
			log.Printf("backend not ready: %v", err)
			http.Error(w, "backend not ready", http.StatusServiceUnavailable)
			return
		}
		defer release(rt)
		rt.proxy.ServeHTTP(w, r)
	})

	log.Printf("listening on %s", *listenAddr)
	srv := &http.Server{Addr: *listenAddr, Handler: handler}
	if err := srv.ListenAndServe(); err != nil {
		log.Fatalf("listen: %v", err)
	}
}
