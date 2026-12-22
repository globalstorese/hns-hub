package main

import (
	"encoding/binary"
	"errors"
	"math"
	"os"
	"strings"
)

// GoldSrc .dem reader: the per-frame movement the client recorded.
type DemoFrame struct {
	Time      float32 // demo time
	FrameTime float32 // client frame time (s)
	Msec      byte    // usercmd msec
	OnGround  bool
	Buttons   uint16     // IN_* bits
	Vel       [3]float32 // simvel
	Org       [3]float32 // simorg
}

type Demo struct {
	Map    string
	Frames []DemoFrame
}

const (
	IN_JUMP      = 1 << 1
	IN_DUCK      = 1 << 2
	IN_FORWARD   = 1 << 3
	IN_BACK      = 1 << 4
	IN_MOVELEFT  = 1 << 9
	IN_MOVERIGHT = 1 << 10
)

func f32at(b []byte, o int) float32 { return math.Float32frombits(binary.LittleEndian.Uint32(b[o:])) }
func i32at(b []byte, o int) int32   { return int32(binary.LittleEndian.Uint32(b[o:])) }

func ReadDemo(path string) (*Demo, error) {
	b, err := os.ReadFile(path)
	if err != nil {
		return nil, err
	}
	return ParseDemo(b)
}

func ParseDemo(b []byte) (*Demo, error) {
	if len(b) < 544 || string(b[:6]) != "HLDEMO" {
		return nil, errors.New("not a CS 1.6 demo")
	}
	d := &Demo{Map: strings.TrimRight(string(b[16:16+260]), "\x00")}
	if i := strings.IndexByte(d.Map, 0); i >= 0 {
		d.Map = d.Map[:i]
	}
	dirOff := int(i32at(b, 540))
	var starts []int
	if dirOff > 0 && dirOff+4 <= len(b) {
		n := int(i32at(b, dirOff))
		for k := 0; k < n && k < 64; k++ {
			e := dirOff + 4 + k*92
			if e+92 > len(b) {
				break
			}
			if off := int(i32at(b, e+84)); off > 0 && off < len(b) {
				starts = append(starts, off)
			}
		}
	}
	if len(starts) == 0 { // demo still being recorded, or cut off: read segment after segment
		for p := 544; p > 0 && p < len(b); {
			p = parseSegment(b, p, d)
		}
		return d, nil
	}
	for _, p := range starts {
		parseSegment(b, p, d)
	}
	return d, nil
}

// parseSegment reads frames from p; returns where the next segment starts, or -1 at the end of the data.
func parseSegment(b []byte, p int, d *Demo) int {
	need := func(n int) bool { return p+n <= len(b) }
	for need(9) {
		typ := b[p]
		t := f32at(b, p+1)
		p += 9
		switch typ {
		case 0, 1:
			if !need(468) {
				return -1
			}
			rp := p + 4 // ref_params
			uc := p + 4 + 232
			f := DemoFrame{Time: t}
			f.FrameTime = f32at(b, rp+60)
			f.OnGround = i32at(b, rp+80) != 0
			for j := 0; j < 3; j++ {
				f.Vel[j] = f32at(b, rp+88+j*4)
				f.Org[j] = f32at(b, rp+100+j*4)
			}
			f.Msec = b[uc+2]
			f.Buttons = binary.LittleEndian.Uint16(b[uc+30:])
			if typ == 1 {
				d.Frames = append(d.Frames, f)
			}
			n := int(i32at(b, p+464))
			if n < 0 || !need(468+n) {
				return -1
			}
			p += 468 + n
		case 2:
		case 3:
			p += 64
		case 4:
			p += 32
		case 5:
			return p
		case 6:
			p += 84
		case 7:
			p += 8
		case 8:
			if !need(8) {
				return -1
			}
			n := int(i32at(b, p+4))
			if n < 0 {
				return -1
			}
			p += 8 + n + 16
		case 9:
			if !need(4) {
				return -1
			}
			n := int(i32at(b, p))
			if n < 0 {
				return -1
			}
			p += 4 + n
		default:
			return -1
		}
	}
	return -1
}
