package main

// Clean radar overviews: top-down, coloured by height, outlined edges.
// Reads a GoldSrc .bsp and writes overviews/<map>.tga + <map>.txt (ROTATED 0, the
// same layout Valve uses for de_dust2), so the radar and overview show the real map.

import (
	"encoding/binary"
	"errors"
	"fmt"
	"image"
	"image/color"
	"image/png"
	"math"
	"os"
	"path/filepath"
	"regexp"
	"sort"
	"strconv"
	"strings"
)

type bspFile struct {
	b     []byte
	lumps [15][2]int
}

func (f *bspFile) lump(i int) []byte {
	o, l := f.lumps[i][0], f.lumps[i][1]
	if o < 0 || l < 0 || o+l > len(f.b) {
		return nil
	}
	return f.b[o : o+l]
}

type floorPoly struct {
	pts [][2]float64
	z   float64
	top float64
}

var entRe = regexp.MustCompile(`\{([^{}]*)\}`)
var kvRe = regexp.MustCompile(`"([^"]*)"\s+"([^"]*)"`)

var skipTex = []string{"sky", "clip", "null", "aaatrigger", "origin", "hint", "skip", "bevel", "black", "trigger"}
var solidClass = map[string]bool{"func_wall": true, "func_breakable": true, "func_door": true, "func_door_rotating": true, "func_wall_toggle": true, "func_rotating": true, "func_illusionary": true, "func_pushable": true, "func_vehicle": true, "func_train": true, "func_tracktrain": true, "func_plat": true, "func_water": true}

func readFloors(path string) ([]floorPoly, [][3]float64, error) {
	b, err := os.ReadFile(path)
	if err != nil {
		return nil, nil, err
	}
	if len(b) < 124 || binary.LittleEndian.Uint32(b) != 30 {
		return nil, nil, errors.New("not a CS 1.6 map")
	}
	f := &bspFile{b: b}
	for i := 0; i < 15; i++ {
		f.lumps[i] = [2]int{int(i32at(b, 4+8*i)), int(i32at(b, 8+8*i))}
	}
	ents := []map[string]string{}
	for _, m := range entRe.FindAllStringSubmatch(string(f.lump(0)), -1) {
		e := map[string]string{}
		for _, kv := range kvRe.FindAllStringSubmatch(m[1], -1) {
			e[kv[1]] = kv[2]
		}
		ents = append(ents, e)
	}
	planes, verts, texl := f.lump(1), f.lump(3), f.lump(2)
	texinfo, faces, edges, surf, models := f.lump(6), f.lump(7), f.lump(12), f.lump(13), f.lump(14)
	texName := func(ti int) string {
		if ti*40+40 > len(texinfo) || len(texl) < 4 {
			return ""
		}
		mt := int(i32at(texinfo, ti*40+32))
		n := int(i32at(texl, 0))
		if mt < 0 || mt >= n || 4+mt*4+4 > len(texl) {
			return ""
		}
		o := int(i32at(texl, 4+mt*4))
		if o < 0 || o+16 > len(texl) {
			return ""
		}
		s := string(texl[o : o+16])
		if i := strings.IndexByte(s, 0); i >= 0 {
			s = s[:i]
		}
		return strings.ToLower(s)
	}
	vert := func(i int) [3]float64 {
		if i*12+12 > len(verts) {
			return [3]float64{}
		}
		return [3]float64{float64(f32at(verts, i*12)), float64(f32at(verts, i*12+4)), float64(f32at(verts, i*12+8))}
	}
	mlist := []int{0}
	for _, e := range ents {
		if solidClass[e["classname"]] && strings.HasPrefix(e["model"], "*") {
			if e["classname"] == "func_illusionary" && e["rendermode"] != "" && e["rendermode"] != "0" {
				continue
			}
			if n, err := strconv.Atoi(e["model"][1:]); err == nil {
				mlist = append(mlist, n)
			}
		}
	}
	var out []floorPoly
	for _, mi := range mlist {
		if mi*64+64 > len(models) {
			continue
		}
		first, num := int(i32at(models, mi*64+56)), int(i32at(models, mi*64+60))
		for fi := first; fi < first+num && fi*20+20 <= len(faces); fi++ {
			o := fi * 20
			pl := int(binary.LittleEndian.Uint16(faces[o:]))
			side := binary.LittleEndian.Uint16(faces[o+2:])
			fe := int(i32at(faces, o+4))
			ne := int(binary.LittleEndian.Uint16(faces[o+8:]))
			ti := int(binary.LittleEndian.Uint16(faces[o+10:]))
			if pl*20+20 > len(planes) || ne < 3 {
				continue
			}
			nz := float64(f32at(planes, pl*20+8))
			if side != 0 {
				nz = -nz
			}
			if nz < 0.35 {
				continue
			}
			tn := texName(ti)
			skip := false
			for _, s := range skipTex {
				if strings.Contains(tn, s) {
					skip = true
					break
				}
			}
			if skip {
				continue
			}
			var fp floorPoly
			sum, top := 0.0, -1e18
			for k := fe; k < fe+ne && k*4+4 <= len(surf); k++ {
				se := int(i32at(surf, k*4))
				var vi int
				if se >= 0 {
					if se*4+4 > len(edges) {
						continue
					}
					vi = int(binary.LittleEndian.Uint16(edges[se*4:]))
				} else {
					if -se*4+4 > len(edges) {
						continue
					}
					vi = int(binary.LittleEndian.Uint16(edges[-se*4+2:]))
				}
				v := vert(vi)
				fp.pts = append(fp.pts, [2]float64{v[0], v[1]})
				sum += v[2]
				top = math.Max(top, v[2])
			}
			if len(fp.pts) < 3 {
				continue
			}
			fp.z, fp.top = sum/float64(len(fp.pts)), top
			out = append(out, fp)
		}
	}
	var spawns [][3]float64
	for _, e := range ents {
		if c := e["classname"]; c == "info_player_start" || c == "info_player_deathmatch" {
			var x, y, z float64
			if _, err := fmt.Sscanf(e["origin"], "%f %f %f", &x, &y, &z); err == nil {
				spawns = append(spawns, [3]float64{x, y, z})
			}
		}
	}
	if len(out) == 0 {
		return nil, nil, errors.New("no floors found in this map")
	}
	return out, spawns, nil
}

func pct(s []float64, p float64) float64 {
	if len(s) == 0 {
		return 0
	}
	i := int(p * float64(len(s)-1))
	return s[i]
}

// fill a convex polygon into a float buffer
func fillPoly(buf []float64, w, h int, pts [][2]float64, v float64) {
	minY, maxY := math.Inf(1), math.Inf(-1)
	for _, p := range pts {
		minY, maxY = math.Min(minY, p[1]), math.Max(maxY, p[1])
	}
	y0, y1 := int(math.Max(0, math.Ceil(minY-0.5))), int(math.Min(float64(h-1), math.Floor(maxY-0.5)))
	n := len(pts)
	for y := y0; y <= y1; y++ {
		cy := float64(y) + 0.5
		xl, xr := math.Inf(1), math.Inf(-1)
		for i := 0; i < n; i++ {
			a, b := pts[i], pts[(i+1)%n]
			if (a[1] <= cy && b[1] > cy) || (b[1] <= cy && a[1] > cy) {
				x := a[0] + (cy-a[1])/(b[1]-a[1])*(b[0]-a[0])
				xl, xr = math.Min(xl, x), math.Max(xr, x)
			}
		}
		if xl > xr {
			continue
		}
		x0, x1 := int(math.Max(0, math.Ceil(xl-0.5))), int(math.Min(float64(w-1), math.Floor(xr-0.5)))
		row := buf[y*w:]
		for x := x0; x <= x1; x++ {
			row[x] = v
		}
	}
}

var ovRamp = []struct {
	t float64
	c [3]float64
}{{0, [3]float64{32, 44, 78}}, {.22, [3]float64{30, 110, 168}}, {.42, [3]float64{40, 180, 170}}, {.60, [3]float64{120, 205, 95}}, {.78, [3]float64{232, 210, 80}}, {1, [3]float64{240, 128, 60}}}

func rampColor(t float64) [3]float64 {
	t = math.Max(0, math.Min(1, t))
	for i := 0; i < len(ovRamp)-1; i++ {
		a, b := ovRamp[i], ovRamp[i+1]
		if t <= b.t {
			k := (t - a.t) / (b.t - a.t)
			return [3]float64{a.c[0]*(1-k) + b.c[0]*k, a.c[1]*(1-k) + b.c[1]*k, a.c[2]*(1-k) + b.c[2]*k}
		}
	}
	return ovRamp[len(ovRamp)-1].c
}

func boxBlur(src []float64, w, h, r int) []float64 {
	tmp := make([]float64, len(src))
	out := make([]float64, len(src))
	for y := 0; y < h; y++ {
		s := 0.0
		for x := -r; x <= r; x++ {
			s += src[y*w+clampi(x, 0, w-1)]
		}
		for x := 0; x < w; x++ {
			tmp[y*w+x] = s / float64(2*r+1)
			s += src[y*w+clampi(x+r+1, 0, w-1)] - src[y*w+clampi(x-r, 0, w-1)]
		}
	}
	for x := 0; x < w; x++ {
		s := 0.0
		for y := -r; y <= r; y++ {
			s += tmp[clampi(y, 0, h-1)*w+x]
		}
		for y := 0; y < h; y++ {
			out[y*w+x] = s / float64(2*r+1)
			s += tmp[clampi(y+r+1, 0, h-1)*w+x] - tmp[clampi(y-r, 0, h-1)*w+x]
		}
	}
	return out
}

func clampi(v, a, b int) int {
	if v < a {
		return a
	}
	if v > b {
		return b
	}
	return v
}

type OverviewInfo struct {
	Map    string  `json:"map"`
	Zoom   float64 `json:"zoom"`
	OX, OY float64 `json:"-"`
	Height int     `json:"-"`
}

// RenderOverview draws the map and returns the picture (1024x768) and its placement.
func RenderOverview(bsp string) (*image.RGBA, *OverviewInfo, error) {
	floors, spawns, err := readFloors(bsp)
	if err != nil {
		return nil, nil, err
	}
	const W, H, SS = 1024, 768, 2
	// bounds weighted by floor area, so small far-away rooms (spawn boxes, sky corridors)
	// don't shrink the real play area
	type wv struct{ v, w float64 }
	var xs, ys []wv
	var zs []float64
	// only floors near where players spawn count for the bounds (skips decoration far away)
	near := func(f floorPoly) bool {
		if len(spawns) == 0 {
			return true
		}
		mnx, mny, mxx, mxy := math.Inf(1), math.Inf(1), math.Inf(-1), math.Inf(-1)
		for _, s := range spawns {
			mnx, mny, mxx, mxy = math.Min(mnx, s[0]), math.Min(mny, s[1]), math.Max(mxx, s[0]), math.Max(mxy, s[1])
		}
		r := math.Max(1500, 0.75*math.Hypot(mxx-mnx, mxy-mny))
		var cx, cy float64
		for _, p := range f.pts {
			cx, cy = cx+p[0], cy+p[1]
		}
		cx, cy = cx/float64(len(f.pts)), cy/float64(len(f.pts))
		for _, s := range spawns {
			if math.Hypot(cx-s[0], cy-s[1]) < r {
				return true
			}
		}
		return false
	}
	for _, f := range floors {
		if !near(f) {
			continue
		}
		ar := 0.0
		n := len(f.pts)
		for i := 0; i < n; i++ {
			a, b := f.pts[i], f.pts[(i+1)%n]
			ar += a[0]*b[1] - b[0]*a[1]
		}
		ar = math.Abs(ar)/2 + 1
		w := ar / float64(n)
		for _, p := range f.pts {
			xs, ys = append(xs, wv{p[0], w}), append(ys, wv{p[1], w})
		}
		zs = append(zs, f.z)
	}
	if len(xs) == 0 {
		return nil, nil, errors.New("no floors near the spawns")
	}
	wpct := func(s []wv, lo, hi float64) (float64, float64) {
		sort.Slice(s, func(i, j int) bool { return s[i].v < s[j].v })
		tot := 0.0
		for _, e := range s {
			tot += e.w
		}
		a, b, acc := s[0].v, s[len(s)-1].v, 0.0
		got := false
		for _, e := range s {
			acc += e.w
			if !got && acc >= tot*lo {
				a, got = e.v, true
			}
			if acc >= tot*hi {
				b = e.v
				break
			}
		}
		return a, b
	}
	lx, hx := wpct(xs, .01, .99)
	ly, hy := wpct(ys, .01, .99)
	sort.Float64s(zs)
	zlo, zhi := pct(zs, .02), pct(zs, .98)
	for _, s := range spawns {
		if s[0] >= lx && s[0] <= hx && s[1] >= ly && s[1] <= hy {
			zlo = math.Min(zlo, s[2]-36)
		}
	}
	cx, cy := (lx+hx)/2, (ly+hy)/2
	wx, wy := (hx-lx)*1.06+64, (hy-ly)*1.06+64
	zoom := math.Floor(math.Min(8192/wy, 6144/wx)*100) / 100
	if zoom <= 0 {
		return nil, nil, errors.New("map too large")
	}
	upp := 8 / zoom
	zr := math.Max(64, zhi-zlo)
	bw, bh := W*SS, H*SS
	hb := make([]float64, bw*bh)
	for i := range hb {
		hb[i] = math.Inf(-1)
	}
	sort.Slice(floors, func(i, j int) bool { return floors[i].top < floors[j].top })
	for _, f := range floors {
		px := make([][2]float64, len(f.pts))
		for i, p := range f.pts { // ROTATED 0: left->right = +y -> -y, top->bottom = +x -> -x
			px[i] = [2]float64{((cy-p[1])/upp + W/2) * SS, ((cx-p[0])/upp + H/2) * SS}
		}
		fillPoly(hb, bw, bh, px, f.z)
	}
	inside := func(i int) bool { return !math.IsInf(hb[i], -1) }
	hz := func(x, y int) float64 {
		v := hb[clampi(y, 0, bh-1)*bw+clampi(x, 0, bw-1)]
		if math.IsInf(v, -1) {
			return zlo - 64
		}
		return v
	}
	edge := make([]float64, bw*bh)
	shadow := make([]float64, bw*bh)
	sh := 6 * SS
	for y := 0; y < bh; y++ {
		for x := 0; x < bw; x++ {
			h0 := hz(x, y)
			if math.Abs(h0-hz(x-1, y)) > 20 || math.Abs(h0-hz(x, y-1)) > 20 {
				edge[y*bw+x] = 1
			}
			if x >= sh && y >= sh && !math.IsInf(hb[(y-sh)*bw+x-sh], -1) && hb[(y-sh)*bw+x-sh]-h0 > 40 {
				shadow[y*bw+x] = 1
			}
		}
	}
	// thicken edges by one pixel
	e2 := make([]float64, len(edge))
	for y := 0; y < bh; y++ {
		for x := 0; x < bw; x++ {
			if edge[y*bw+x] > 0 {
				for dy := -1; dy <= 1; dy++ {
					for dx := -1; dx <= 1; dx++ {
						e2[clampi(y+dy, 0, bh-1)*bw+clampi(x+dx, 0, bw-1)] = 1
					}
				}
			}
		}
	}
	shadow = boxBlur(boxBlur(shadow, bw, bh, 2*SS), bw, bh, 2*SS)
	img := image.NewRGBA(image.Rect(0, 0, W, H))
	for y := 0; y < H; y++ {
		for x := 0; x < W; x++ {
			var acc [3]float64
			for sy := 0; sy < SS; sy++ {
				for sx := 0; sx < SS; sx++ {
					X, Y := x*SS+sx, y*SS+sy
					i := Y*bw + X
					var c [3]float64
					if !inside(i) {
						c = [3]float64{10, 10, 20}
					} else {
						c = rampColor((hb[i] - zlo) / zr)
						k := 1 - 0.35*shadow[i]
						if e2[i] > 0 {
							k *= 0.35
						}
						c = [3]float64{c[0] * k, c[1] * k, c[2] * k}
					}
					acc[0], acc[1], acc[2] = acc[0]+c[0], acc[1]+c[1], acc[2]+c[2]
				}
			}
			n := float64(SS * SS)
			img.SetRGBA(x, y, color.RGBA{uint8(acc[0] / n), uint8(acc[1] / n), uint8(acc[2] / n), 255})
		}
	}
	name := strings.TrimSuffix(filepath.Base(bsp), filepath.Ext(bsp))
	return img, &OverviewInfo{Map: name, Zoom: zoom, OX: cx, OY: cy, Height: int(zlo - 32)}, nil
}

func writeTGA(path string, img *image.RGBA) error {
	w, h := img.Bounds().Dx(), img.Bounds().Dy()
	b := make([]byte, 18+w*h*3)
	b[2] = 2 // uncompressed true colour
	binary.LittleEndian.PutUint16(b[12:], uint16(w))
	binary.LittleEndian.PutUint16(b[14:], uint16(h))
	b[16] = 24
	b[17] = 0x20 // top-left origin
	o := 18
	for y := 0; y < h; y++ {
		for x := 0; x < w; x++ {
			c := img.RGBAAt(x, y)
			b[o], b[o+1], b[o+2] = c.B, c.G, c.R
			o += 3
		}
	}
	return os.WriteFile(path, b, 0o644)
}

func overviewTxt(o *OverviewInfo) string {
	return strings.ReplaceAll(fmt.Sprintf(`// overview description file for %s.bsp (Happy Benji layout)

global
{
	ZOOM	%.2f
	ORIGIN	%.2f	%.2f	%d.00
	ROTATED	0
}

layer
{
	IMAGE	"overviews/%s.tga"
	HEIGHT	%d.00
}
`, o.Map, o.Zoom, o.OX, o.OY, o.Height, o.Map, o.Height), "\n", "\r\n")
}

func writePNG(path string, img image.Image) error {
	f, err := os.Create(path)
	if err != nil {
		return err
	}
	defer f.Close()
	return png.Encode(f, img)
}
