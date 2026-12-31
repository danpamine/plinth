package adapters

import (
	"fmt"
	"io"
	"slices"
	"strings"

	"github.com/BurntSushi/toml"

	"plinth/internal/app"
)

type rawLock struct {
	ToolVersion     string        `toml:"tool_version"`
	ManifestVersion string        `toml:"manifest_version"`
	Packs           []rawLockPack `toml:"pack"`
	Files           []rawLockFile `toml:"file"`
}

type rawLockPack struct {
	ID      string `toml:"id"`
	Version string `toml:"version"`
}

type rawLockFile struct {
	Path   string `toml:"path"`
	Class  string `toml:"class"`
	SHA256 string `toml:"sha256"`
}

type UnknownLockKeysError struct {
	Keys []string
}

func (e *UnknownLockKeysError) Error() string {
	return fmt.Sprintf("unknown lock.toml keys: %s", strings.Join(e.Keys, ", "))
}

func EncodeLock(w io.Writer, lock app.Lock) error {
	validated, err := app.NewLock(lock)
	if err != nil {
		return fmt.Errorf("validate lock.toml: %w", err)
	}
	raw := rawLock{
		ToolVersion:     validated.ToolVersion,
		ManifestVersion: validated.ManifestVersion,
		Packs:           toRawLockPacks(validated.Packs),
		Files:           toRawLockFiles(validated.Files),
	}
	if err := toml.NewEncoder(w).Encode(raw); err != nil {
		return fmt.Errorf("encode lock.toml: %w", err)
	}
	return nil
}

func DecodeLock(data []byte) (app.Lock, error) {
	var raw rawLock
	meta, err := toml.Decode(string(data), &raw)
	if err != nil {
		return app.Lock{}, fmt.Errorf("decode lock.toml: %w", err)
	}
	if unknown := unknownLockKeys(meta.Keys()); len(unknown) > 0 {
		return app.Lock{}, &UnknownLockKeysError{Keys: unknown}
	}
	lock, err := app.NewLock(app.Lock{
		ToolVersion:     raw.ToolVersion,
		ManifestVersion: raw.ManifestVersion,
		Packs:           fromRawLockPacks(raw.Packs),
		Files:           fromRawLockFiles(raw.Files),
	})
	if err != nil {
		return app.Lock{}, fmt.Errorf("validate lock.toml: %w", err)
	}
	return lock, nil
}

func toRawLockPacks(packs []app.LockPack) []rawLockPack {
	if len(packs) == 0 {
		return nil
	}
	raw := make([]rawLockPack, len(packs))
	for i, pack := range packs {
		raw[i] = rawLockPack{ID: pack.ID, Version: pack.Version}
	}
	return raw
}

func toRawLockFiles(files []app.LockFile) []rawLockFile {
	if len(files) == 0 {
		return nil
	}
	raw := make([]rawLockFile, len(files))
	for i, file := range files {
		raw[i] = rawLockFile{Path: file.Path, Class: string(file.Class), SHA256: file.SHA256}
	}
	return raw
}

func fromRawLockPacks(raw []rawLockPack) []app.LockPack {
	if len(raw) == 0 {
		return nil
	}
	packs := make([]app.LockPack, len(raw))
	for i, pack := range raw {
		packs[i] = app.LockPack{ID: pack.ID, Version: pack.Version}
	}
	return packs
}

func fromRawLockFiles(raw []rawLockFile) []app.LockFile {
	if len(raw) == 0 {
		return nil
	}
	files := make([]app.LockFile, len(raw))
	for i, file := range raw {
		files[i] = app.LockFile{Path: file.Path, Class: app.FileClass(file.Class), SHA256: file.SHA256}
	}
	return files
}

func unknownLockKeys(keys []toml.Key) []string {
	var unknown []string
	for _, key := range keys {
		if !isAllowedLockKey(key) {
			unknown = append(unknown, key.String())
		}
	}
	slices.Sort(unknown)
	return unknown
}

func isAllowedLockKey(key toml.Key) bool {
	switch key[0] {
	case "tool_version", "manifest_version":
		return len(key) == 1
	case "pack":
		return len(key) == 1 || (len(key) == 2 && (key[1] == "id" || key[1] == "version"))
	case "file":
		return len(key) == 1 || (len(key) == 2 && (key[1] == "path" || key[1] == "class" || key[1] == "sha256"))
	default:
		return false
	}
}
