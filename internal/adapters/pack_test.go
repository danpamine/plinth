package adapters_test

import (
	"errors"
	"maps"
	"slices"
	"strings"
	"testing"

	"plinth/internal/adapters"
	"plinth/internal/app"
)

func TestDecodePackParsesValidTOML(t *testing.T) {
	input := `
id = "api-go"
kind = "api"
requires = ["core"]
placeholders = ["project_name", "owner"]
default_class = "managed"
executable = ["hooks/pre-commit"]
empty_dirs = ["specs/archive"]

[files]
"hooks/pre-commit" = "protected"
"go.mod" = "managed"
".gitignore" = "owned"
`
	pack, err := adapters.DecodePack([]byte(input))
	if err != nil {
		t.Fatalf("DecodePack() unexpected error: %v", err)
	}
	if pack.ID != "api-go" || pack.Kind != "api" || pack.DefaultClass != app.ClassManaged {
		t.Fatalf("unexpected pack header: %+v", pack)
	}
	if !slices.Equal(pack.Requires, []string{"core"}) {
		t.Fatalf("Requires = %v", pack.Requires)
	}
	if !slices.Equal(pack.Placeholders, []string{"project_name", "owner"}) {
		t.Fatalf("Placeholders = %v", pack.Placeholders)
	}
	wantFiles := map[string]app.FileClass{
		"hooks/pre-commit": app.ClassProtected,
		"go.mod":           app.ClassManaged,
		".gitignore":       app.ClassOwned,
	}
	if !maps.Equal(pack.Files, wantFiles) {
		t.Fatalf("Files = %v, want %v", pack.Files, wantFiles)
	}
	if !slices.Equal(pack.Executable, []string{"hooks/pre-commit"}) {
		t.Fatalf("Executable = %v", pack.Executable)
	}
	if !slices.Equal(pack.EmptyDirs, []string{"specs/archive"}) {
		t.Fatalf("EmptyDirs = %v", pack.EmptyDirs)
	}
}

func TestDecodePackRejectsUnknownKeys(t *testing.T) {
	tests := []struct {
		name  string
		input string
		keys  []string
	}{
		{
			"top level extra key",
			`
id = "core"
kind = "core"
default_class = "managed"
extra = "nope"
`,
			[]string{"extra"},
		},
		{
			"out of scope version and notes",
			`
id = "core"
kind = "core"
default_class = "managed"
version = "0.1.0"
notes = "later"
`,
			[]string{"notes", "version"},
		},
		{
			"unknown table",
			`
id = "core"
kind = "core"
default_class = "managed"

[custom]
flag = true
`,
			[]string{"custom", "custom.flag"},
		},
		{
			"wrong case top level keys",
			`
ID = "core"
Kind = "core"
default_class = "managed"
`,
			[]string{"ID", "Kind"},
		},
		{
			"wrong case files table",
			`
id = "core"
kind = "core"
default_class = "managed"

[Files]
"README.md" = "owned"
`,
			[]string{"Files", `Files."README.md"`},
		},
	}
	for _, tc := range tests {
		t.Run(tc.name, func(t *testing.T) {
			_, err := adapters.DecodePack([]byte(tc.input))
			if err == nil {
				t.Fatalf("expected error for unknown keys %v", tc.keys)
			}
			var got *adapters.UnknownKeysError
			if !errors.As(err, &got) {
				t.Fatalf("expected *adapters.UnknownKeysError, got %T: %v", err, err)
			}
			if !slices.Equal(got.Keys, tc.keys) {
				t.Fatalf("Keys = %v, want %v", got.Keys, tc.keys)
			}
			msg := got.Error()
			for _, key := range tc.keys {
				if !strings.Contains(msg, key) {
					t.Fatalf("error message %q does not name key %q", msg, key)
				}
			}
		})
	}
}

func TestDecodePackRejectsMalformedTOML(t *testing.T) {
	for _, input := range []string{
		`id = [unclosed`,
		`id = 42`,
		"[files]\ngo.mod = \"managed\"\n",
	} {
		if _, err := adapters.DecodePack([]byte(input)); err == nil {
			t.Errorf("expected error for malformed TOML %q", input)
		}
	}
}

func TestDecodePackPropagatesDomainValidationError(t *testing.T) {
	input := `
kind = "core"
default_class = "managed"
`
	_, err := adapters.DecodePack([]byte(input))
	var got *app.ValidationError
	if !errors.As(err, &got) {
		t.Fatalf("expected *app.ValidationError, got %T: %v", err, err)
	}
	if got.Field != "id" {
		t.Fatalf("Field = %q, want id", got.Field)
	}
}
