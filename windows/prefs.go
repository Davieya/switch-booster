package main

import (
	"encoding/json"
	"net"
	"os"
	"path/filepath"
	"sort"
	"strings"
)

// ---- 网络信息（只读）----

func isPrivateIPv4(ip net.IP) bool {
	if ip4 := ip.To4(); ip4 != nil {
		return ip4[0] == 10 ||
			(ip4[0] == 172 && ip4[1] >= 16 && ip4[1] <= 31) ||
			(ip4[0] == 192 && ip4[1] == 168)
	}
	return false
}

var virtualHints = []string{
	"loopback", "vmware", "virtualbox", "vethernet", "wsl", "tailscale", "zerotier",
	"tun", "tap", "utun", "docker", "br-", "bridge", "meta", "mihomo", "clash",
	"hyper-v", "bluetooth", "npcap", "lo",
}

type ifaceCand struct {
	ip    string
	name  string
	score int
}

// Mac/PC 当前用来上网的局域网 IPv4：优先物理网卡（Wi-Fi/以太网），排除虚拟网卡
func primaryIPv4() (ip, iface string) {
	ifaces, _ := net.Interfaces()
	var cands []ifaceCand
	for _, it := range ifaces {
		if it.Flags&net.FlagUp == 0 || it.Flags&net.FlagLoopback != 0 {
			continue
		}
		addrs, _ := it.Addrs()
		for _, a := range addrs {
			ipn, ok := a.(*net.IPNet)
			if !ok {
				continue
			}
			ip4 := ipn.IP.To4()
			if ip4 == nil || ip4.IsLoopback() || ip4.IsLinkLocalUnicast() || !isPrivateIPv4(ip4) {
				continue
			}
			name := strings.ToLower(it.Name)
			score := 0
			for _, v := range virtualHints {
				if strings.Contains(name, v) {
					score -= 10
					break
				}
			}
			for _, k := range []string{"wi-fi", "wifi", "wlan", "ethernet", "以太网", "无线"} {
				if strings.Contains(name, k) {
					score += 2
					break
				}
			}
			if strings.HasPrefix(name, "en") {
				score++
			}
			cands = append(cands, ifaceCand{ip4.String(), it.Name, score})
		}
	}
	if len(cands) == 0 {
		return "", ""
	}
	sort.SliceStable(cands, func(i, j int) bool {
		if cands[i].score != cands[j].score {
			return cands[i].score > cands[j].score
		}
		return cands[i].name < cands[j].name
	})
	return cands[0].ip, cands[0].name
}

// ---- 偏好（只保存在 App 自己的目录）----

type Prefs struct {
	SubscriptionURL string `json:"subscriptionURL"`
	NodeName        string `json:"nodeName"`
	Port            int    `json:"port"`
	LastGuideIP     string `json:"lastGuideIP"`
	LastGuidePort   int    `json:"lastGuidePort"`
	AirportDNS      string `json:"airportDNS"` // 订阅自带的 dns 段（机场专用 DoH 等）
}

const defaultPort = 17897

func loadPrefs(dir string) Prefs {
	var p Prefs
	b, err := os.ReadFile(filepath.Join(dir, "preferences.json"))
	if err == nil && json.Unmarshal(b, &p) == nil {
		if p.Port == 0 {
			p.Port = defaultPort
		}
		return p
	}
	return Prefs{Port: defaultPort}
}

func (p Prefs) save(dir string) {
	_ = os.MkdirAll(dir, 0o700)
	b, _ := json.MarshalIndent(p, "", "  ")
	_ = os.WriteFile(filepath.Join(dir, "preferences.json"), b, 0o600)
}
