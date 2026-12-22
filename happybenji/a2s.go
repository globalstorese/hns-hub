package main

import (
	"bytes"
	"encoding/binary"
	"errors"
	"net"
	"strings"
	"sync"
	"time"
)

type ServerInfo struct {
	Addr       string `json:"addr"`
	Online     bool   `json:"online"`
	Name       string `json:"name"`
	Map        string `json:"map"`
	Players    int    `json:"players"`
	MaxPlayers int    `json:"maxPlayers"`
	Bots       int    `json:"bots"`
	Ping       int    `json:"ping"`
	Password   bool   `json:"password"`
}

type Player struct {
	Name  string  `json:"name"`
	Score int32   `json:"score"`
	Time  float32 `json:"time"`
}

var header = []byte{0xFF, 0xFF, 0xFF, 0xFF}

func udpRoundtrip(addr string, req []byte, timeout time.Duration) ([]byte, time.Duration, error) {
	c, err := net.DialTimeout("udp", addr, timeout)
	if err != nil {
		return nil, 0, err
	}
	defer c.Close()
	c.SetDeadline(time.Now().Add(timeout))
	start := time.Now()
	if _, err := c.Write(req); err != nil {
		return nil, 0, err
	}
	buf := make([]byte, 4096)
	n, err := c.Read(buf)
	if err != nil {
		return nil, 0, err
	}
	rtt := time.Since(start)
	b := buf[:n]
	// split packet (header -2): GoldSrc style, collect all parts
	if len(b) > 9 && binary.LittleEndian.Uint32(b[:4]) == 0xFFFFFFFE {
		id := binary.LittleEndian.Uint32(b[4:8])
		total := int(b[8] & 0x0F)
		parts := map[int][]byte{int(b[8] >> 4): append([]byte(nil), b[9:]...)}
		for len(parts) < total {
			n, err = c.Read(buf)
			if err != nil {
				return nil, 0, err
			}
			p := buf[:n]
			if len(p) > 9 && binary.LittleEndian.Uint32(p[4:8]) == id {
				parts[int(p[8]>>4)] = append([]byte(nil), p[9:]...)
			}
		}
		var all []byte
		for i := 0; i < total; i++ {
			all = append(all, parts[i]...)
		}
		b = all
	}
	return b, rtt, nil
}

type rd struct {
	b []byte
	i int
}

func (r *rd) u8() byte {
	if r.i >= len(r.b) {
		return 0
	}
	v := r.b[r.i]
	r.i++
	return v
}
func (r *rd) str() string {
	j := bytes.IndexByte(r.b[min(r.i, len(r.b)):], 0)
	if j < 0 {
		s := string(r.b[min(r.i, len(r.b)):])
		r.i = len(r.b)
		return s
	}
	s := string(r.b[r.i : r.i+j])
	r.i += j + 1
	return s
}
func (r *rd) i32() int32 {
	if r.i+4 > len(r.b) {
		r.i = len(r.b)
		return 0
	}
	v := int32(binary.LittleEndian.Uint32(r.b[r.i:]))
	r.i += 4
	return v
}
func (r *rd) f32() float32 {
	v := r.i32()
	return float32frombits(uint32(v))
}

func cleanName(s string) string {
	return strings.TrimSpace(strings.ToValidUTF8(s, ""))
}

func QueryInfo(addr string) ServerInfo {
	out := ServerInfo{Addr: addr}
	req := append(append([]byte{}, header...), []byte("TSource Engine Query\x00")...)
	var b []byte
	var rtt time.Duration
	var err error
	for try := 0; try < 3; try++ {
		b, rtt, err = udpRoundtrip(addr, req, 1500*time.Millisecond)
		if err != nil {
			return out
		}
		if len(b) >= 9 && b[4] == 'A' { // challenge
			req = append(append(append([]byte{}, header...), []byte("TSource Engine Query\x00")...), b[5:9]...)
			continue
		}
		break
	}
	if len(b) < 6 {
		return out
	}
	r := &rd{b: b, i: 5}
	switch b[4] {
	case 'I':
		r.u8() // protocol
		out.Name = cleanName(r.str())
		out.Map = r.str()
		r.str() // folder
		r.str() // game
		r.i += 2
		out.Players = int(r.u8())
		out.MaxPlayers = int(r.u8())
		out.Bots = int(r.u8())
		r.u8()
		r.u8()
		out.Password = r.u8() == 1
	case 'm':
		r.str() // address
		out.Name = cleanName(r.str())
		out.Map = r.str()
		r.str()
		r.str()
		out.Players = int(r.u8())
		out.MaxPlayers = int(r.u8())
		r.u8()
		r.u8()
		r.u8()
		out.Password = r.u8() == 1
	default:
		return out
	}
	out.Online = true
	out.Ping = int(rtt.Milliseconds())
	return out
}

func QueryPlayers(addr string) ([]Player, error) {
	req := append(append([]byte{}, header...), 'U', 0xFF, 0xFF, 0xFF, 0xFF)
	var b []byte
	var err error
	for try := 0; try < 3; try++ {
		b, _, err = udpRoundtrip(addr, req, 1500*time.Millisecond)
		if err != nil {
			return nil, err
		}
		if len(b) >= 9 && b[4] == 'A' {
			req = append(append(append([]byte{}, header...), 'U'), b[5:9]...)
			continue
		}
		break
	}
	if len(b) < 6 || b[4] != 'D' {
		return nil, errors.New("no player list")
	}
	r := &rd{b: b, i: 5}
	n := int(r.u8())
	ps := []Player{}
	for k := 0; k < n && r.i < len(r.b); k++ {
		r.u8()
		name := cleanName(r.str())
		sc := r.i32()
		t := r.f32()
		if name != "" {
			ps = append(ps, Player{Name: name, Score: sc, Time: t})
		}
	}
	return ps, nil
}

func QueryMany(addrs []string) []ServerInfo {
	out := make([]ServerInfo, len(addrs))
	var wg sync.WaitGroup
	for i, a := range addrs {
		wg.Add(1)
		go func(i int, a string) { defer wg.Done(); out[i] = QueryInfo(a) }(i, a)
	}
	wg.Wait()
	return out
}
