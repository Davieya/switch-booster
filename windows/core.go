package main

import (
	"crypto/rand"
	"crypto/sha256"
	_ "embed"
	"encoding/hex"
	"fmt"
	"net"
	"os"
	"os/exec"
	"path/filepath"
	"strings"
	"sync"
	"time"
)

// 内嵌的 mihomo Windows 内核（zip，构建时固定版本 + sha256 校验）
//
//go:embed core/mihomo-windows-amd64.zip
var mihomoZip []byte

//go:embed core/SHA256
var mihomoZipSHA string

const (
	groupName        = "Switch"
	autoGroupName    = "Auto"
	auto1xGroupName  = "Auto-1x"
	autoAllGroupName = "Auto-All"
	providerName     = "sub"
	regionFilter     = "(?i)港|hk|hong|日|jp|japan|新|sg|singapore|台|tw|taiwan|韩|kr|korea|🇭🇰|🇯🇵|🇸🇬|🇹🇼|🇰🇷"
	infoNodePattern  = "(?i)剩余|到期|重置|过期|流量|官网|订阅|公告|客服|expire|traffic|reset|update"
	// 高倍率节点（下载扣多倍流量）：自动选择时优先避开，没有别的可用节点时仍会退而使用
	expensivePattern = `高倍率|\[(?:[2-9]|\d{2,})x\]`
	// 与 Clash Verge Rev 的默认测速地址一致，方便和它对照
	delayTestURL = "http://cp.cloudflare.com/generate_204"
	// 订阅自动刷新间隔：每周；启动时缓存超过这个时长也会重新拉。想立刻更新用界面的「更新」按钮
	subscriptionInterval = 7 * 24 * 3600
)

// 默认 DNS：公共 DoH（IP 直连，不依赖系统 DNS）
const defaultDNSBlock = `dns:
  enable: true
  ipv6: false
  enhanced-mode: redir-host
  default-nameserver: [223.5.5.5, 119.29.29.29]
  nameserver: ["https://223.5.5.5/dns-query", "https://1.12.12.12/dns-query"]
  proxy-server-nameserver: ["https://223.5.5.5/dns-query", "https://1.12.12.12/dns-query"]
`

type CheckLine struct {
	Label string `json:"label"`
	OK    bool   `json:"ok"`
}

// Core 管理本 App 自带的 mihomo 内核：释放二进制、生成配置、拉起/终止子进程、恢复自检。
type Core struct {
	dir     string // App 数据目录
	port    int
	ctlPort int
	secret  string
	cmd     *exec.Cmd
	logFile *os.File
	mu      sync.Mutex
	exited  bool
}

func newCore(dir string) *Core { return &Core{dir: dir} }

// 内核可执行文件路径。开发时可用环境变量 SWITCH_BOOSTER_CORE 指向已有的 mihomo。
func (c *Core) binaryPath() string {
	if env := os.Getenv("SWITCH_BOOSTER_CORE"); env != "" {
		return env
	}
	name := "mihomo.exe"
	if os.PathSeparator == '/' {
		name = "mihomo"
	}
	return filepath.Join(c.dir, name)
}

// 释放内嵌内核：校验 zip 的 sha256，解压到数据目录（已存在且大小一致则跳过）
func (c *Core) ensureBinary() error {
	sum := sha256.Sum256(mihomoZip)
	if hex.EncodeToString(sum[:]) != strings.TrimSpace(mihomoZipSHA) {
		return fmt.Errorf("内嵌内核校验失败")
	}
	exe := c.binaryPath()
	if info, err := os.Stat(exe); err == nil && info.Size() > 1_000_000 {
		return nil
	}
	if err := os.MkdirAll(c.dir, 0o700); err != nil {
		return err
	}
	if err := extractZipSingle(mihomoZip, "mihomo-windows-amd64.exe", exe); err != nil {
		return fmt.Errorf("释放内核失败: %w", err)
	}
	_ = os.Chmod(exe, 0o755)
	return nil
}

func (c *Core) configPath() string  { return filepath.Join(c.dir, "config.yaml") }
func (c *Core) pidPath() string     { return filepath.Join(c.dir, "mihomo.pid") }
func (c *Core) logPath() string     { return filepath.Join(c.dir, "mihomo.log") }
func (c *Core) subYamlPath() string { return filepath.Join(c.dir, "sub.yaml") }

func (c *Core) client() *mihomo { return newMihomo(c.ctlPort, c.secret) }

// dnsBlockFromSubYaml 从订阅缓存里取出顶格的 dns: 段（机场常用 nameserver-policy 指定专用 DoH，
// 节点域名只有用它才解析得到正确 IP——Clash Verge 导入订阅时就是应用这一段）。
// 去掉 listen:（不在本机开 DNS 服务），确保 enable: true。没有 dns 段返回空串。
func dnsBlockFromSubYaml(path string) string {
	b, err := os.ReadFile(path)
	if err != nil {
		return ""
	}
	var lines []string
	inside := false
	for _, raw := range strings.Split(string(b), "\n") {
		if strings.HasPrefix(raw, "dns:") {
			inside = true
			lines = append(lines, "dns:")
			continue
		}
		if !inside {
			continue
		}
		if raw != "" && !strings.HasPrefix(raw, " ") && !strings.HasPrefix(raw, "\t") && !strings.HasPrefix(raw, "#") {
			break // 下一个顶层键
		}
		t := strings.TrimSpace(raw)
		if strings.HasPrefix(t, "listen:") || strings.HasPrefix(t, "#") {
			continue
		}
		lines = append(lines, raw)
	}
	if len(lines) < 2 {
		return ""
	}
	block := strings.Join(lines, "\n")
	if !strings.Contains(block, "enable:") {
		block += "\n  enable: true"
	} else {
		block = strings.ReplaceAll(block, "enable: false", "enable: true")
	}
	return block
}

// lastProviderError 返回内核日志里最近一次订阅拉取失败的原因（403 / 超时等），给用户看得懂的提示
func (c *Core) lastProviderError() string {
	b, err := os.ReadFile(c.logPath())
	if err != nil {
		return ""
	}
	var hits []string
	for _, l := range strings.Split(string(b), "\n") {
		if strings.Contains(l, "provider") && strings.Contains(l, "error") {
			hits = append(hits, l)
		}
	}
	if len(hits) == 0 {
		return ""
	}
	last := hits[len(hits)-1]
	switch {
	case strings.Contains(last, "403") || strings.Contains(last, "401"):
		return "订阅服务器拒绝了请求（403）：机场可能限制了订阅下载频次，请过几小时再试，或检查订阅链接 / 套餐是否过期"
	case strings.Contains(last, "timeout") || strings.Contains(last, "deadline"):
		return "连接订阅服务器超时：请检查网络，或稍后重试"
	}
	if i := strings.Index(last, "error: "); i >= 0 && i+7 < len(last) {
		return "订阅拉取失败：" + last[i+7:min(len(last), i+120)]
	}
	return ""
}

func min(a, b int) int {
	if a < b {
		return a
	}
	return b
}

// 生成内核配置。只有 config.yaml 是「运行时」的，关闭时会被删除。dnsBlock 为空时用公共 DoH 默认值。
func (c *Core) writeConfig(subscription, iface, dnsBlock string) error {
	ifaceLine := ""
	if iface != "" {
		ifaceLine = fmt.Sprintf("interface-name: %q\n", iface)
	}
	if strings.TrimSpace(dnsBlock) == "" {
		dnsBlock = defaultDNSBlock
	}
	yaml := fmt.Sprintf(`# 由 Switch Booster 自动生成，关闭加速时删除。
# 这个内核只服务局域网里的 Switch：不开 TUN、不设系统代理，电脑自己的流量不经过它。
mixed-port: %d
allow-lan: true
bind-address: "*"
external-controller: 127.0.0.1:%d
secret: %q
mode: rule
log-level: info
ipv6: false
tcp-concurrent: true
find-process-mode: off
%s
%sprofile:
  store-selected: false
  store-fake-ip: false

proxy-providers:
  %s:
    type: http
    url: %q
    path: sub.yaml
    proxy: DIRECT
    interval: %d
    health-check:
      enable: true
      url: %q
      interval: 600

proxy-groups:
  - name: %s
    type: select
    proxies: [%s]
    use: [%s]
  - name: %s
    type: fallback
    proxies: [%s, %s]
    url: %q
    interval: 300
  - name: %s
    type: url-test
    use: [%s]
    filter: %q
    exclude-filter: %q
    url: %q
    interval: 300
    tolerance: 50
  - name: %s
    type: url-test
    use: [%s]
    filter: %q
    exclude-filter: %q
    url: %q
    interval: 300
    tolerance: 50

rules:
  - MATCH,%s
`,
		c.port, c.ctlPort, c.secret, dnsBlock, ifaceLine,
		providerName, subscription, subscriptionInterval, delayTestURL,
		groupName, autoGroupName, providerName,
		autoGroupName, auto1xGroupName, autoAllGroupName, delayTestURL,
		auto1xGroupName, providerName, regionFilter, infoNodePattern+"|"+expensivePattern, delayTestURL,
		autoAllGroupName, providerName, regionFilter, infoNodePattern, delayTestURL,
		groupName)
	_ = os.MkdirAll(c.dir, 0o700)
	return os.WriteFile(c.configPath(), []byte(yaml), 0o600)
}

func portFree(port int) bool {
	l, err := net.Listen("tcp", fmt.Sprintf("127.0.0.1:%d", port))
	if err != nil {
		return false
	}
	_ = l.Close()
	return true
}

func (c *Core) findFreePort(start int) int {
	for p := start; p < start+20; p++ {
		if portFree(p) {
			return p
		}
	}
	return start
}

func randomSecret() string {
	b := make([]byte, 24)
	_, _ = rand.Read(b)
	return hex.EncodeToString(b)
}

func (c *Core) start(subscription, iface, dnsBlock string) error {
	if os.Getenv("SWITCH_BOOSTER_CORE") == "" {
		if err := c.ensureBinary(); err != nil {
			return err
		}
	}
	// 随机选一个空闲端口给内核 API，再配一个随机 secret：只有本 App 能控制内核
	l, err := net.Listen("tcp", "127.0.0.1:0")
	if err != nil {
		return err
	}
	c.ctlPort = l.Addr().(*net.TCPAddr).Port
	_ = l.Close()
	c.secret = randomSecret()
	if err := c.writeConfig(subscription, iface, dnsBlock); err != nil {
		return err
	}
	_ = os.Remove(c.pidPath())
	logFile, err := os.Create(c.logPath())
	if err != nil {
		return err
	}
	c.logFile = logFile

	cmd := exec.Command(c.binaryPath(), "-d", c.dir, "-f", c.configPath())
	cmd.Stdin = nil
	cmd.Stdout = logFile
	cmd.Stderr = logFile
	setupChild(cmd)
	if err := cmd.Start(); err != nil {
		logFile.Close()
		return fmt.Errorf("内核无法启动: %w", err)
	}
	c.cmd = cmd
	c.mu.Lock()
	c.exited = false
	c.mu.Unlock()
	_ = killOnParentExit(cmd)
	_ = os.WriteFile(c.pidPath(), []byte(fmt.Sprint(cmd.Process.Pid)), 0o600)

	go func() {
		_ = cmd.Wait()
		c.mu.Lock()
		c.exited = true
		c.mu.Unlock()
	}()
	return nil
}

func (c *Core) isAlive() bool {
	c.mu.Lock()
	defer c.mu.Unlock()
	return c.cmd != nil && !c.exited
}

func (c *Core) waitReady(timeout time.Duration) bool {
	deadline := time.Now().Add(timeout)
	for time.Now().Before(deadline) {
		if !c.isAlive() {
			return false
		}
		if c.client().alive() {
			return true
		}
		time.Sleep(200 * time.Millisecond)
	}
	return false
}

func (c *Core) waitProvider(timeout time.Duration) bool {
	deadline := time.Now().Add(timeout)
	for time.Now().Before(deadline) {
		if len(c.client().providerInfo()) > 0 {
			return true
		}
		time.Sleep(500 * time.Millisecond)
	}
	return false
}

// 终止内核并清理运行时文件。幂等。
func (c *Core) stop() {
	c.mu.Lock()
	cmd := c.cmd
	c.mu.Unlock()
	if cmd != nil && cmd.Process != nil {
		_ = cmd.Process.Kill()
		deadline := time.Now().Add(3 * time.Second)
		for time.Now().Before(deadline) {
			c.mu.Lock()
			exited := c.exited
			c.mu.Unlock()
			if exited {
				break
			}
			time.Sleep(50 * time.Millisecond)
		}
	}
	if c.logFile != nil {
		_ = c.logFile.Close()
		c.logFile = nil
	}
	_ = os.Remove(c.configPath())
	_ = os.Remove(c.pidPath())
	_ = os.Remove(filepath.Join(c.dir, "cache.db"))
	c.mu.Lock()
	c.cmd = nil
	c.mu.Unlock()
}

// 关闭后的自检：进程退出 / 端口关闭 / 运行时配置删除
func (c *Core) checks() []CheckLine {
	closed := portFree(c.port)
	_, cfgErr := os.Stat(c.configPath())
	return []CheckLine{
		{"内核进程已退出", !c.isAlive()},
		{fmt.Sprintf("监听端口 %d 已关闭", c.port), closed},
		{"运行时配置已删除", cfgErr != nil},
	}
}

func (c *Core) deleteAll() {
	c.stop()
	_ = os.RemoveAll(c.dir)
}
