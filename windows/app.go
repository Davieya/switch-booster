package main

import (
	"net"
	"net/url"
	"os"
	"path/filepath"
	"regexp"
	"strconv"
	"strings"
	"sync"
	"time"
)

const version = "2.1.0"

type Phase string

const (
	PhaseNeedsSub Phase = "needsSubscription"
	PhaseIdle     Phase = "idle"
	PhaseStarting Phase = "starting"
	PhaseRunning  Phase = "running"
	PhaseStopping Phase = "stopping"
)

// 节点延迟：Ms>0 有效；Timeout 表示测过但不通
type DelayState struct {
	Ms      int  `json:"ms"`
	Timeout bool `json:"timeout"`
}

func (d DelayState) tested() bool { return d.Ms > 0 || d.Timeout }

type Profile struct {
	Name string `json:"name"`
	URL  string `json:"url"`
}

// 给前端的完整快照
type State struct {
	Phase              Phase                 `json:"phase"`
	Message            string                `json:"message"`
	HasSubscription    bool                  `json:"hasSubscription"`
	SubscriptionHost   string                `json:"subscriptionHost"`
	MacIP              string                `json:"macIP"`
	Port               int                   `json:"port"`
	SwitchIP           string                `json:"switchIP"`
	Connections        int                   `json:"connections"`
	RateMBs            float64               `json:"rateMBs"`
	RateMbps           float64               `json:"rateMbps"`
	TotalMB            float64               `json:"totalMB"`
	PeakRate           float64               `json:"peakRate"`
	NodeNames          []string              `json:"nodeNames"`
	CurrentNode        string                `json:"currentNode"`
	AutoNode           string                `json:"autoNode"`
	Delays             map[string]DelayState `json:"delays"`
	Testing            bool                  `json:"testing"`
	ExitIP             string                `json:"exitIP"`
	RestoreLines       []CheckLine           `json:"restoreLines"`
	RestorePassed      bool                  `json:"restorePassed"`
	ErrorText          string                `json:"errorText"`
	AddressUnchanged   bool                  `json:"addressUnchanged"`
	NintendoTraffic    bool                  `json:"nintendoTraffic"`
	ShowTroubleshoot   bool                  `json:"showTroubleshoot"`
	SubscriptionInfo   []string              `json:"subscriptionInfo"`
	ClashVergeProfiles []Profile             `json:"clashVergeProfiles"`
	Version            string                `json:"version"`
}

var infoNodeRe = regexp.MustCompile(infoNodePattern)

func isInfoNode(name string) bool { return infoNodeRe.MatchString(name) }

// App：状态机 + 加速编排，和 macOS 版的 Booster 一一对应。
type App struct {
	mu    sync.Mutex
	state State

	dir   string
	prefs Prefs
	core  *Core

	// 监控采样（只在 monitor goroutine 里访问）
	prev          map[string]int64
	total         int64
	tick          int
	knownSwitchIP string
	guideIP       string
	runningSince  time.Time

	token  string
	uiPort int
	onQuit func()
}

func newApp() *App {
	dir := appDir()
	_ = os.MkdirAll(dir, 0o700)
	a := &App{
		dir:   dir,
		prefs: loadPrefs(dir),
		core:  newCore(dir),
	}
	a.state.NodeNames = []string{}
	a.state.Delays = map[string]DelayState{}
	a.state.RestoreLines = []CheckLine{}
	a.state.SubscriptionInfo = []string{}
	a.state.ClashVergeProfiles = []Profile{}
	a.state.ExitIP = "-"
	a.state.SwitchIP = "未检测到"
	a.state.CurrentNode = autoGroupName
	a.state.Version = version
	return a
}

func (a *App) init() {
	a.mu.Lock()
	defer a.mu.Unlock()
	ip, _ := primaryIPv4()
	a.state.MacIP = ip
	a.state.Port = a.prefs.Port
	a.state.ClashVergeProfiles = clashVergeProfiles()
	a.state.HasSubscription = a.prefs.SubscriptionURL != ""
	a.state.SubscriptionHost = hostOf(a.prefs.SubscriptionURL)
	if !a.state.HasSubscription {
		a.state.Phase = PhaseNeedsSub
		a.state.Message = "首次使用：粘贴你的机场订阅链接（和 Clash Verge 里用的是同一个）"
		return
	}
	a.state.Phase = PhaseIdle
	a.state.Message = "准备就绪"
	if a.prefs.LastGuideIP != "" && (ip != a.prefs.LastGuideIP || a.prefs.Port != a.prefs.LastGuidePort) {
		portText := ""
		if a.prefs.Port != a.prefs.LastGuidePort {
			portText = "，端口改为 " + itoa(a.prefs.Port)
		}
		a.state.Message = "注意：电脑的 IP 已从 " + a.prefs.LastGuideIP + " 变为 " + ip + portText +
			"。开启后请把 Switch 上的代理地址改为 " + ip + ":" + itoa(a.prefs.Port)
	}
}

func hostOf(raw string) string {
	u, err := url.Parse(raw)
	if err != nil {
		return ""
	}
	return u.Host
}

func itoa(i int) string { return strconv.Itoa(i) }

// 启动监控循环
func (a *App) run() {
	t := time.NewTicker(2 * time.Second)
	for range t.C {
		if a.phase() == PhaseRunning {
			a.refresh()
		}
	}
}

func (a *App) phase() Phase {
	a.mu.Lock()
	defer a.mu.Unlock()
	return a.state.Phase
}

func (a *App) snapshot() State {
	a.mu.Lock()
	defer a.mu.Unlock()
	s := a.state
	s.NodeNames = append([]string(nil), a.state.NodeNames...)
	s.RestoreLines = append([]CheckLine(nil), a.state.RestoreLines...)
	s.SubscriptionInfo = append([]string(nil), a.state.SubscriptionInfo...)
	s.ClashVergeProfiles = append([]Profile(nil), a.state.ClashVergeProfiles...)
	d := map[string]DelayState{}
	for k, v := range a.state.Delays {
		d[k] = v
	}
	s.Delays = d
	return s
}

func (a *App) set(fn func(s *State)) {
	a.mu.Lock()
	fn(&a.state)
	a.mu.Unlock()
}

// ---- 订阅 ----

func (a *App) saveSubscription(raw string) {
	raw = strings.TrimSpace(raw)
	if !strings.HasPrefix(raw, "http://") && !strings.HasPrefix(raw, "https://") {
		a.set(func(s *State) { s.Message = "链接需要以 http:// 或 https:// 开头" })
		return
	}
	a.prefs.SubscriptionURL = raw
	a.prefs.NodeName = ""
	a.prefs.save(a.dir)
	a.set(func(s *State) {
		s.HasSubscription = true
		s.SubscriptionHost = hostOf(raw)
		s.Phase = PhaseIdle
		s.ErrorText = ""
		s.Message = "订阅已保存。点击「开启加速」时会自动验证"
	})
}

func (a *App) editSubscription() {
	if a.phase() != PhaseIdle {
		return
	}
	a.set(func(s *State) {
		s.Phase = PhaseNeedsSub
		s.ErrorText = ""
		s.Message = "粘贴新的订阅链接，或点「返回」取消"
	})
}

func (a *App) cancelEditSubscription() {
	if a.phase() != PhaseNeedsSub || a.prefs.SubscriptionURL == "" {
		return
	}
	a.set(func(s *State) { s.Phase = PhaseIdle; s.ErrorText = ""; s.Message = "准备就绪" })
}

func (a *App) clearData() {
	if p := a.phase(); p == PhaseStarting || p == PhaseStopping || p == PhaseRunning {
		return
	}
	a.core.deleteAll()
	a.prefs = Prefs{Port: defaultPort}
	a.set(func(s *State) {
		s.Phase = PhaseNeedsSub
		s.HasSubscription = false
		s.SubscriptionHost = ""
		s.ErrorText = ""
		s.RestoreLines = []CheckLine{}
		s.NodeNames = []string{}
		s.Delays = map[string]DelayState{}
		s.SubscriptionInfo = []string{}
		s.Message = "已清除本 App 的全部数据"
	})
}

// ---- 开启 / 关闭 ----

func (a *App) start() {
	if a.phase() != PhaseIdle || a.prefs.SubscriptionURL == "" {
		return
	}
	ip, _ := primaryIPv4()
	a.set(func(s *State) {
		s.Phase = PhaseStarting
		s.ErrorText = ""
		s.MacIP = ip
		s.Message = "正在启动加速内核…"
	})
	sub := a.prefs.SubscriptionURL
	node := a.prefs.NodeName
	prefPort := a.prefs.Port
	go func() {
		port := a.core.findFreePort(prefPort)
		a.core.port = port
		if err := a.core.start(sub, ""); err != nil {
			a.core.stop()
			a.fail(err.Error())
			return
		}
		if port != prefPort {
			a.prefs.Port = port
			a.prefs.save(a.dir)
			a.set(func(s *State) {
				s.Port = port
				s.Message = "端口 " + itoa(prefPort) + " 被其他程序占用，已改用 " + itoa(port)
			})
		}
		if !a.core.waitReady(10 * time.Second) {
			a.core.stop()
			a.fail("内核启动超时，请重试")
			return
		}
		a.set(func(s *State) { s.Message = "正在拉取订阅节点…" })
		if !a.core.waitProvider(15 * time.Second) {
			a.core.stop()
			a.fail("订阅里没有拉到任何节点：请检查订阅链接是否正确、机场是否可访问")
			return
		}
		if node != "" && node != autoGroupName {
			a.core.client().selectNode(groupName, node)
		}
		a.prev = map[string]int64{}
		a.total = 0
		a.tick = 0
		a.knownSwitchIP = ""
		a.guideIP = ip
		a.runningSince = time.Now()
		a.set(func(s *State) {
			first := a.prefs.LastGuideIP == ""
			s.AddressUnchanged = !first && a.prefs.LastGuideIP == ip && a.prefs.LastGuidePort == port
			a.prefs.LastGuideIP = ip
			a.prefs.LastGuidePort = port
			a.prefs.save(a.dir)
			s.TotalMB = 0
			s.PeakRate = 0
			s.SwitchIP = "未检测到"
			s.ExitIP = "-"
			s.NintendoTraffic = false
			s.ShowTroubleshoot = false
			s.RestoreLines = []CheckLine{}
			s.Phase = PhaseRunning
			if s.AddressUnchanged {
				s.Message = "加速已开启。代理地址和上次一样（" + ip + ":" + itoa(port) + "），Switch 上不用改"
			} else {
				s.Message = "加速已开启。请在 Switch 上把代理设为 " + ip + ":" + itoa(port)
			}
		})
		go a.testDelays()
		a.refresh()
	}()
}

func (a *App) stop() {
	if a.phase() != PhaseRunning {
		return
	}
	a.set(func(s *State) { s.Phase = PhaseStopping; s.Message = "正在关闭并恢复…" })
	go func() {
		a.core.stop()
		checks := a.core.checks()
		passed := true
		for _, c := range checks {
			passed = passed && c.OK
		}
		a.set(func(s *State) {
			s.RestoreLines = checks
			s.RestorePassed = passed
			s.Phase = PhaseIdle
			if passed {
				s.Message = "已关闭。电脑已恢复到开启前的状态"
			} else {
				s.Message = "已关闭，但有一项自检未通过，请查看下方"
			}
			s.RateMBs = 0
			s.RateMbps = 0
			s.SwitchIP = "未检测到"
			s.Connections = 0
			s.NodeNames = []string{}
			s.CurrentNode = autoGroupName
			s.Delays = map[string]DelayState{}
			s.NintendoTraffic = false
			s.ShowTroubleshoot = false
			s.SubscriptionInfo = []string{}
			s.PeakRate = 0
		})
	}()
}

func (a *App) fail(text string) {
	a.set(func(s *State) { s.Phase = PhaseIdle; s.ErrorText = text; s.Message = text })
}

func (a *App) quit() {
	if a.phase() == PhaseRunning || a.phase() == PhaseStarting || a.core.isAlive() {
		a.core.stop()
	}
	if a.onQuit != nil {
		a.onQuit()
	}
}

func (a *App) shutdown() { a.quit() }

// ---- 节点 ----

func (a *App) selectNode(name string) {
	a.set(func(s *State) { s.CurrentNode = name })
	if a.phase() != PhaseRunning {
		return
	}
	a.prefs.NodeName = name
	a.prefs.save(a.dir)
	a.core.client().selectNode(groupName, name)
	a.set(func(s *State) {
		if name == autoGroupName {
			s.Message = "节点：自动选择（港/日/新/台/韩里延迟最低）"
		} else {
			s.Message = "节点：" + name
		}
	})
}

// 对订阅里全部节点做一轮延迟测试：触发内核健康检查，等每个节点的 history 时间戳刷新
func (a *App) testDelays() {
	if a.snapshot().Testing {
		return
	}
	a.set(func(s *State) { s.Testing = true; s.Message = "正在测试节点延迟…" })
	go func() {
		c := a.core.client()
		before := map[string]string{}
		for _, p := range c.providerInfo() {
			if len(p.History) > 0 {
				before[p.Name] = p.History[len(p.History)-1].Time
			}
		}
		c.healthCheck()
		var infos []ProxyInfo
		deadline := time.Now().Add(15 * time.Second)
		for time.Now().Before(deadline) {
			time.Sleep(time.Second)
			infos = filterRealNodes(c.providerInfo())
			fresh := len(infos) > 0
			for _, p := range infos {
				t := ""
				if len(p.History) > 0 {
					t = p.History[len(p.History)-1].Time
				}
				if t == before[p.Name] {
					fresh = false
				}
			}
			if fresh {
				break
			}
		}
		result := delayStates(infos)
		ok, best := 0, 0
		for _, d := range result {
			if d.Ms > 0 {
				ok++
				if best == 0 || d.Ms < best {
					best = d.Ms
				}
			}
		}
		a.set(func(s *State) {
			for k, v := range result {
				s.Delays[k] = v
			}
			s.Testing = false
			if ok == 0 {
				s.Message = "测速完成：" + itoa(len(infos)) + " 个节点全部超时"
			} else {
				s.Message = "测速完成：" + itoa(ok) + "/" + itoa(len(infos)) + " 个节点可用，最低 " + itoa(best) + " ms"
			}
		})
	}()
}

func filterRealNodes(infos []ProxyInfo) []ProxyInfo {
	var out []ProxyInfo
	for _, p := range infos {
		if !isInfoNode(p.Name) {
			out = append(out, p)
		}
	}
	return out
}

func delayStates(infos []ProxyInfo) map[string]DelayState {
	m := map[string]DelayState{}
	for _, p := range infos {
		if len(p.History) == 0 {
			continue
		}
		d := p.History[len(p.History)-1].Delay
		if d > 0 {
			m[p.Name] = DelayState{Ms: d}
		} else {
			m[p.Name] = DelayState{Timeout: true}
		}
	}
	return m
}

// ---- 监控 ----

func (a *App) refresh() {
	c := a.core.client()
	conns := c.connections()
	primary, _ := primaryIPv4()

	var lanIPs []string
	seen := map[string]bool{}
	for _, cn := range conns {
		ip := cn.Metadata.SourceIP
		if ip == primary || ip == a.guideIP || !isLanIP(ip) || seen[ip] {
			continue
		}
		seen[ip] = true
		lanIPs = append(lanIPs, ip)
	}
	if a.knownSwitchIP == "" && len(lanIPs) > 0 {
		sortStrings(lanIPs)
		a.knownSwitchIP = lanIPs[0]
	}
	var switchConns []Conn
	nintendo := false
	for _, cn := range conns {
		if cn.Metadata.SourceIP == a.knownSwitchIP {
			switchConns = append(switchConns, cn)
			if strings.Contains(strings.ToLower(cn.Metadata.Host), "nintendo") {
				nintendo = true
			}
		}
	}
	current := map[string]int64{}
	for _, cn := range switchConns {
		current[cn.ID] = cn.Download
	}
	var delta int64
	if a.tick > 0 {
		for id, v := range current {
			if prev, ok := a.prev[id]; ok && v > prev {
				delta += v - prev
			}
		}
	}
	a.prev = current
	a.tick++
	if delta > 0 {
		a.total += delta
	}
	bps := float64(delta) / 2

	group := c.group(groupName)
	var names []string
	now, autoNow := "", ""
	if group != nil {
		now = group.Now
		for _, n := range group.All {
			if n == autoGroupName || !isInfoNode(n) {
				names = append(names, n)
			}
		}
	}
	if g := c.group(autoGroupName); g != nil && g.Now != "COMPATIBLE" {
		autoNow = g.Now
	}
	providerInfos := c.providerInfo()
	history := delayStates(providerInfos)
	var infoNodes []string
	for _, p := range providerInfos {
		if isInfoNode(p.Name) {
			infoNodes = append(infoNodes, p.Name)
		}
	}

	exit := ""
	if a.tick%15 == 0 {
		exit = c.exitIP(a.core.port)
	}

	totalMB := float64(a.total) / 1048576
	rate := bps / 1048576
	a.set(func(s *State) {
		if primary != "" {
			if a.guideIP != "" && a.guideIP != primary && s.Phase == PhaseRunning {
				s.Message = "注意：电脑的 IP 已变为 " + primary + "，请在 Switch 上更新代理地址"
			}
			s.MacIP = primary
		}
		if a.knownSwitchIP != "" {
			s.SwitchIP = a.knownSwitchIP
		} else {
			s.SwitchIP = "未检测到"
		}
		s.Connections = len(switchConns)
		s.RateMBs = rate
		if rate > s.PeakRate*0.97 {
			s.PeakRate = rate
		} else {
			s.PeakRate = s.PeakRate * 0.97
		}
		s.RateMbps = bps * 8 / 1_000_000
		s.TotalMB = totalMB
		if len(names) > 0 {
			s.NodeNames = names
		}
		if now != "" {
			s.CurrentNode = now
		}
		s.AutoNode = autoNow
		for k, v := range history {
			if _, ok := s.Delays[k]; !ok {
				s.Delays[k] = v
			}
		}
		s.NintendoTraffic = nintendo
		s.SubscriptionInfo = infoNodes
		s.ShowTroubleshoot = s.Phase == PhaseRunning && a.knownSwitchIP == "" && time.Since(a.runningSince) > 20*time.Second
		if exit != "" {
			s.ExitIP = exit
		}
	})
}

func isLanIP(s string) bool {
	ip := net.ParseIP(s)
	return ip != nil && isPrivateIPv4(ip)
}

func sortStrings(ss []string) {
	for i := 1; i < len(ss); i++ {
		for j := i; j > 0 && ss[j] < ss[j-1]; j-- {
			ss[j], ss[j-1] = ss[j-1], ss[j]
		}
	}
}

// ---- 只读导入 Clash Verge Rev 的订阅 ----

func clashVergeProfiles() []Profile {
	appdata := os.Getenv("APPDATA")
	if appdata == "" {
		return nil
	}
	path := filepath.Join(appdata, "io.github.clash-verge-rev.clash-verge-rev", "profiles.yaml")
	b, err := os.ReadFile(path)
	if err != nil {
		return nil
	}
	var out []Profile
	typ, name, u := "", "", ""
	flush := func() {
		if typ == "remote" && strings.HasPrefix(u, "http") {
			dup := false
			for _, p := range out {
				dup = dup || p.URL == u
			}
			if !dup {
				if name == "" {
					name = u
				}
				out = append(out, Profile{name, u})
			}
		}
		typ, name, u = "", "", ""
	}
	val := func(line, key string) string {
		s := strings.TrimSpace(strings.TrimPrefix(line, key+":"))
		return strings.Trim(s, "\"'")
	}
	for _, raw := range strings.Split(string(b), "\n") {
		line := strings.TrimSpace(raw)
		switch {
		case strings.HasPrefix(line, "- uid:"):
			flush()
		case strings.HasPrefix(line, "type:"):
			typ = val(line, "type")
		case strings.HasPrefix(line, "name:"):
			name = val(line, "name")
		case strings.HasPrefix(line, "url:"):
			u = val(line, "url")
		}
	}
	flush()
	return out
}
