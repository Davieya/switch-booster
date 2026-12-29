package main

import (
	"bytes"
	"encoding/json"
	"fmt"
	"io"
	"net/http"
	"net/url"
	"strings"
	"time"
)

// mihomo 内核的 HTTP API 客户端（external-controller，带 secret）。
// Windows 上 mihomo 不支持 unix socket，所以用 127.0.0.1 随机端口 + 随机 secret，
// 这套客户端在 macOS 上也能跑，方便本地测试。

type ProxyHistory struct {
	Time  string `json:"time"`
	Delay int    `json:"delay"`
}

type ProxyInfo struct {
	Name    string         `json:"name"`
	Type    string         `json:"type"`
	Now     string         `json:"now"`
	All     []string       `json:"all"`
	Alive   *bool          `json:"alive"`
	History []ProxyHistory `json:"history"`
}

type ProviderResp struct {
	Proxies []ProxyInfo `json:"proxies"`
}

type ConnMeta struct {
	SourceIP string `json:"sourceIP"`
	Host     string `json:"host"`
}

type Conn struct {
	ID       string   `json:"id"`
	Download int64    `json:"download"`
	Metadata ConnMeta `json:"metadata"`
	Chains   []string `json:"chains"`
}

type ConnsResp struct {
	Connections []Conn `json:"connections"`
}

type mihomo struct {
	base   string
	secret string
	client *http.Client
}

func newMihomo(port int, secret string) *mihomo {
	return &mihomo{
		base:   fmt.Sprintf("http://127.0.0.1:%d", port),
		secret: secret,
		client: &http.Client{Timeout: 6 * time.Second},
	}
}

func (m *mihomo) do(method, path string, body any, out any) error {
	var rdr io.Reader
	if body != nil {
		b, _ := json.Marshal(body)
		rdr = bytes.NewReader(b)
	}
	req, err := http.NewRequest(method, m.base+path, rdr)
	if err != nil {
		return err
	}
	req.Header.Set("Authorization", "Bearer "+m.secret)
	if body != nil {
		req.Header.Set("Content-Type", "application/json")
	}
	resp, err := m.client.Do(req)
	if err != nil {
		return err
	}
	defer resp.Body.Close()
	data, _ := io.ReadAll(resp.Body)
	if resp.StatusCode < 200 || resp.StatusCode >= 300 {
		return fmt.Errorf("%s %s: %d %s", method, path, resp.StatusCode, strings.TrimSpace(string(data)))
	}
	if out != nil {
		return json.Unmarshal(data, out)
	}
	return nil
}

func (m *mihomo) alive() bool {
	var v map[string]any
	return m.do("GET", "/version", nil, &v) == nil
}

func (m *mihomo) version() string {
	var v map[string]any
	if m.do("GET", "/version", nil, &v) != nil {
		return ""
	}
	s, _ := v["version"].(string)
	return s
}

func (m *mihomo) providerInfo() []ProxyInfo {
	var r ProviderResp
	if m.do("GET", "/providers/proxies/"+providerName, nil, &r) != nil {
		return nil
	}
	return r.Proxies
}

func (m *mihomo) group(name string) *ProxyInfo {
	var p ProxyInfo
	if m.do("GET", "/proxies/"+url.PathEscape(name), nil, &p) != nil {
		return nil
	}
	return &p
}

func (m *mihomo) selectNode(group, name string) {
	_ = m.do("PUT", "/proxies/"+url.PathEscape(group), map[string]string{"name": name}, nil)
}

func (m *mihomo) healthCheck() {
	_ = m.do("GET", "/providers/proxies/"+providerName+"/healthcheck", nil, nil)
}

func (m *mihomo) connections() []Conn {
	var r ConnsResp
	if m.do("GET", "/connections", nil, &r) != nil {
		return nil
	}
	return r.Connections
}

// 通过内核的 mixed-port 访问外部 IP 服务，得到当前节点的出口 IP
func (m *mihomo) exitIP(port int) string {
	c := &http.Client{
		Timeout:   8 * time.Second,
		Transport: &http.Transport{Proxy: http.ProxyURL(&url.URL{Scheme: "http", Host: fmt.Sprintf("127.0.0.1:%d", port)})},
	}
	resp, err := c.Get("https://myip.ipip.net")
	if err != nil {
		return ""
	}
	defer resp.Body.Close()
	b, _ := io.ReadAll(resp.Body)
	return strings.TrimSpace(string(b))
}
