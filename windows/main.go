package main

import (
	"fmt"
	"os"
	"time"
)

func main() {
	if len(os.Args) > 1 && os.Args[1] == "--selftest" {
		sub := ""
		if len(os.Args) > 2 {
			sub = os.Args[2]
		}
		os.Exit(selfTest(sub))
	}
	if len(os.Args) > 1 && os.Args[1] == "--headless" {
		// 开发用：不开托盘，只起本地页面并打印地址
		a := newApp()
		a.init()
		runServer(a, false)
		select {}
	}
	if !acquireSingleInstance() {
		// 已有实例：打开它的面板然后退出
		if b, err := os.ReadFile(appDir() + string(os.PathSeparator) + "ui.txt"); err == nil {
			var port int
			var token string
			if _, err := fmt.Sscanf(string(b), "%d %s", &port, &token); err == nil {
				openBrowser(fmt.Sprintf("http://127.0.0.1:%d/#k=%s", port, token))
			}
		}
		return
	}
	runGUI()
}

// 起本地页面；openBrowser=true 时在默认浏览器里打开
func runServer(a *App, open bool) {
	url, err := a.startServer()
	if err != nil {
		fmt.Println("本地页面启动失败:", err)
		a.quit()
		return
	}
	fmt.Println("面板地址:", url)
	if open {
		a.openUI()
	}
	go a.run()
	_ = time.Second
}
