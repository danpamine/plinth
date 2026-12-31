package adapters_test

import (
	"errors"
	"io/fs"
	"slices"
	"strings"
	"testing"
	"testing/fstest"

	"plinth/internal/adapters"
	"plinth/internal/app"
)

func TestDecodeManifestValidTOML(t *testing.T) {
	binSum := strings.Repeat("a", 64)
	archiveSum := strings.Repeat("b", 64)
	input := `
version = "0.1.0"

[languages]
go = "1.27.5"

[tools.rumdl]
version = "0.3.10"

[tools.rumdl.archive]
x86_64-unknown-linux-gnu = "` + archiveSum + `"

[tools.rumdl.sha256]
x86_64-unknown-linux-gnu = "` + binSum + `"
`
	manifest, err := adapters.DecodeManifest([]byte(input))
	if err != nil {
		t.Fatalf("DecodeManifest() unexpected error: %v", err)
	}
	if manifest.Version != "0.1.0" {
		t.Fatalf("Version = %q, want 0.1.0", manifest.Version)
	}
	langVersion, ok := manifest.LanguageVersion("go")
	if !ok || langVersion != "1.27.5" {
		t.Fatalf("LanguageVersion(go) = (%q, %v), want (1.27.5, true)", langVersion, ok)
	}
	toolVersion, ok := manifest.ToolVersion("rumdl")
	if !ok || toolVersion != "0.3.10" {
		t.Fatalf("ToolVersion(rumdl) = (%q, %v), want (0.3.10, true)", toolVersion, ok)
	}
	gotArchive, ok := manifest.ToolArchiveSHA256("rumdl", app.PlatformLinuxX8664)
	if !ok || gotArchive != archiveSum {
		t.Fatalf("ToolArchiveSHA256(rumdl) = (%q, %v), want (%q, true)", gotArchive, ok, archiveSum)
	}
	gotSum, ok := manifest.ToolSHA256("rumdl", app.PlatformLinuxX8664)
	if !ok || gotSum != binSum {
		t.Fatalf("ToolSHA256(rumdl) = (%q, %v), want (%q, true)", gotSum, ok, binSum)
	}
}

func TestDecodeManifestRejectsUnknownKeys(t *testing.T) {
	sum := strings.Repeat("a", 64)
	tests := []struct {
		name  string
		input string
		keys  []string
	}{
		{
			"extra top level key",
			`
version = "0.1.0"
extra = true
`,
			[]string{"extra"},
		},
		{
			"wrong case top level key",
			`
Version = "0.1.0"
`,
			[]string{"Version"},
		},
		{
			"unknown table",
			`
version = "0.1.0"

[custom]
flag = true
`,
			[]string{"custom", "custom.flag"},
		},
		{
			"extra tool field",
			`
version = "0.1.0"

[tools.rumdl]
version = "0.3.10"
source = "checksum-file"

[tools.rumdl.sha256]
x86_64-unknown-linux-gnu = "` + sum + `"
`,
			[]string{"tools.rumdl.source"},
		},
	}

	for _, tc := range tests {
		t.Run(tc.name, func(t *testing.T) {
			_, err := adapters.DecodeManifest([]byte(tc.input))
			var got *adapters.UnknownManifestKeysError
			if !errors.As(err, &got) {
				t.Fatalf("expected *adapters.UnknownManifestKeysError, got %T: %v", err, err)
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

func TestDecodeManifestRejectsMalformedTOML(t *testing.T) {
	sum := strings.Repeat("a", 64)
	for _, input := range []string{
		`version = [unclosed`,
		`version = 42`,
		"[languages]\ngo = 123\n",
		"[languages.go]\npatch = \"1.27.5\"\n",
		"[tools.rumdl]\nsha256 = \"bad\"\n",
		"[tools.rumdl]\narchive = \"bad\"\n",
		"[tools.rumdl]\nversion = \"0.3.10\"\n[tools.rumdl.sha256.x86_64-unknown-linux-gnu]\narchive = \"" + sum + "\"\n",
	} {
		if _, err := adapters.DecodeManifest([]byte(input)); err == nil {
			t.Errorf("expected error for malformed TOML %q", input)
		}
	}
}

func TestDecodeManifestPropagatesValidationError(t *testing.T) {
	input := `
version = "0.1.0"

[tools.rumdl]
version = "0.3.10"
`
	_, err := adapters.DecodeManifest([]byte(input))
	var got *app.ValidationError
	if !errors.As(err, &got) {
		t.Fatalf("expected *app.ValidationError, got %T: %v", err, err)
	}
	wantField := "tools.rumdl.sha256." + app.PlatformLinuxX8664
	if got.Field != wantField {
		t.Fatalf("Field = %q, want %q", got.Field, wantField)
	}
}

func TestLoadManifestFromFS(t *testing.T) {
	t.Run("missing file returns wrapped not exist error", func(t *testing.T) {
		_, err := adapters.LoadManifest(fstest.MapFS{})
		if !errors.Is(err, fs.ErrNotExist) {
			t.Fatalf("expected fs.ErrNotExist, got %v", err)
		}
	})

	t.Run("loads valid versions.toml", func(t *testing.T) {
		fsys := fstest.MapFS{
			"versions.toml": &fstest.MapFile{
				Data: []byte("version = \"0.1.0\"\n\n[languages]\ngo = \"1.27.5\"\n"),
			},
		}
		manifest, err := adapters.LoadManifest(fsys)
		if err != nil {
			t.Fatalf("LoadManifest() unexpected error: %v", err)
		}
		langVersion, ok := manifest.LanguageVersion("go")
		if !ok || langVersion != "1.27.5" {
			t.Fatalf("LanguageVersion(go) = (%q, %v), want (1.27.5, true)", langVersion, ok)
		}
	})
}

func TestLoadEmbeddedManifestLoadsMinimalVersionsTOML(t *testing.T) {
	manifest, err := adapters.LoadEmbeddedManifest()
	if err != nil {
		t.Fatalf("LoadEmbeddedManifest() unexpected error: %v", err)
	}
	if manifest.Version == "" {
		t.Fatal("embedded manifest version must not be empty")
	}
	goVersion, ok := manifest.LanguageVersion("go")
	if !ok || goVersion != "1.27.5" {
		t.Fatalf("LanguageVersion(go) = (%q, %v), want (1.27.5, true)", goVersion, ok)
	}
	rumdlVersion, ok := manifest.ToolVersion("rumdl")
	if !ok || rumdlVersion != "0.3.10" {
		t.Fatalf("ToolVersion(rumdl) = (%q, %v), want (0.3.10, true)", rumdlVersion, ok)
	}
	wantArchive := "21d03418add1dee37337fab0efd956db6797454c28626978d104219b946616fd"
	archiveSum, ok := manifest.ToolArchiveSHA256("rumdl", app.PlatformLinuxX8664)
	if !ok || archiveSum != wantArchive {
		t.Fatalf("ToolArchiveSHA256(rumdl) = (%q, %v), want (%q, true)", archiveSum, ok, wantArchive)
	}
	wantBinary := "e78d9d4c761b5c724c6cb94b0249bccedfa4c6edaf3abb8bbc9abb12041e8e91"
	sum, ok := manifest.ToolSHA256("rumdl", app.PlatformLinuxX8664)
	if !ok || sum != wantBinary {
		t.Fatalf("ToolSHA256(rumdl) = (%q, %v), want (%q, true)", sum, ok, wantBinary)
	}
}
