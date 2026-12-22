//go:build windows

package main

import (
	"os/exec"
	"regexp"
	"strings"
	"syscall"
)

func hidden(name string, args ...string) *exec.Cmd {
	c := exec.Command(name, args...)
	c.SysProcAttr = &syscall.SysProcAttr{HideWindow: true, CreationFlags: 0x08000000}
	return c
}

var guidRe = regexp.MustCompile(`[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}`)

func activePowerPlan() string {
	out, err := hidden("powercfg", "/getactivescheme").Output()
	if err != nil {
		return ""
	}
	return guidRe.FindString(string(out))
}

// High performance plan; returns false if this PC has none (many laptops).
func setHighPerformance() bool {
	return hidden("powercfg", "/setactive", "8c5e7fda-e8bf-4a96-9a85-a6e23a8c635c").Run() == nil
}

func setPowerPlan(guid string) error { return hidden("powercfg", "/setactive", guid).Run() }

func gameRunning() bool {
	out, err := hidden("tasklist", "/FI", "IMAGENAME eq hl.exe", "/NH").Output()
	return err == nil && strings.Contains(strings.ToLower(string(out)), "hl.exe")
}

const layersKey = `HKCU\Software\Microsoft\Windows NT\CurrentVersion\AppCompatFlags\Layers`
const fsoFlag = "~ DISABLEDXMAXIMIZEDWINDOWEDMODE"

func setFullscreenOptimizationsOff(exe string, off bool) error {
	if off {
		return hidden("reg", "add", layersKey, "/v", exe, "/t", "REG_SZ", "/d", fsoFlag, "/f").Run()
	}
	out, _ := hidden("reg", "query", layersKey, "/v", exe).Output()
	if !strings.Contains(string(out), "DISABLEDXMAXIMIZEDWINDOWEDMODE") {
		return nil
	}
	return hidden("reg", "delete", layersKey, "/v", exe, "/f").Run()
}
