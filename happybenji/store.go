package main

import (
	"encoding/json"
	"os"
	"path/filepath"
	"time"
)

type Fav struct {
	Addr string `json:"addr"`
	Name string `json:"name"`
	Tab  string `json:"tab"`
}

type Friend struct {
	Name string `json:"name"`
	Note string `json:"note"`
}

type Settings struct {
	FpsMax      int                `json:"fpsMax"`
	RawInput    bool               `json:"rawInput"`
	VSync       bool               `json:"vsync"`
	HighPrio    bool               `json:"highPrio"`
	NetRates    bool               `json:"netRates"`
	Fullscreen  bool               `json:"fullscreen"`
	Width       int                `json:"width"`
	Height      int                `json:"height"`
	Refresh     int                `json:"refresh"`
	ShowFps     bool               `json:"showFps"`
	Coach       bool               `json:"coach"`
	Hud         bool               `json:"hud"`
	VMDist      float32            `json:"vmDist"`
	VMHeight    float32            `json:"vmHeight"`
	VMSide      float32            `json:"vmSide"`
	VMOn        bool               `json:"vmOn"`
	VMAppliedAt time.Time          `json:"vmAppliedAt"`
	ExtraArgs   string             `json:"extraArgs"`
	Accent      string             `json:"accent"`
	HudLayout   map[string]HudItem `json:"hudLayout"`
	SnapSmooth  bool               `json:"snapSmooth"`
	PCBoost     bool               `json:"pcBoost"`
	FSOOff      bool               `json:"fsoOff"`
	Skin        string             `json:"skin"`
	RadarMaps   bool               `json:"radarMaps"`
	RadarStyle  string             `json:"radarStyle"`
	CrossOn     bool               `json:"crossOn"`
	CrossSize   string             `json:"crossSize"`
	CrossR      int                `json:"crossR"`
	CrossG      int                `json:"crossG"`
	CrossB      int                `json:"crossB"`
	CrossSee    bool               `json:"crossSee"`
	CrossMove   bool               `json:"crossMove"`
	ReloadKey   string             `json:"reloadKey"`
}

type HudItem struct {
	X       float64 `json:"x"`
	Y       float64 `json:"y"`
	Scale   float64 `json:"scale"`
	Opacity float64 `json:"opacity"`
	On      bool    `json:"on"`
}

type Store struct {
	Settings     Settings          `json:"settings"`
	Tabs         []string          `json:"tabs"`
	Favs         []Fav             `json:"favs"`
	Friends      []Friend          `json:"friends"`
	Practice     map[string]any    `json:"practice"`
	PowerRestore string            `json:"powerRestore"`
	Written      map[string]string `json:"written"`
	Radar        map[string]string `json:"radar"`
}

func defaultStore() Store {
	return Store{
		Settings: Settings{FpsMax: 100, RawInput: true, HighPrio: true, NetRates: true, Fullscreen: true, ShowFps: true, Coach: true, Hud: true, Accent: "ocean", SnapSmooth: true, RadarMaps: true, CrossSize: "auto", CrossR: 50, CrossG: 250, CrossB: 50, CrossSee: true, CrossMove: true},
		Tabs:     []string{"KAYTOS", "HNS", "Trick Jump"},
		Favs: []Fav{
			{Addr: "134.255.252.60:27017", Name: "KAYTOS MIX", Tab: "KAYTOS"},
			{Addr: "134.255.225.64:27052", Name: "KAYTOS Trick Jump", Tab: "Trick Jump"},
		},
		Friends:  []Friend{},
		Practice: map[string]any{},
	}
}

func (a *App) storePath() string { return filepath.Join(a.Data, "happybenji.json") }

func (a *App) load() {
	st := defaultStore()
	if b, err := os.ReadFile(a.storePath()); err == nil {
		json.Unmarshal(b, &st)
	} else {
		a.importOld(&st)
	}
	if st.Practice == nil {
		st.Practice = map[string]any{}
	}
	a.Store = st
	a.Settings = &a.Store.Settings
	a.save()
}

func (a *App) save() error {
	b, _ := json.MarshalIndent(a.Store, "", "  ")
	tmp := a.storePath() + ".tmp"
	if err := os.WriteFile(tmp, b, 0o644); err != nil {
		return err
	}
	return os.Rename(tmp, a.storePath())
}
