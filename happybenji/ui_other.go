//go:build !(windows && webview)

package main

import (
	"fmt"
	"os"
	"os/exec"
	"runtime"
)

// Without the built-in window (dev builds): open the default browser and keep serving.
func runUI(url, dataDir string) {
	fmt.Println("Happy Benji running at", url)
	if os.Getenv("HAPPYBENJI_NOBROWSER") == "" {
		openURL(url)
	}
	select {}
}

func openURL(u string) {
	switch runtime.GOOS {
	case "windows":
		exec.Command("rundll32", "url.dll,FileProtocolHandler", u).Start()
	case "darwin":
		exec.Command("open", u).Start()
	default:
		exec.Command("xdg-open", u).Start()
	}
}

func openPath(p string) {
	if runtime.GOOS == "windows" {
		exec.Command("explorer", p).Start()
	}
}

func fatal(msg string) {
	fmt.Fprintln(os.Stderr, msg)
	os.Exit(1)
}
