package main

// Update button: finds the newest Happy Benji on GitHub, checks it, swaps the .exe and restarts.

import (
	"crypto/sha256"
	"encoding/hex"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net/http"
	"os"
	"os/exec"
	"path/filepath"
	"strconv"
	"strings"
	"time"
)

const releasesAPI = "https://api.github.com/repos/globalstorese/hns-hub/releases?per_page=30"

type UpdateInfo struct {
	Current   string `json:"current"`
	Latest    string `json:"latest"`
	Available bool   `json:"available"`
	exeURL    string
	shaURL    string
}

func verParts(v string) [3]int {
	var out [3]int
	for i, p := range strings.SplitN(strings.TrimPrefix(v, "v"), ".", 3) {
		n, _ := strconv.Atoi(strings.TrimFunc(p, func(r rune) bool { return r < '0' || r > '9' }))
		out[i] = n
	}
	return out
}

func newer(a, b string) bool { // a > b
	x, y := verParts(a), verParts(b)
	for i := 0; i < 3; i++ {
		if x[i] != y[i] {
			return x[i] > y[i]
		}
	}
	return false
}

func ghGet(url string) (*http.Response, error) {
	req, _ := http.NewRequest("GET", url, nil)
	req.Header.Set("User-Agent", "HappyBenji/"+Version)
	req.Header.Set("Accept", "application/vnd.github+json")
	c := &http.Client{Timeout: 120 * time.Second}
	r, err := c.Do(req)
	if err != nil {
		return nil, errors.New("no connection to GitHub")
	}
	if r.StatusCode != 200 {
		r.Body.Close()
		return nil, fmt.Errorf("GitHub said %s", r.Status)
	}
	return r, nil
}

func CheckUpdate() (*UpdateInfo, error) {
	r, err := ghGet(releasesAPI)
	if err != nil {
		return nil, err
	}
	defer r.Body.Close()
	var rels []struct {
		Tag    string `json:"tag_name"`
		Draft  bool   `json:"draft"`
		Assets []struct {
			Name string `json:"name"`
			URL  string `json:"browser_download_url"`
		} `json:"assets"`
	}
	if err := json.NewDecoder(io.LimitReader(r.Body, 4<<20)).Decode(&rels); err != nil {
		return nil, err
	}
	u := &UpdateInfo{Current: Version, Latest: Version}
	for _, rel := range rels {
		if rel.Draft || !strings.HasPrefix(rel.Tag, "happybenji-v") {
			continue
		}
		v := strings.TrimPrefix(rel.Tag, "happybenji-v")
		var exe, sha string
		for _, a := range rel.Assets {
			if a.Name == "happybenji.exe" {
				exe = a.URL
			}
			if a.Name == "happybenji.exe.sha256" {
				sha = a.URL
			}
		}
		if exe != "" && sha != "" && newer(v, u.Latest) {
			u.Latest, u.exeURL, u.shaURL = v, exe, sha
		}
	}
	u.Available = newer(u.Latest, Version)
	return u, nil
}

func download(url string, max int64) ([]byte, error) {
	r, err := ghGet(url)
	if err != nil {
		return nil, err
	}
	defer r.Body.Close()
	return io.ReadAll(io.LimitReader(r.Body, max))
}

// InstallUpdate swaps the running .exe for the new one and starts it.
func InstallUpdate() error {
	u, err := CheckUpdate()
	if err != nil {
		return err
	}
	if !u.Available {
		return errors.New("you already have the newest version")
	}
	shaTxt, err := download(u.shaURL, 4096)
	if err != nil {
		return err
	}
	want := strings.ToLower(strings.Fields(string(shaTxt) + " x")[0])
	bin, err := download(u.exeURL, 200<<20)
	if err != nil {
		return err
	}
	sum := sha256.Sum256(bin)
	if hex.EncodeToString(sum[:]) != want || len(want) != 64 {
		return errors.New("the download was damaged, try again")
	}
	if len(bin) < 2 || bin[0] != 'M' || bin[1] != 'Z' {
		return errors.New("the download is not a Windows program")
	}
	exe, err := os.Executable()
	if err != nil {
		return err
	}
	dir := filepath.Dir(exe)
	newPath := filepath.Join(dir, "happybenji.new.exe")
	oldPath := filepath.Join(dir, "happybenji.old.exe")
	if err := os.WriteFile(newPath, bin, 0o755); err != nil {
		return err
	}
	os.Remove(oldPath)
	if err := os.Rename(exe, oldPath); err != nil {
		os.Remove(newPath)
		return err
	}
	if err := os.Rename(newPath, exe); err != nil {
		os.Rename(oldPath, exe)
		return err
	}
	go func() {
		time.Sleep(600 * time.Millisecond)
		c := exec.Command(exe)
		c.Dir = dir
		if c.Start() == nil {
			os.Exit(0)
		}
	}()
	return nil
}

func cleanupOldExe() {
	exe, err := os.Executable()
	if err != nil {
		return
	}
	old := filepath.Join(filepath.Dir(exe), "happybenji.old.exe")
	for i := 0; i < 10 && fileExists(old); i++ {
		if os.Remove(old) == nil {
			return
		}
		time.Sleep(time.Second)
	}
}
