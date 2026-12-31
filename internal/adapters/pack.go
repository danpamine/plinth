package adapters

import (
	"fmt"
	"slices"
	"strings"

	"github.com/BurntSushi/toml"

	"plinth/internal/app"
)

type rawPack struct {
	ID           string            `toml:"id"`
	Kind         string            `toml:"kind"`
	Requires     []string          `toml:"requires"`
	Placeholders []string          `toml:"placeholders"`
	DefaultClass string            `toml:"default_class"`
	Files        map[string]string `toml:"files"`
	Executable   []string          `toml:"executable"`
	EmptyDirs    []string          `toml:"empty_dirs"`
}

type UnknownKeysError struct {
	Keys []string
}

func (e *UnknownKeysError) Error() string {
	return fmt.Sprintf("unknown pack.toml keys: %s", strings.Join(e.Keys, ", "))
}

func DecodePack(data []byte) (app.Pack, error) {
	var raw rawPack
	meta, err := toml.Decode(string(data), &raw)
	if err != nil {
		return app.Pack{}, fmt.Errorf("decode pack.toml: %w", err)
	}
	if undecoded := meta.Undecoded(); len(undecoded) > 0 {
		keys := make([]string, len(undecoded))
		for i, key := range undecoded {
			keys[i] = key.String()
		}
		slices.Sort(keys)
		return app.Pack{}, &UnknownKeysError{Keys: keys}
	}
	pack, err := app.NewPack(app.PackSpec{
		ID:           raw.ID,
		Kind:         raw.Kind,
		Requires:     raw.Requires,
		Placeholders: raw.Placeholders,
		DefaultClass: raw.DefaultClass,
		Files:        raw.Files,
		Executable:   raw.Executable,
		EmptyDirs:    raw.EmptyDirs,
	})
	if err != nil {
		return app.Pack{}, fmt.Errorf("validate pack.toml: %w", err)
	}
	return pack, nil
}
