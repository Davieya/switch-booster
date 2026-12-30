package main

import (
	"crypto/rand"
	"embed"
	"encoding/hex"
	"encoding/json"
	"fmt"
	"io/fs"
	"net"
	"net/http"
	"os"
	"path/filepath"
	"strings"
	"time"
)

//go:embed ui
var uiFS embed.FS

// 本地控制页面 + API。只监听 127.0.0.1，所有 API 需要带本次启动的随机 token
// （页面从 URL 的 #k= 里读到后放在 X-Token 头里）。这样别的网页无法跨站调用
// /api/subscription 之类把你的流量导向别人的节点。
func (a *App) startServer() (string, error) {
	a.token = randomToken()
	port := 17898
	for ; port < 17920; port++ {
		if portFree(port) {
			break
		}
	}
	a.uiPort = port
	_ = os.WriteFile(filepath.Join(a.dir, "ui.txt"), []byte(fmt.Sprintf("%d %s", port, a.token)), 0o600)

	mux := http.NewServeMux()
	mux.HandleFunc("/api/state", a.withToken(a.apiState))
	mux.HandleFunc("/api/subscription", a.withToken(a.apiSubscription))
	mux.HandleFunc("/api/start", a.withToken(a.apiStart))
	mux.HandleFunc("/api/stop", a.withToken(a.apiStop))
	mux.HandleFunc("/api/select", a.withToken(a.apiSelect))
	mux.HandleFunc("/api/test", a.withToken(a.apiTest))
	mux.HandleFunc("/api/update", a.withToken(a.apiUpdate))
	mux.HandleFunc("/api/edit", a.withToken(a.apiEdit))
	mux.HandleFunc("/api/cancel", a.withToken(a.apiCancel))
	mux.HandleFunc("/api/clear", a.withToken(a.apiClear))
	mux.HandleFunc("/api/quit", a.withToken(a.apiQuit))
	mux.HandleFunc("/", func(w http.ResponseWriter, r *http.Request) {
		if r.URL.Path != "/" {
			f, err := fs.ReadFile(uiFS, "ui"+r.URL.Path)
			if err != nil {
				http.NotFound(w, r)
				return
			}
			switch {
			case strings.HasSuffix(r.URL.Path, ".css"):
				w.Header().Set("Content-Type", "text/css; charset=utf-8")
			case strings.HasSuffix(r.URL.Path, ".js"):
				w.Header().Set("Content-Type", "application/javascript; charset=utf-8")
			case strings.HasSuffix(r.URL.Path, ".html"):
				w.Header().Set("Content-Type", "text/html; charset=utf-8")
			}
			_, _ = w.Write(f)
			return
		}
		b, _ := fs.ReadFile(uiFS, "ui/index.html")
		w.Header().Set("Content-Type", "text/html; charset=utf-8")
		_, _ = w.Write(b)
	})

	ln, err := net.Listen("tcp", fmt.Sprintf("127.0.0.1:%d", port))
	if err != nil {
		return "", err
	}
	go func() { _ = http.Serve(ln, mux) }()
	return a.uiURL(), nil
}

func randomToken() string {
	b := make([]byte, 16)
	_, _ = rand.Read(b)
	return hex.EncodeToString(b)
}

// 面板地址；带 token 的 fragment 不会发给服务器，只在本机浏览器里使用
func (a *App) uiURL() string {
	return fmt.Sprintf("http://127.0.0.1:%d/#k=%s", a.uiPort, a.token)
}

func (a *App) openUI() { openBrowser(a.uiURL()) }

func (a *App) withToken(next func(w http.ResponseWriter, r *http.Request)) http.HandlerFunc {
	return func(w http.ResponseWriter, r *http.Request) {
		if r.Header.Get("X-Token") != a.token || a.token == "" {
			http.Error(w, "forbidden", http.StatusForbidden)
			return
		}
		w.Header().Set("Cache-Control", "no-store")
		next(w, r)
	}
}

func writeJSON(w http.ResponseWriter, v any) {
	w.Header().Set("Content-Type", "application/json; charset=utf-8")
	_ = json.NewEncoder(w).Encode(v)
}

func (a *App) apiState(w http.ResponseWriter, r *http.Request) {
	writeJSON(w, a.snapshot())
}

func (a *App) apiSubscription(w http.ResponseWriter, r *http.Request) {
	var body struct {
		URL string `json:"url"`
	}
	_ = json.NewDecoder(r.Body).Decode(&body)
	a.saveSubscription(body.URL)
	writeJSON(w, a.snapshot())
}

func (a *App) apiStart(w http.ResponseWriter, r *http.Request) {
	a.start()
	writeJSON(w, a.snapshot())
}

func (a *App) apiStop(w http.ResponseWriter, r *http.Request) {
	a.stop()
	writeJSON(w, a.snapshot())
}

func (a *App) apiSelect(w http.ResponseWriter, r *http.Request) {
	var body struct {
		Name string `json:"name"`
	}
	_ = json.NewDecoder(r.Body).Decode(&body)
	if body.Name != "" {
		a.selectNode(body.Name)
	}
	writeJSON(w, a.snapshot())
}

func (a *App) apiTest(w http.ResponseWriter, r *http.Request) {
	a.testDelays()
	writeJSON(w, a.snapshot())
}

func (a *App) apiEdit(w http.ResponseWriter, r *http.Request) {
	a.editSubscription()
	writeJSON(w, a.snapshot())
}

func (a *App) apiCancel(w http.ResponseWriter, r *http.Request) {
	a.cancelEditSubscription()
	writeJSON(w, a.snapshot())
}

func (a *App) apiUpdate(w http.ResponseWriter, r *http.Request) {
	a.updateSubscription()
	writeJSON(w, a.snapshot())
}

func (a *App) apiClear(w http.ResponseWriter, r *http.Request) {
	a.clearData()
	writeJSON(w, a.snapshot())
}

func (a *App) apiQuit(w http.ResponseWriter, r *http.Request) {
	w.WriteHeader(http.StatusNoContent)
	go func() {
		time.Sleep(200 * time.Millisecond)
		a.quit()
	}()
}
