package main

import (
	"fmt"
	"os"
	"strings"
	"time"
)

// `SwitchBooster --selftest [订阅地址]`：不开界面，跑一遍
// 生成配置 → 启动内核 → API 就绪 → 拉订阅 → 延迟测试 → 停止 → 恢复自检。
// 不带参数用无效订阅验证失败路径；带参数验证成功路径。
func nodeNames(infos []ProxyInfo) []string {
	var out []string
	for _, p := range infos {
		out = append(out, p.Name)
	}
	return out
}

func selfTest(subscription string) int {
	if subscription == "" {
		subscription = "https://invalid.example.invalid/sub"
	}
	expectNodes := subscription != "https://invalid.example.invalid/sub"
	pass := true
	step := func(ok bool, text string) {
		fmt.Printf("   %s %s\n", map[bool]string{true: "✓", false: "✗"}[ok], text)
		pass = pass && ok
	}

	dir := appDir()
	core := newCore(dir)
	fmt.Println("[1/5] 内核二进制")
	if env := os.Getenv("SWITCH_BOOSTER_CORE"); env == "" {
		if err := core.ensureBinary(); err != nil {
			fmt.Println("   ✗", err)
			return 1
		}
	}
	step(true, core.binaryPath())

	fmt.Println("[2/5] 生成配置并启动内核")
	core.port = core.findFreePort(defaultPort)
	if err := core.start(subscription, "", ""); err != nil {
		fmt.Println("   ✗", err)
		return 1
	}
	step(core.isAlive(), fmt.Sprintf("已启动，端口 %d", core.port))

	fmt.Println("[3/5] 等待内核 API")
	ready := core.waitReady(10 * time.Second)
	step(ready, fmt.Sprintf("/version → %s", core.client().version()))
	if !ready {
		core.stop()
		return 1
	}

	// 订阅自带 dns 段时，像 App.start 一样应用它并重启内核
	if expectNodes {
		if block := dnsBlockFromSubYaml(core.subYamlPath()); block != "" {
			step(true, fmt.Sprintf("订阅自带 dns 段（%d 行），应用后重启内核", strings.Count(block, "\n")+1))
			core.stop()
			if err := core.start(subscription, "", block); err != nil {
				fmt.Println("   ✗", err)
				return 1
			}
			step(core.waitReady(10*time.Second), "重启后就绪")
		}
	}
	fmt.Printf("[4/5] 拉取订阅（%s）\n", map[bool]string{true: "应成功", false: "无效链接，应失败"}[expectNodes])
	loaded := core.waitProvider(12 * time.Second)
	nodes := filterRealNodes(core.client().providerInfo())
	step(loaded == expectNodes, fmt.Sprintf("节点数 = %d", len(nodes)))
	if expectNodes {
		if auto := core.client().group(autoGroupName); auto != nil {
			step(len(auto.All) > 0, fmt.Sprintf("Auto 组过滤后 = %v", auto.All))
		}
		names := nodeNames(filterRealNodes(core.client().providerInfo()))
		before := core.client().providerUpdatedAt(providerName)
		core.client().updateProvider(providerName)
		time.Sleep(time.Second)
		after := core.client().providerUpdatedAt(providerName)
		step(before != "" && after != "" && before != after, fmt.Sprintf("手动更新订阅：%s → %s", relativeTime(before), relativeTime(after)))
		states := measureDelays(core.client(), names, nil)
		for _, n := range names {
			d := states[n]
			text := "无记录"
			if d.Ms > 0 {
				text = fmt.Sprintf("%d ms", d.Ms)
			} else if d.Timeout {
				text = "超时"
			}
			step(d.tested(), fmt.Sprintf("  %s → %s", n, text))
		}
	}

	fmt.Println("[5/5] 停止并自检")
	core.stop()
	for _, c := range core.checks() {
		step(c.OK, c.Label)
	}
	_ = os.RemoveAll(dir)
	fmt.Println(map[bool]string{true: "SELFTEST PASSED", false: "SELFTEST FAILED"}[pass])
	if pass {
		return 0
	}
	return 1
}
