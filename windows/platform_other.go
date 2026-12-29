//go:build !windows

package main

import (
	"os"
	"os/exec"
	"path/filepath"
)

// 非 Windows（开发/自测用）：数据目录可用 SWITCH_BOOSTER_HOME 指定
func appDir() string {
	if env := os.Getenv("SWITCH_BOOSTER_HOME"); env != "" {
		return env
	}
	home, _ := os.UserHomeDir()
	return filepath.Join(home, "Library", "Application Support", "SwitchBooster-Dev")
}

func setupChild(cmd *exec.Cmd) {}

func killOnParentExit(cmd *exec.Cmd) error { return nil }

func openBrowser(url string) { _ = exec.Command("open", url).Start() }

func acquireSingleInstance() bool { return true }
