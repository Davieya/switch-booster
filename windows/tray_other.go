//go:build !windows

package main

// 非 Windows 没有 GUI：等同 --headless
func runGUI() {
	a := newApp()
	a.init()
	runServer(a, false)
	select {}
}
