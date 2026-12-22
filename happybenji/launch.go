package main

import (
	"bufio"
	"fmt"
	"os"
	"os/exec"
	"path/filepath"
	"regexp"
	"sort"
	"strings"
)

// importOld brings in the server list the user already had next to the game.
func (a *App) importOld(st *Store) {
	have := map[string]bool{}
	for _, f := range st.Favs {
		have[f.Addr] = true
	}
	add := func(name, addr string) {
		addr = strings.TrimSpace(addr)
		if addr == "" || have[addr] || !addrRe.MatchString(addr) {
			return
		}
		if name == "" || name == addr {
			name = ""
		}
		st.Favs = append(st.Favs, Fav{Addr: addr, Name: strings.TrimSpace(name), Tab: "HNS"})
		have[addr] = true
	}
	for _, fn := range []string{"servers.txt", "pinned_servers.txt"} {
		f, err := os.Open(filepath.Join(a.HL, "hnsru", fn))
		if err != nil {
			continue
		}
		sc := bufio.NewScanner(f)
		for sc.Scan() {
			parts := strings.Split(sc.Text(), "\t")
			if len(parts) == 2 {
				add(parts[0], parts[1])
			} else {
				add("", parts[0])
			}
		}
		f.Close()
	}
}

var addrRe = regexp.MustCompile(`^[A-Za-z0-9.\-]+:\d{1,5}$`)
var mapRe = regexp.MustCompile(`^[A-Za-z0-9_.\-]+$`)

func (a *App) maps() []string {
	set := map[string]bool{}
	for _, d := range []string{"cstrike/maps", "cstrike_downloads/maps", "valve/maps"} {
		ents, _ := os.ReadDir(filepath.Join(a.HL, d))
		for _, e := range ents {
			n := e.Name()
			if strings.HasSuffix(strings.ToLower(n), ".bsp") && d != "valve/maps" {
				set[strings.TrimSuffix(n, n[len(n)-4:])] = true
			}
		}
	}
	out := make([]string, 0, len(set))
	for k := range set {
		out = append(out, k)
	}
	sort.Strings(out)
	return out
}

// writeSmoothCfg writes cstrike/happybenji.cfg, run on every launch.
func (a *App) writeSmoothCfg() error {
	s := a.Settings
	var b strings.Builder
	b.WriteString("// Written by Happy Benji on every launch. Change these in Happy Benji, not here.\n")
	fmt.Fprintf(&b, "fps_max %d\n", s.FpsMax)
	fmt.Fprintf(&b, "fps_override %d\n", btoi(s.FpsMax > 100))
	fmt.Fprintf(&b, "m_rawinput %d\nm_filter 0\n", btoi(s.RawInput))
	if s.SnapSmooth {
		b.WriteString("cl_smoothtime 0.01\n")
	} else {
		b.WriteString("cl_smoothtime 0.1\n")
	}
	fmt.Fprintf(&b, "gl_vsync %d\n", btoi(s.VSync))
	fmt.Fprintf(&b, "cl_showfps %d\n", btoi(s.ShowFps))
	if s.NetRates {
		b.WriteString("rate 100000\ncl_updaterate 102\ncl_cmdrate 105\nex_interp 0.01\ncl_lc 1\ncl_lw 1\n")
	}
	if s.CrossOn {
		size := s.CrossSize
		if size != "small" && size != "medium" && size != "large" {
			size = "auto"
		}
		cl := func(v int) int { return clampi(v, 0, 255) }
		fmt.Fprintf(&b, "crosshair 1\ncl_crosshair_size \"%s\"\ncl_crosshair_color \"%d %d %d\"\ncl_crosshair_translucent %d\ncl_dynamiccrosshair %d\n",
			size, cl(s.CrossR), cl(s.CrossG), cl(s.CrossB), btoi(s.CrossSee), btoi(s.CrossMove))
	}
	if k := a.reloadKey(); k != "" {
		fmt.Fprintf(&b, "bind \"%s\" \"exec happybenji.cfg\"\n", k)
	}
	b.WriteString("echo \"Happy Benji settings loaded\"\n")
	return os.WriteFile(filepath.Join(a.HL, "cstrike", "happybenji.cfg"), []byte(b.String()), 0o644)
}

func btoi(b bool) int {
	if b {
		return 1
	}
	return 0
}

func (a *App) baseArgs() []string {
	s := a.Settings
	args := []string{"-game", "cstrike", "-noforcemparms", "-noforcemaccel", "-noforcemspd"}
	if s.HighPrio {
		args = append(args, "-high")
	}
	if s.Fullscreen {
		args = append(args, "-fullscreen")
	} else {
		args = append(args, "-windowed")
	}
	if s.Width > 0 && s.Height > 0 {
		args = append(args, "-w", fmt.Sprint(s.Width), "-h", fmt.Sprint(s.Height))
	}
	if s.Refresh > 0 {
		args = append(args, "-freq", fmt.Sprint(s.Refresh))
	}
	for _, x := range strings.Fields(s.ExtraArgs) {
		args = append(args, x)
	}
	return append(args, "+exec", "happybenji.cfg")
}

func (a *App) start(args []string) error {
	if err := a.writeSmoothCfg(); err != nil {
		return err
	}
	exe := filepath.Join(a.HL, "hl.exe")
	if !fileExists(exe) {
		return fmt.Errorf("hl.exe was not found next to Happy Benji. Put happybenji.exe in your Half-Life folder")
	}
	cmd := exec.Command(exe, args...)
	cmd.Dir = a.HL
	if err := cmd.Start(); err != nil {
		return err
	}
	a.boostStart()
	return nil
}

func (a *App) Launch(connect string) error {
	args := a.baseArgs()
	if connect != "" {
		if !addrRe.MatchString(connect) {
			return fmt.Errorf("that is not a server address (ip:port)")
		}
		args = append(args, "+connect", connect)
	}
	return a.start(args)
}

type PracticeOpts struct {
	Map         string `json:"map"`
	Gravity     int    `json:"gravity"`
	Air         int    `json:"air"`
	Noclip      bool   `json:"noclip"`
	NoclipKey   string `json:"noclipKey"`
	HP          int    `json:"hp"`
	Checkpoints bool   `json:"checkpoints"`
	Team        string `json:"team"`
}

func (a *App) Practice(o PracticeOpts) error {
	if !mapRe.MatchString(o.Map) {
		return fmt.Errorf("pick a map first")
	}
	if o.Gravity <= 0 {
		o.Gravity = 800
	}
	if o.Air <= 0 {
		o.Air = 100
	}
	key := strings.ToLower(o.NoclipKey)
	if !regexp.MustCompile(`^[a-z0-9]$|^f[0-9]{1,2}$|^mouse[3-5]$`).MatchString(key) {
		key = "v"
	}
	var b strings.Builder
	b.WriteString("// Happy Benji practice server\n")
	fmt.Fprintf(&b, "sv_lan 1\nsv_cheats %d\nsv_gravity %d\nsv_airaccelerate %d\n", btoi(o.Noclip), o.Gravity, o.Air)
	b.WriteString("mp_freezetime 0\nmp_roundtime 9\nmp_timelimit 0\nmp_autoteambalance 0\nmp_limitteams 0\nmp_footsteps 1\nsv_maxspeed 320\nmp_flashlight 1\nsv_alltalk 1\nmp_buytime 99\nmp_startmoney 16000\n")
	if o.Noclip {
		fmt.Fprintf(&b, "bind \"%s\" \"noclip\"\n", key)
	}
	// health, checkpoints, team pick, HUD and the coach come from the practice plugin when installed
	fmt.Fprintf(&b, "hb_hp %d\nhb_checkpoints %d\nhb_coach %d\nhb_hud %d\n", o.HP, btoi(o.Checkpoints), btoi(a.Settings.Coach), btoi(a.Settings.Hud))
	if err := os.WriteFile(filepath.Join(a.HL, "cstrike", "happybenji_practice.cfg"), []byte(b.String()), 0o644); err != nil {
		return err
	}
	args := a.baseArgs()
	args = append(args, "+sv_lan", "1", "+maxplayers", "2", "+exec", "happybenji_practice.cfg", "+map", o.Map)
	return a.start(args)
}

// reloadKey: a free F-key that reloads Happy Benji's settings in game (picked once)
func (a *App) reloadKey() string {
	if a.Settings.ReloadKey != "" {
		return a.Settings.ReloadKey
	}
	used := map[string]bool{}
	if b, err := os.ReadFile(filepath.Join(a.HL, "cstrike", "config.cfg")); err == nil {
		for _, ln := range strings.Split(string(b), "\n") {
			f := strings.Fields(strings.ToLower(ln))
			if len(f) >= 2 && f[0] == "bind" {
				used[strings.Trim(f[1], "\"")] = true
			}
		}
	}
	for _, k := range []string{"f6", "f7", "f8", "f9", "f11", "f12"} {
		if !used[k] {
			a.Settings.ReloadKey = strings.ToUpper(k)
			a.save()
			return a.Settings.ReloadKey
		}
	}
	return ""
}
