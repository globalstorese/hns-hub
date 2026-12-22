package main

import (
	"encoding/binary"
	"errors"
	"io"
	"math"
	"os"
	"path/filepath"
	"strings"
)

// All of Happy Benji's view-model changes go through rebuildModels:
//   base  = the chosen skin's file, or the original the player had before Happy Benji
//   then  = the viewmodel offset (distance / height / side), if on
//   write = cstrike/models/<file>
// Originals live in happybenji/backup/models. A file the player replaced by hand
// (hash differs from what Happy Benji last wrote) becomes the new original.

const noneMarker = ".none"

func modelsDir() string { return filepath.Join(app.HL, "cstrike", "models") }

func isCompanion(dir, name string) bool {
	base := strings.TrimSuffix(strings.ToLower(name), ".mdl")
	if strings.HasSuffix(base, "t") && fileExists(filepath.Join(dir, name[:len(base)-1]+".mdl")) {
		return true
	}
	if len(base) > 2 {
		if t := base[len(base)-2:]; t[0] >= '0' && t[0] <= '9' && t[1] >= '0' && t[1] <= '9' {
			return true
		}
	}
	return false
}

func listVModels(dir string) []string {
	ents, _ := os.ReadDir(dir)
	var out []string
	for _, e := range ents {
		n := strings.ToLower(e.Name())
		if e.IsDir() || !strings.HasPrefix(n, "v_") || !strings.HasSuffix(n, ".mdl") || isCompanion(dir, e.Name()) {
			continue
		}
		out = append(out, e.Name())
	}
	return out
}

func fileExists(p string) bool { _, err := os.Stat(p); return err == nil }

func copyFile(src, dst string) error {
	in, err := os.Open(src)
	if err != nil {
		return err
	}
	defer in.Close()
	if err := os.MkdirAll(filepath.Dir(dst), 0o755); err != nil {
		return err
	}
	tmp := dst + ".tmp"
	o, err := os.Create(tmp)
	if err != nil {
		return err
	}
	if _, err := io.Copy(o, in); err != nil {
		o.Close()
		return err
	}
	if err := o.Close(); err != nil {
		return err
	}
	return os.Rename(tmp, dst)
}

func shiftRootBones(b []byte, dx, dy, dz float32) error {
	if len(b) < 148 || string(b[:4]) != "IDST" {
		return errors.New("not a studio model")
	}
	num := int(binary.LittleEndian.Uint32(b[140:]))
	idx := int(binary.LittleEndian.Uint32(b[144:]))
	if num <= 0 || idx+num*112 > len(b) {
		return errors.New("no bones")
	}
	for i := 0; i < num; i++ {
		o := idx + i*112
		if int32(binary.LittleEndian.Uint32(b[o+32:])) != -1 {
			continue
		}
		for j, d := range []float32{dx, dy, dz} {
			p := o + 64 + j*4
			v := math.Float32frombits(binary.LittleEndian.Uint32(b[p:]))
			binary.LittleEndian.PutUint32(b[p:], math.Float32bits(v+d))
		}
	}
	return nil
}

func origPath(name string) string { return filepath.Join(app.Data, "backup", "models", name) }

// make sure we have the player's own original of this file
func (a *App) keepOriginal(name string) {
	game := filepath.Join(modelsDir(), name)
	op := origPath(name)
	if !fileExists(game) {
		if !fileExists(op) && !fileExists(op+noneMarker) {
			os.MkdirAll(filepath.Dir(op), 0o755)
			os.WriteFile(op+noneMarker, nil, 0o644)
		}
		return
	}
	if fileExists(op) || fileExists(op+noneMarker) {
		if w, ok := a.Store.Written[strings.ToLower(name)]; ok && w != "" {
			if fileSha(game) != w { // replaced by hand: that's the new original
				os.Remove(op + noneMarker)
				copyFile(game, op)
			}
		}
		return
	}
	copyFile(game, op)
}

func (a *App) rebuildModels() (int, error) {
	dir := modelsDir()
	if a.Store.Written == nil {
		a.Store.Written = map[string]string{}
	}
	names := map[string]bool{}
	for _, n := range listVModels(dir) {
		names[n] = true
	}
	skin := a.Settings.Skin
	if skin != "" {
		for _, n := range listVModels(a.skinDir(skin)) {
			names[n] = true
		}
	}
	// files Happy Benji wrote before (e.g. from a set that had more files)
	for n := range a.Store.Written {
		names[n] = true
	}
	done := 0
	for name := range names {
		a.keepOriginal(name)
		game := filepath.Join(dir, name)
		src := ""
		if skin != "" && fileExists(filepath.Join(a.skinDir(skin), name)) {
			src = filepath.Join(a.skinDir(skin), name)
		} else if fileExists(origPath(name)) {
			src = origPath(name)
		}
		if src == "" { // the player had no such file: remove ours
			if fileExists(game) {
				if err := os.Remove(game); err != nil {
					return done, err
				}
			}
			delete(a.Store.Written, strings.ToLower(name))
			continue
		}
		b, err := os.ReadFile(src)
		if err != nil {
			return done, err
		}
		if a.Settings.VMOn && (a.Settings.VMDist != 0 || a.Settings.VMHeight != 0 || a.Settings.VMSide != 0) {
			shiftRootBones(b, a.Settings.VMDist, -a.Settings.VMSide, a.Settings.VMHeight)
		}
		tmp := game + ".hb"
		if err := os.WriteFile(tmp, b, 0o644); err != nil {
			return done, err
		}
		if err := os.Rename(tmp, game); err != nil {
			os.Remove(tmp)
			return done, errors.New("could not replace " + name + ". If CS shows an error, close it and try again")
		}
		a.Store.Written[strings.ToLower(name)] = fileSha(game)
		done++
	}
	return done, a.save()
}

func ApplyViewmodel(dist, height, side float32) (int, error) {
	app.Settings.VMDist, app.Settings.VMHeight, app.Settings.VMSide, app.Settings.VMOn = dist, height, side, true
	return app.rebuildModels()
}

func ResetViewmodel() (int, error) {
	app.Settings.VMDist, app.Settings.VMHeight, app.Settings.VMSide, app.Settings.VMOn = 0, 0, 0, false
	return app.rebuildModels()
}
