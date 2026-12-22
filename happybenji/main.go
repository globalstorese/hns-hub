package main

import (
	"crypto/rand"
	"embed"
	"encoding/hex"
	"encoding/json"
	"fmt"
	"io/fs"
	"net"
	"net/http"
	"os"
	"path/filepath"
	"strings"
	"sync"
	"time"
)

//go:embed ui
var uiFS embed.FS

const Version = "1.5.0"

type App struct {
	HL             string
	Data           string
	Store          Store
	Settings       *Settings
	mu             sync.Mutex
	token          string
	watching       bool
	radarMu        sync.Mutex
	radarList      []RadarMap
	boostNote      string
	fpsTestStarted time.Time
}

var app = &App{}

func findHL() string {
	if d := os.Getenv("HAPPYBENJI_HL"); d != "" {
		return d
	}
	exe, _ := os.Executable()
	dir := filepath.Dir(exe)
	for _, d := range []string{dir, filepath.Dir(dir), `C:\Program Files (x86)\Steam\steamapps\common\Half-Life`} {
		if fileExists(filepath.Join(d, "hl.exe")) || fileExists(filepath.Join(d, "cstrike")) {
			return d
		}
	}
	return dir
}

func main() {
	app.HL = findHL()
	app.Data = filepath.Join(app.HL, "happybenji")
	os.MkdirAll(app.Data, 0o755)
	app.load()
	app.boostRecover()
	go app.radarWatch()
	go cleanupOldExe()

	tb := make([]byte, 16)
	rand.Read(tb)
	app.token = hex.EncodeToString(tb)

	ln, err := net.Listen("tcp", "127.0.0.1:0")
	if err != nil {
		fatal("Could not start: " + err.Error())
	}
	mux := http.NewServeMux()
	sub, _ := fs.Sub(uiFS, "ui")
	mux.Handle("/", noCache(http.FileServer(http.FS(sub))))
	mux.HandleFunc("/api/", app.api)
	mux.HandleFunc("/skinimg/", app.skinPreview)
	mux.HandleFunc("/radarimg/", app.radarImg)
	srv := &http.Server{Handler: mux}
	go srv.Serve(ln)
	url := fmt.Sprintf("http://%s/#t=%s", ln.Addr().String(), app.token)
	runUI(url, app.Data)
}

func noCache(h http.Handler) http.Handler {
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		w.Header().Set("Cache-Control", "no-store")
		h.ServeHTTP(w, r)
	})
}

func reply(w http.ResponseWriter, v any, err error) {
	w.Header().Set("Content-Type", "application/json")
	if err != nil {
		w.WriteHeader(400)
		json.NewEncoder(w).Encode(map[string]string{"error": err.Error()})
		return
	}
	json.NewEncoder(w).Encode(v)
}

func (a *App) state() map[string]any {
	return map[string]any{
		"version": Version, "hl": a.HL, "gameFound": fileExists(filepath.Join(a.HL, "hl.exe")),
		"settings": a.Store.Settings, "tabs": a.Store.Tabs, "favs": a.Store.Favs, "friends": a.Store.Friends,
		"practice": a.Store.Practice, "maps": a.maps(),
		"boostNote": a.boostNote, "reloadKey": a.reloadKey(), "pluginReady": fileExists(filepath.Join(a.HL, "cstrike", "addons", "amxmodx", "plugins", "happybenji.amxx")),
	}
}

func (a *App) api(w http.ResponseWriter, r *http.Request) {
	if r.Method != http.MethodPost || r.Header.Get("X-HB-Token") != a.token {
		http.Error(w, "no", 403)
		return
	}
	var in map[string]json.RawMessage
	json.NewDecoder(http.MaxBytesReader(w, r.Body, 1<<20)).Decode(&in)
	get := func(k string, v any) {
		if raw, ok := in[k]; ok {
			json.Unmarshal(raw, v)
		}
	}
	a.mu.Lock()
	defer a.mu.Unlock()
	name := strings.TrimPrefix(r.URL.Path, "/api/")
	switch name {
	case "state":
		reply(w, a.state(), nil)
	case "query":
		var addrs []string
		get("addrs", &addrs)
		a.mu.Unlock()
		res := QueryMany(addrs)
		a.mu.Lock()
		reply(w, res, nil)
	case "players":
		var addr string
		get("addr", &addr)
		a.mu.Unlock()
		ps, err := QueryPlayers(addr)
		a.mu.Lock()
		reply(w, ps, err)
	case "friendsOnline":
		addrs := []string{}
		for _, f := range a.Store.Favs {
			addrs = append(addrs, f.Addr)
		}
		friends := a.Store.Friends
		a.mu.Unlock()
		type hit struct {
			Friend string `json:"friend"`
			Addr   string `json:"addr"`
			Server string `json:"server"`
			Map    string `json:"map"`
			As     string `json:"as"`
		}
		hits := []hit{}
		var hm sync.Mutex
		var wg sync.WaitGroup
		for _, ad := range addrs {
			wg.Add(1)
			go func(ad string) {
				defer wg.Done()
				ps, err := QueryPlayers(ad)
				if err != nil {
					return
				}
				var info *ServerInfo
				for _, p := range ps {
					for _, f := range friends {
						if f.Name != "" && strings.Contains(strings.ToLower(p.Name), strings.ToLower(f.Name)) {
							if info == nil {
								i := QueryInfo(ad)
								info = &i
							}
							hm.Lock()
							hits = append(hits, hit{f.Name, ad, info.Name, info.Map, p.Name})
							hm.Unlock()
						}
					}
				}
			}(ad)
		}
		wg.Wait()
		a.mu.Lock()
		reply(w, hits, nil)
	case "saveFavs":
		get("favs", &a.Store.Favs)
		get("tabs", &a.Store.Tabs)
		reply(w, a.state(), a.save())
	case "saveFriends":
		get("friends", &a.Store.Friends)
		reply(w, a.state(), a.save())
	case "saveSettings":
		prevFSO := a.Settings.FSOOff
		get("settings", &a.Store.Settings)
		var err error
		if prevFSO != a.Settings.FSOOff {
			err = a.applyFSO()
		}
		if e := a.save(); err == nil {
			err = e
		}
		if fileExists(filepath.Join(a.HL, "cstrike")) {
			a.writeSmoothCfg() // so the reload key in game picks it up right away
		}
		reply(w, a.state(), err)
	case "fpsTest":
		var m string
		get("map", &m)
		reply(w, map[string]bool{"ok": true}, a.FpsTest(m))
	case "fpsResult":
		var f string
		get("file", &f)
		r, err := a.FpsResult(f)
		reply(w, r, err)
	case "demos":
		reply(w, a.Demos(), nil)
	case "launch":
		var addr string
		get("addr", &addr)
		reply(w, map[string]bool{"ok": true}, a.Launch(addr))
	case "practice":
		var o PracticeOpts
		get("opts", &o)
		get("opts", &a.Store.Practice)
		a.save()
		reply(w, map[string]bool{"ok": true}, a.Practice(o))
	case "viewmodel":
		var d, h, s float32
		get("dist", &d)
		get("height", &h)
		get("side", &s)
		n, err := ApplyViewmodel(d, h, s)
		reply(w, map[string]int{"files": n}, err)
	case "viewmodelReset":
		n, err := ResetViewmodel()
		reply(w, map[string]int{"files": n}, err)
	case "radar":
		reply(w, map[string]any{"on": a.Settings.RadarMaps, "maps": a.radarList}, nil)
	case "radarSet":
		var on, force bool
		get("on", &on)
		get("force", &force)
		a.Settings.RadarMaps = on
		a.save()
		a.mu.Unlock()
		var res []RadarMap
		if on {
			res = a.RadarAll(force)
		} else {
			a.RadarRestore()
		}
		a.mu.Lock()
		reply(w, map[string]any{"on": on, "maps": res}, nil)
	case "updateCheck":
		a.mu.Unlock()
		u, err := CheckUpdate()
		a.mu.Lock()
		reply(w, u, err)
	case "updateInstall":
		a.mu.Unlock()
		err := InstallUpdate()
		a.mu.Lock()
		reply(w, map[string]bool{"ok": err == nil}, err)
	case "skins":
		a.mu.Unlock()
		idx, err := a.SkinIndex()
		a.mu.Lock()
		reply(w, idx, err)
	case "useSkin":
		var k string
		get("key", &k)
		reply(w, map[string]any{"ok": true, "running": gameRunning()}, a.UseSkin(k))
	case "open":
		var what string
		get("what", &what)
		switch what {
		case "folder":
			openPath(a.HL)
		case "data":
			openPath(a.Data)
		}
		reply(w, map[string]bool{"ok": true}, nil)
	default:
		http.NotFound(w, r)
	}
}
