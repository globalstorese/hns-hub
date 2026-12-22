package main

import (
	"fmt"
	"math"
	"os"
	"path/filepath"
	"sort"
	"strings"
	"time"
)

// ---- PC boost: high-performance power plan only while CS runs ----

func (a *App) boostStart() {
	if !a.Settings.PCBoost {
		return
	}
	if a.Store.PowerRestore == "" {
		cur := activePowerPlan()
		if cur == "" || strings.EqualFold(cur, "8c5e7fda-e8bf-4a96-9a85-a6e23a8c635c") {
			return // unknown, or already on high performance
		}
		if !setHighPerformance() {
			a.boostNote = "This PC has no High performance power plan, so only the game settings are used."
			return
		}
		a.Store.PowerRestore = cur
		a.save()
	}
	if a.watching {
		return
	}
	a.watching = true
	go a.watchGame()
}

func (a *App) watchGame() {
	seen := false
	start := time.Now()
	gone := 0
	for {
		time.Sleep(4 * time.Second)
		if gameRunning() {
			seen, gone = true, 0
			continue
		}
		gone++
		if (seen && gone >= 2) || (!seen && time.Since(start) > 90*time.Second) {
			break
		}
	}
	a.mu.Lock()
	a.boostRestore()
	a.watching = false
	a.mu.Unlock()
}

func (a *App) boostRestore() {
	if a.Store.PowerRestore != "" {
		if setPowerPlan(a.Store.PowerRestore) == nil {
			a.Store.PowerRestore = ""
			a.save()
		}
	}
}

// at start-up: if Happy Benji was closed while CS ran, put the power plan back once CS is gone
func (a *App) boostRecover() {
	if a.Store.PowerRestore == "" {
		return
	}
	if gameRunning() {
		a.watching = true
		go a.watchGame()
		return
	}
	a.boostRestore()
}

func (a *App) applyFSO() error {
	return setFullscreenOptimizationsOff(filepath.Join(a.HL, "hl.exe"), a.Settings.FSOOff)
}

// ---- FPS test: record 10 s in a practice server, then read the demo ----

const fpsDemo = "happybenji_fps"

func (a *App) FpsTest(mapName string) error {
	if !mapRe.MatchString(mapName) {
		return fmt.Errorf("pick a map for the test")
	}
	w10 := strings.Repeat("wait;", 10)
	var b strings.Builder
	b.WriteString("// Happy Benji FPS test\n")
	fmt.Fprintf(&b, "alias hbw10 \"%s\"\n", strings.TrimSuffix(w10, ";"))
	b.WriteString("alias hbw100 \"hbw10;hbw10;hbw10;hbw10;hbw10;hbw10;hbw10;hbw10;hbw10;hbw10\"\n")
	b.WriteString("alias hbw1000 \"hbw100;hbw100;hbw100;hbw100;hbw100;hbw100;hbw100;hbw100;hbw100;hbw100\"\n")
	b.WriteString("alias hbtest_go \"echo Happy Benji FPS test: recording 10 seconds, run and jump around;record " + fpsDemo + ";hbw1000;stop;echo Happy Benji FPS test done, check Happy Benji\"\n")
	b.WriteString("hbw1000\nhbtest_go\n")
	if err := os.WriteFile(filepath.Join(a.HL, "cstrike", "happybenji_fpstest.cfg"), []byte(b.String()), 0o644); err != nil {
		return err
	}
	os.Remove(filepath.Join(a.HL, "cstrike", fpsDemo+".dem"))
	a.fpsTestStarted = time.Now()
	args := a.baseArgs()
	args = append(args, "+sv_lan", "1", "+maxplayers", "2", "+map", mapName, "+exec", "happybenji_fpstest.cfg")
	return a.start(args)
}

type FpsResult struct {
	File     string  `json:"file"`
	Map      string  `json:"map"`
	Seconds  float64 `json:"seconds"`
	Frames   int     `json:"frames"`
	Avg      float64 `json:"avg"`
	Low1     float64 `json:"low1"`
	Steady   float64 `json:"steady"`   // % of frames within 1 ms of the median
	Stutters int     `json:"stutters"` // frames over 2x the median
	MedianMs float64 `json:"medianMs"`
	WorstMs  float64 `json:"worstMs"`
	Verdict  string  `json:"verdict"`
	Pending  bool    `json:"pending"`
}

func analyzeFps(path string) (*FpsResult, error) {
	d, err := ReadDemo(path)
	if err != nil {
		return nil, err
	}
	var ft []float64
	for _, f := range d.Frames {
		if f.FrameTime > 0.0005 && f.FrameTime < 1 {
			ft = append(ft, float64(f.FrameTime))
		}
	}
	if len(ft) < 50 {
		return nil, fmt.Errorf("the demo is too short to measure")
	}
	// skip the first second (loading)
	if len(ft) > 200 {
		ft = ft[100:]
	}
	s := append([]float64(nil), ft...)
	sort.Float64s(s)
	sum := 0.0
	for _, v := range ft {
		sum += v
	}
	med := s[len(s)/2]
	p99 := s[int(math.Min(float64(len(s)-1), float64(len(s))*0.99))]
	steady, stut := 0, 0
	for _, v := range ft {
		if math.Abs(v-med) <= 0.001 {
			steady++
		}
		if v > 2*med {
			stut++
		}
	}
	r := &FpsResult{File: filepath.Base(path), Map: d.Map, Seconds: sum, Frames: len(ft),
		Avg: float64(len(ft)) / sum, Low1: 1 / p99, Steady: 100 * float64(steady) / float64(len(ft)),
		Stutters: stut, MedianMs: med * 1000, WorstMs: s[len(s)-1] * 1000}
	switch {
	case r.Steady >= 97 && r.Stutters <= 2:
		r.Verdict = "Very steady. Your frames come out evenly."
	case r.Steady >= 90:
		r.Verdict = "Mostly steady, with a few uneven frames."
	default:
		r.Verdict = "Uneven frame times. Try PC boost, close overlays, and run the test again."
	}
	return r, nil
}

func (a *App) FpsResult(file string) (*FpsResult, error) {
	cs := filepath.Join(a.HL, "cstrike")
	if file == "" {
		p := filepath.Join(cs, fpsDemo+".dem")
		st, err := os.Stat(p)
		if err != nil || st.ModTime().Before(a.fpsTestStarted) {
			return &FpsResult{Pending: true}, nil
		}
		b, err := os.ReadFile(p)
		if err != nil || len(b) < 544 || i32at(b, 540) == 0 {
			return &FpsResult{Pending: true}, nil // still recording
		}
		return analyzeFps(p)
	}
	if file != filepath.Base(file) || !strings.HasSuffix(strings.ToLower(file), ".dem") {
		return nil, fmt.Errorf("bad demo name")
	}
	return analyzeFps(filepath.Join(cs, file))
}

type DemoFile struct {
	Name string    `json:"name"`
	Size int64     `json:"size"`
	When time.Time `json:"when"`
}

func (a *App) Demos() []DemoFile {
	ents, _ := os.ReadDir(filepath.Join(a.HL, "cstrike"))
	out := []DemoFile{}
	for _, e := range ents {
		if strings.HasSuffix(strings.ToLower(e.Name()), ".dem") {
			if fi, err := e.Info(); err == nil {
				out = append(out, DemoFile{e.Name(), fi.Size(), fi.ModTime()})
			}
		}
	}
	sort.Slice(out, func(i, j int) bool { return out[i].When.After(out[j].When) })
	if len(out) > 30 {
		out = out[:30]
	}
	return out
}
