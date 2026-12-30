package main

import (
	"bytes"
	"context"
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
	Proxies   []ProxyInfo `json:"proxies"`
	UpdatedAt string      `json:"updatedAt"`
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
	return m.doCtx(context.Background(), method, path, body, out)
}

func (m *mihomo) doCtx(ctx context.Context, method, path string, body any, out any) error {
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
	client := m.client
	if _, ok := ctx.Deadline(); ok {
		// 带上下文超时的请求（如单节点测速可达 10 秒）不受客户端全局 6 秒超时限制
		c := *m.client
		c.Timeout = 0
		client = &c
	}
	resp, err := client.Do(req.WithContext(ctx))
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

// 逐节点测速：GET /providers/proxies/{provider}/{node}/healthcheck?url=&timeout=
// （Clash Verge Rev 的 delayProxyByName / healthcheckNodeInProvider 走的就是这个接口）
func (m *mihomo) providerDelay(provider, node, testURL string, timeoutMs int) (int, bool) {
	ctx, cancel := context.WithTimeout(context.Background(), time.Duration(timeoutMs)*time.Millisecond+3*time.Second)
	defer cancel()
	var r struct {
		Delay int `json:"delay"`
	}
	err := m.doCtx(ctx, "GET", fmt.Sprintf("/providers/proxies/%s/%s/healthcheck?url=%s&timeout=%d",
		provider, url.PathEscape(node), url.PathEscape(testURL), timeoutMs), nil, &r)
	if err != nil || r.Delay <= 0 {
		return 0, false
	}
	return r.Delay, true
}

// PUT /providers/proxies/{name}：让内核立刻重新拉取订阅
func (m *mihomo) updateProvider(provider string) {
	ctx, cancel := context.WithTimeout(context.Background(), 40*time.Second)
	defer cancel()
	_ = m.doCtx(ctx, "PUT", "/providers/proxies/"+provider, nil, nil)
}

func (m *mihomo) providerUpdatedAt(provider string) string {
	var r ProviderResp
	if m.do("GET", "/providers/proxies/"+provider, nil, &r) != nil {
		return ""
	}
	return r.UpdatedAt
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
