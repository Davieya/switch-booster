//go:build windows

package main

import (
	_ "embed"

	"fyne.io/systray"
)

//go:embed ui/icon.ico
var iconICO []byte

// 系统托盘 + 本地页面。关掉浏览器标签页不会停止加速；托盘右键「退出」才会。
func runGUI() {
	a := newApp()
	a.init()
	systray.Run(func() {
		systray.SetIcon(iconICO)
		systray.SetTooltip("Switch Booster")
		mOpen := systray.AddMenuItem("打开面板", "在浏览器里打开控制页面")
		systray.AddSeparator()
		mQuit := systray.AddMenuItem("退出", "停止加速并退出")
		a.onQuit = systray.Quit
		go func() {
			for {
				select {
				case <-mOpen.ClickedCh:
					a.openUI()
				case <-mQuit.ClickedCh:
					a.quit()
				}
			}
		}()
		runServer(a, true)
	}, func() {
		a.shutdown()
	})
}
