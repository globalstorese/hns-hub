package main

// Textures for the realistic radar: from the map itself (embedded) or from WAD files.

import (
	"encoding/binary"
	"os"
	"path/filepath"
	"strings"
)

type texImg struct {
	w, h  int
	rgb   []byte // w*h*3
	alpha []bool // false = see-through ({ textures, colour 255)
}

func decodeMiptex(b []byte, transparent bool) *texImg {
	if len(b) < 40 {
		return nil
	}
	w, h := int(binary.LittleEndian.Uint32(b[16:])), int(binary.LittleEndian.Uint32(b[20:]))
	o0, o3 := int(binary.LittleEndian.Uint32(b[24:])), int(binary.LittleEndian.Uint32(b[36:]))
	if w <= 0 || h <= 0 || w > 4096 || h > 4096 || o0 == 0 {
		return nil
	}
	pal := o3 + (w/8)*(h/8) + 2
	if o0+w*h > len(b) || pal+768 > len(b) {
		return nil
	}
	t := &texImg{w: w, h: h, rgb: make([]byte, w*h*3), alpha: make([]bool, w*h)}
	for i := 0; i < w*h; i++ {
		ci := int(b[o0+i])
		t.rgb[i*3], t.rgb[i*3+1], t.rgb[i*3+2] = b[pal+ci*3], b[pal+ci*3+1], b[pal+ci*3+2]
		t.alpha[i] = !(transparent && ci == 255)
	}
	return t
}

// loadWadTextures reads the miptex named in want from a WAD3 file.
func loadWadTextures(path string, want map[string]bool, out map[string]*texImg) {
	b, err := os.ReadFile(path)
	if err != nil || len(b) < 12 || string(b[:4]) != "WAD3" {
		return
	}
	n, dir := int(i32at(b, 4)), int(i32at(b, 8))
	for i := 0; i < n; i++ {
		e := dir + i*32
		if e+32 > len(b) {
			return
		}
		pos, size := int(i32at(b, e)), int(i32at(b, e+4))
		typ := b[e+12]
		name := string(b[e+16 : e+32])
		if k := strings.IndexByte(name, 0); k >= 0 {
			name = name[:k]
		}
		name = strings.ToLower(name)
		if typ != 0x43 || !want[name] || out[name] != nil || pos < 0 || pos+size > len(b) {
			continue
		}
		if t := decodeMiptex(b[pos:pos+size], strings.HasPrefix(name, "{")); t != nil {
			out[name] = t
		}
	}
}

// loadTextures finds every texture the map uses: embedded first, then the WADs the map
// names, then every other WAD in the game folders.
func loadTextures(f *bspFile, ents []map[string]string, hl string) map[string]*texImg {
	out := map[string]*texImg{}
	texl := f.lump(2)
	want := map[string]bool{}
	if len(texl) >= 4 {
		n := int(i32at(texl, 0))
		for i := 0; i < n && 4+i*4+4 <= len(texl); i++ {
			o := int(i32at(texl, 4+i*4))
			if o < 0 || o+40 > len(texl) {
				continue
			}
			name := string(texl[o : o+16])
			if k := strings.IndexByte(name, 0); k >= 0 {
				name = name[:k]
			}
			name = strings.ToLower(name)
			if binary.LittleEndian.Uint32(texl[o+24:]) != 0 { // embedded
				end := len(texl)
				if i+1 < n {
					if no := int(i32at(texl, 4+(i+1)*4)); no > o && no <= len(texl) {
						end = no
					}
				}
				if t := decodeMiptex(texl[o:end], strings.HasPrefix(name, "{")); t != nil {
					out[name] = t
					continue
				}
			}
			want[name] = true
		}
	}
	if len(want) == 0 || hl == "" {
		return out
	}
	dirs := []string{filepath.Join(hl, "cstrike"), filepath.Join(hl, "cstrike_downloads"), filepath.Join(hl, "valve")}
	tried := map[string]bool{}
	try := func(p string) {
		k := strings.ToLower(p)
		if tried[k] {
			return
		}
		tried[k] = true
		loadWadTextures(p, want, out)
	}
	if len(ents) > 0 {
		for _, w := range strings.Split(ents[0]["wad"], ";") {
			base := filepath.Base(strings.ReplaceAll(w, "\\", "/"))
			if base == "" || base == "." {
				continue
			}
			for _, d := range dirs {
				if p := filepath.Join(d, base); fileExists(p) {
					try(p)
				}
			}
		}
	}
	missing := func() bool {
		for n := range want {
			if out[n] == nil {
				return true
			}
		}
		return false
	}
	for _, d := range dirs {
		if !missing() {
			break
		}
		ws, _ := filepath.Glob(filepath.Join(d, "*.wad"))
		for _, p := range ws {
			try(p)
		}
	}
	return out
}
