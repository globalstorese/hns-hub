//go:build windows && webview

package main

import (
	"os"
	"os/exec"
	"path/filepath"
	"syscall"
	"unsafe"

	webview2 "github.com/jchv/go-webview2"
)

func runUI(url, dataDir string) {
	w := webview2.NewWithOptions(webview2.WebViewOptions{
		Debug:     false,
		AutoFocus: true,
		DataPath:  filepath.Join(dataDir, "webview"),
		WindowOptions: webview2.WindowOptions{
			Title:  "Happy Benji",
			Width:  1320,
			Height: 840,
			IconId: 1,
			Center: true,
		},
	})
	if w == nil {
		fatal("Happy Benji needs Microsoft Edge WebView2. Install it from microsoft.com/edge/webview2 and start Happy Benji again.")
		return
	}
	defer w.Destroy()
	w.SetSize(1100, 700, webview2.HintMin)
	w.Navigate(url)
	w.Run()
	os.Exit(0)
}

func openPath(p string) { exec.Command("explorer", p).Start() }

func fatal(msg string) {
	u32 := syscall.NewLazyDLL("user32.dll")
	t, _ := syscall.UTF16PtrFromString("Happy Benji")
	m, _ := syscall.UTF16PtrFromString(msg)
	u32.NewProc("MessageBoxW").Call(0, uintptr(unsafe.Pointer(m)), uintptr(unsafe.Pointer(t)), 0x10)
	os.Exit(1)
}
