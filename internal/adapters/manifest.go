package adapters

import (
	"embed"
	"fmt"
	"io/fs"
	"maps"
	"slices"
	"strings"

	"github.com/BurntSushi/toml"

	"plinth/internal/app"
)

//go:embed versions.toml
var embeddedManifest embed.FS

type rawManifest struct {
	Version   string                 `toml:"version"`
	Languages map[string]string      `toml:"languages"`
	Tools     map[string]rawToolInfo `toml:"tools"`
}

type rawToolInfo struct {
	Version string            `toml:"version"`
	Archive map[string]string `toml:"archive"`
	SHA256  map[string]string `toml:"sha256"`
}

type UnknownManifestKeysError struct {
	Keys []string
}

func (e *UnknownManifestKeysError) Error() string {
	return fmt.Sprintf("unknown versions.toml keys: %s", strings.Join(e.Keys, ", "))
}

func DecodeManifest(data []byte) (app.Manifest, error) {
	var raw rawManifest
	meta, err := toml.Decode(string(data), &raw)
	if err != nil {
		return app.Manifest{}, fmt.Errorf("decode versions.toml: %w", err)
	}
	if unknown := unknownManifestKeys(meta.Keys()); len(unknown) > 0 {
		return app.Manifest{}, &UnknownManifestKeysError{Keys: unknown}
	}
	manifest, err := app.NewManifest(app.Manifest{
		Version:   raw.Version,
		Languages: raw.Languages,
		Tools:     fromRawTools(raw.Tools),
	})
	if err != nil {
		return app.Manifest{}, fmt.Errorf("validate versions.toml: %w", err)
	}
	return manifest, nil
}

func LoadManifest(fsys fs.FS) (app.Manifest, error) {
	data, err := fs.ReadFile(fsys, "versions.toml")
	if err != nil {
		return app.Manifest{}, fmt.Errorf("read versions.toml: %w", err)
	}
	return DecodeManifest(data)
}

func LoadEmbeddedManifest() (app.Manifest, error) {
	return LoadManifest(embeddedManifest)
}

func fromRawTools(raw map[string]rawToolInfo) map[string]app.ToolEntry {
	if len(raw) == 0 {
		return nil
	}
	tools := make(map[string]app.ToolEntry, len(raw))
	for _, name := range slices.Sorted(maps.Keys(raw)) {
		entry := raw[name]
		tools[name] = app.ToolEntry{
			Version: entry.Version,
			Archive: entry.Archive,
			SHA256:  entry.SHA256,
		}
	}
	return tools
}

func unknownManifestKeys(keys []toml.Key) []string {
	var unknown []string
	for _, key := range keys {
		if !isAllowedManifestKey(key) {
			unknown = append(unknown, key.String())
		}
	}
	slices.Sort(unknown)
	return unknown
}

func isAllowedManifestKey(key toml.Key) bool {
	switch key[0] {
	case "version":
		return len(key) == 1
	case "languages":
		return len(key) <= 2
	case "tools":
		if len(key) <= 2 {
			return true
		}
		if len(key) == 3 {
			return key[2] == "version" || key[2] == "sha256" || key[2] == "archive"
		}
		return len(key) == 4 && (key[2] == "sha256" || key[2] == "archive")
	default:
		return false
	}
}
