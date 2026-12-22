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

// Moves the hands of every v_*.mdl by shifting the root bones.
// Model space of a view model: +x forward (further away), +y left, +z up.
// Originals are kept in happybenji/backup/models, so every apply starts from them
// and Reset puts them back byte for byte.

func viewModelFiles() ([]string, error) {
	dir := filepath.Join(app.HL, "cstrike", "models")
	ents, err := os.ReadDir(dir)
	if err != nil {
		return nil, err
	}
	var out []string
	for _, e := range ents {
		n := strings.ToLower(e.Name())
		if e.IsDir() || !strings.HasPrefix(n, "v_") || !strings.HasSuffix(n, ".mdl") {
			continue
		}
		// skip texture-only (…t.mdl) and sequence-group (…01.mdl) companion files
		base := strings.TrimSuffix(n, ".mdl")
		if strings.HasSuffix(base, "t") && fileExists(filepath.Join(dir, e.Name()[:len(base)-1]+".mdl")) {
			continue
		}
		out = append(out, filepath.Join(dir, e.Name()))
	}
	return out, nil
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
		parent := int32(binary.LittleEndian.Uint32(b[o+32:]))
		if parent != -1 {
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

func backupPath(p string) string {
	return filepath.Join(app.Data, "backup", "models", filepath.Base(p))
}

// ApplyViewmodel: dist>0 further away, height>0 higher, side>0 right.
func ApplyViewmodel(dist, height, side float32) (int, error) {
	files, err := viewModelFiles()
	if err != nil {
		return 0, err
	}
	done := 0
	for _, f := range files {
		bk := backupPath(f)
		if !fileExists(bk) {
			if err := copyFile(f, bk); err != nil {
				return done, err
			}
		} else if st, e1 := os.Stat(f); e1 == nil {
			// the game file was replaced by something new (a new skin): take it as the new original
			if bst, e2 := os.Stat(bk); e2 == nil && st.ModTime().After(app.Settings.VMAppliedAt) && st.ModTime().After(bst.ModTime()) {
				copyFile(f, bk)
			}
		}
		b, err := os.ReadFile(bk)
		if err != nil {
			return done, err
		}
		if dist != 0 || height != 0 || side != 0 {
			if err := shiftRootBones(b, dist, -side, height); err != nil {
				continue
			}
		}
		tmp := f + ".hb"
		if err := os.WriteFile(tmp, b, 0o644); err != nil {
			return done, err
		}
		if err := os.Rename(tmp, f); err != nil {
			os.Remove(tmp)
			return done, err
		}
		done++
	}
	return done, nil
}

func ResetViewmodel() (int, error) {
	files, err := viewModelFiles()
	if err != nil {
		return 0, err
	}
	n := 0
	for _, f := range files {
		bk := backupPath(f)
		if fileExists(bk) {
			if err := copyFile(bk, f); err != nil {
				return n, err
			}
			n++
		}
	}
	return n, nil
}
