package main

import (
	"crypto/sha256"
	"encoding/hex"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net/http"
	"os"
	"path/filepath"
	"regexp"
	"strings"
	"time"
)

const skinBase = "https://kaytos.xyz/files/skins/"

type SkinFile struct {
	Name   string `json:"name"`
	Sha256 string `json:"sha256"`
	Size   int64  `json:"size"`
}

type SkinSet struct {
	Key        string     `json:"key"`
	Name       string     `json:"name"`
	Group      string     `json:"group"`
	Files      []SkinFile `json:"files"`
	Downloaded bool       `json:"downloaded"`
}

type SkinIndex struct {
	Version int       `json:"version"`
	Sets    []SkinSet `json:"sets"`
}

var keyRe = regexp.MustCompile(`^[a-z0-9_-]{1,40}$`)
var mdlNameRe = regexp.MustCompile(`^v_[a-z0-9_]+\.mdl$`)

var httpc = &http.Client{Timeout: 60 * time.Second}

func (a *App) skinDir(key string) string { return filepath.Join(a.Data, "skins", key) }

func fetch(url string) ([]byte, error) {
	r, err := httpc.Get(url)
	if err != nil {
		return nil, err
	}
	defer r.Body.Close()
	if r.StatusCode != 200 {
		return nil, fmt.Errorf("%s: %s", url, r.Status)
	}
	return io.ReadAll(io.LimitReader(r.Body, 64<<20))
}

func (a *App) SkinIndex() (*SkinIndex, error) {
	cache := filepath.Join(a.Data, "skins", "index.json")
	b, err := fetch(skinBase + "index.json")
	if err == nil {
		os.MkdirAll(filepath.Dir(cache), 0o755)
		os.WriteFile(cache, b, 0o644)
	} else if b, err = os.ReadFile(cache); err != nil {
		return nil, errors.New("could not load the skin list. Check your internet")
	}
	var idx SkinIndex
	if err := json.Unmarshal(b, &idx); err != nil {
		return nil, err
	}
	ok := idx.Sets[:0]
	for _, s := range idx.Sets {
		if !keyRe.MatchString(s.Key) {
			continue
		}
		s.Downloaded = a.skinComplete(s)
		ok = append(ok, s)
	}
	idx.Sets = ok
	return &idx, nil
}

func fileSha(p string) string {
	f, err := os.Open(p)
	if err != nil {
		return ""
	}
	defer f.Close()
	h := sha256.New()
	io.Copy(h, f)
	return hex.EncodeToString(h.Sum(nil))
}

func (a *App) skinComplete(s SkinSet) bool {
	for _, f := range s.Files {
		st, err := os.Stat(filepath.Join(a.skinDir(s.Key), f.Name))
		if err != nil || st.Size() != f.Size {
			return false
		}
	}
	return len(s.Files) > 0
}

func (a *App) downloadSkin(s SkinSet) error {
	dir := a.skinDir(s.Key)
	os.MkdirAll(dir, 0o755)
	for _, f := range s.Files {
		if !mdlNameRe.MatchString(f.Name) {
			return fmt.Errorf("bad file in set")
		}
		p := filepath.Join(dir, f.Name)
		if fileSha(p) == f.Sha256 {
			continue
		}
		b, err := fetch(skinBase + s.Key + "/" + f.Name)
		if err != nil {
			return err
		}
		sum := sha256.Sum256(b)
		if hex.EncodeToString(sum[:]) != f.Sha256 {
			return fmt.Errorf("%s did not download correctly, try again", f.Name)
		}
		if err := os.WriteFile(p+".tmp", b, 0o644); err != nil {
			return err
		}
		if err := os.Rename(p+".tmp", p); err != nil {
			return err
		}
	}
	return nil
}

// UseSkin downloads a set if needed, then rebuilds the game's view models.
func (a *App) UseSkin(key string) error {
	if key != "" {
		if !keyRe.MatchString(key) {
			return fmt.Errorf("unknown set")
		}
		idx, err := a.SkinIndex()
		if err != nil {
			return err
		}
		var set *SkinSet
		for i := range idx.Sets {
			if idx.Sets[i].Key == key {
				set = &idx.Sets[i]
			}
		}
		if set == nil {
			return fmt.Errorf("unknown set")
		}
		if err := a.downloadSkin(*set); err != nil {
			return err
		}
	}
	prev := a.Settings.Skin
	a.Settings.Skin = key
	if _, err := a.rebuildModels(); err != nil {
		a.Settings.Skin = prev
		return err
	}
	return a.save()
}

// cached preview pictures, served to the window from the local server
func (a *App) skinPreview(w http.ResponseWriter, r *http.Request) {
	key := strings.TrimSuffix(strings.TrimPrefix(r.URL.Path, "/skinimg/"), ".jpg")
	if !keyRe.MatchString(key) {
		http.NotFound(w, r)
		return
	}
	p := filepath.Join(a.skinDir(key), "preview.jpg")
	if _, err := os.Stat(p); err != nil {
		b, err := fetch(skinBase + key + "/preview.jpg")
		if err != nil || len(b) < 100 || b[0] != 0xFF || b[1] != 0xD8 {
			http.NotFound(w, r)
			return
		}
		os.MkdirAll(filepath.Dir(p), 0o755)
		os.WriteFile(p, b, 0o644)
	}
	w.Header().Set("Content-Type", "image/jpeg")
	w.Header().Set("Cache-Control", "max-age=86400")
	http.ServeFile(w, r, p)
}
