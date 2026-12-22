package main

import (
	"fmt"
	"image"
	"net/http"
	"os"
	"path/filepath"
	"sort"
	"strings"
	"time"
)

const ovMark = "(Happy Benji layout)"

type RadarMap struct {
	Map    string `json:"map"`
	Status string `json:"status"` // ours | valve | none | failed
	Note   string `json:"note,omitempty"`
}

func (a *App) mapFiles() map[string]string {
	out := map[string]string{}
	for _, d := range []string{"cstrike_downloads/maps", "cstrike/maps"} { // cstrike wins if both
		ents, _ := os.ReadDir(filepath.Join(a.HL, d))
		for _, e := range ents {
			n := e.Name()
			if !e.IsDir() && strings.HasSuffix(strings.ToLower(n), ".bsp") && mapRe.MatchString(n) {
				out[strings.TrimSuffix(n, n[len(n)-4:])] = filepath.Join(a.HL, d, n)
			}
		}
	}
	return out
}

func isOurs(txt string) bool {
	b, err := os.ReadFile(txt)
	return err == nil && strings.Contains(string(b), ovMark)
}

// a Valve overview shipped with the game: keep it
func (a *App) valveOverview(m string) bool {
	p := filepath.Join(a.HL, "cstrike", "overviews", m+".txt")
	return fileExists(p) && !isOurs(p)
}

func (a *App) ovThumb(m string) string { return filepath.Join(a.Data, "radar", m+".png") }

func (a *App) radarOne(m, bsp string, force bool) RadarMap {
	if a.valveOverview(m) {
		return RadarMap{m, "valve", ""}
	}
	st, err := os.Stat(bsp)
	if err != nil {
		return RadarMap{m, "failed", err.Error()}
	}
	sig := fmt.Sprintf("%d-%d-%s", st.Size(), st.ModTime().Unix(), a.Settings.RadarStyle)
	a.mu.Lock()
	done := a.Store.Radar[m] == sig
	a.mu.Unlock()
	csTxt := filepath.Join(a.HL, "cstrike", "overviews", m+".txt")
	if done && !force && isOurs(csTxt) && fileExists(a.ovThumb(m)) {
		return RadarMap{m, "ours", ""}
	}
	img, info, err := RenderOverview(bsp, a.Settings.RadarStyle != "clean", a.HL)
	if err != nil {
		return RadarMap{m, "failed", err.Error()}
	}
	txt := overviewTxt(info)
	for _, dir := range []string{filepath.Join(a.HL, "cstrike", "overviews"), filepath.Join(a.HL, "cstrike_downloads", "overviews")} {
		if strings.Contains(dir, "cstrike_downloads") && !fileExists(filepath.Join(dir, m+".txt")) && !fileExists(filepath.Join(dir, m+".tga")) {
			continue // only replace a server's overview where one was downloaded
		}
		os.MkdirAll(dir, 0o755)
		// keep the server's own files once, so "put back" works
		for _, ext := range []string{".txt", ".tga", ".bmp"} {
			p := filepath.Join(dir, m+ext)
			bk := filepath.Join(a.Data, "backup", "overviews", filepath.Base(filepath.Dir(dir)), m+ext)
			if fileExists(p) && !fileExists(bk) && !(ext == ".txt" && isOurs(p)) && !(ext != ".txt" && isOurs(filepath.Join(dir, m+".txt"))) {
				copyFile(p, bk)
			}
		}
		if err := writeTGA(filepath.Join(dir, m+".tga"), img); err != nil {
			return RadarMap{m, "failed", err.Error()}
		}
		os.WriteFile(filepath.Join(dir, m+".txt"), []byte(txt), 0o644)
	}
	os.MkdirAll(filepath.Dir(a.ovThumb(m)), 0o755)
	writePNG(a.ovThumb(m), halfSize(img))
	a.mu.Lock()
	if a.Store.Radar == nil {
		a.Store.Radar = map[string]string{}
	}
	a.Store.Radar[m] = sig
	a.mu.Unlock()
	return RadarMap{m, "ours", ""}
}

func halfSize(src *image.RGBA) *image.RGBA {
	w, h := src.Bounds().Dx()/2, src.Bounds().Dy()/2
	out := image.NewRGBA(image.Rect(0, 0, w, h))
	for y := 0; y < h; y++ {
		for x := 0; x < w; x++ {
			var s [4]int
			for dy := 0; dy < 2; dy++ {
				for dx := 0; dx < 2; dx++ {
					o := src.PixOffset(x*2+dx, y*2+dy)
					for k := 0; k < 4; k++ {
						s[k] += int(src.Pix[o+k])
					}
				}
			}
			o := out.PixOffset(x, y)
			for k := 0; k < 4; k++ {
				out.Pix[o+k] = uint8(s[k] / 4)
			}
		}
	}
	return out
}

// RadarAll makes overviews for every map that needs one. Runs in the background.
func (a *App) RadarAll(force bool) []RadarMap {
	a.radarMu.Lock()
	defer a.radarMu.Unlock()
	maps := a.mapFiles()
	names := make([]string, 0, len(maps))
	for m := range maps {
		names = append(names, m)
	}
	sort.Strings(names)
	res := make([]RadarMap, 0, len(names))
	for _, m := range names {
		res = append(res, a.radarOne(m, maps[m], force))
	}
	a.mu.Lock()
	a.radarList = res
	a.save()
	a.mu.Unlock()
	return res
}

func (a *App) radarWatch() {
	for {
		a.mu.Lock()
		on := a.Settings.RadarMaps
		a.mu.Unlock()
		if on {
			a.RadarAll(false)
		}
		time.Sleep(20 * time.Second)
	}
}

// RadarRestore puts the servers' own overviews back and removes ours.
func (a *App) RadarRestore() int {
	a.radarMu.Lock()
	defer a.radarMu.Unlock()
	n := 0
	for _, sub := range []string{"cstrike", "cstrike_downloads"} {
		dir := filepath.Join(a.HL, sub, "overviews")
		ents, _ := os.ReadDir(dir)
		for _, e := range ents {
			if !strings.HasSuffix(e.Name(), ".txt") || !isOurs(filepath.Join(dir, e.Name())) {
				continue
			}
			m := strings.TrimSuffix(e.Name(), ".txt")
			for _, ext := range []string{".txt", ".tga", ".bmp"} {
				p := filepath.Join(dir, m+ext)
				bk := filepath.Join(a.Data, "backup", "overviews", sub, m+ext)
				if fileExists(bk) {
					copyFile(bk, p)
				} else if ext != ".bmp" {
					os.Remove(p)
				}
			}
			n++
		}
	}
	a.mu.Lock()
	a.Store.Radar = map[string]string{}
	a.radarList = nil
	a.save()
	a.mu.Unlock()
	return n
}

func (a *App) radarImg(w http.ResponseWriter, r *http.Request) {
	m := strings.TrimSuffix(strings.TrimPrefix(r.URL.Path, "/radarimg/"), ".png")
	if !mapRe.MatchString(m) {
		http.NotFound(w, r)
		return
	}
	p := a.ovThumb(m)
	if !fileExists(p) {
		http.NotFound(w, r)
		return
	}
	w.Header().Set("Cache-Control", "no-cache")
	http.ServeFile(w, r, p)
}
