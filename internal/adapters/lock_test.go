package adapters_test

import (
	"bytes"
	"crypto/sha256"
	"encoding/hex"
	"errors"
	"reflect"
	"slices"
	"strings"
	"testing"

	"plinth/internal/adapters"
	"plinth/internal/app"
)

type failingWriter struct {
	err error
}

func (f failingWriter) Write(_ []byte) (int, error) {
	return 0, f.err
}

func testSHA256(s string) string {
	sum := sha256.Sum256([]byte(s))
	return hex.EncodeToString(sum[:])
}

func TestLockRoundTripIsEqual(t *testing.T) {
	tests := []struct {
		name string
		lock app.Lock
	}{
		{
			"populated lock",
			app.Lock{
				ToolVersion:     "0.1.0",
				ManifestVersion: "0.2.0",
				Packs: []app.LockPack{
					{ID: "api-go", Version: "0.3.0"},
					{ID: "core", Version: "0.1.0"},
				},
				Files: []app.LockFile{
					{Path: "AGENTS.md", Class: app.ClassProtected, SHA256: testSHA256("rules\n")},
					{Path: "Makefile", Class: app.ClassManaged, SHA256: testSHA256("all:\n")},
					{Path: "apps/api/main.go", Class: app.ClassOwned, SHA256: testSHA256("package main\n")},
				},
			},
		},
		{
			"empty packs and files",
			app.Lock{
				ToolVersion:     "0.1.0",
				ManifestVersion: "0.1.0",
			},
		},
	}

	for _, tc := range tests {
		t.Run(tc.name, func(t *testing.T) {
			var buf bytes.Buffer
			if err := adapters.EncodeLock(&buf, tc.lock); err != nil {
				t.Fatalf("EncodeLock() unexpected error: %v", err)
			}
			got, err := adapters.DecodeLock(buf.Bytes())
			if err != nil {
				t.Fatalf("DecodeLock() unexpected error: %v", err)
			}
			if !reflect.DeepEqual(got, tc.lock) {
				t.Fatalf("round-trip lock = %+v, want %+v", got, tc.lock)
			}
		})
	}
}

func TestEncodeLockErrors(t *testing.T) {
	t.Run("invalid lock rejected", func(t *testing.T) {
		var buf bytes.Buffer
		err := adapters.EncodeLock(&buf, app.Lock{ManifestVersion: "0.1.0"})
		var got *app.ValidationError
		if !errors.As(err, &got) {
			t.Fatalf("expected *app.ValidationError, got %T: %v", err, err)
		}
		if got.Field != "tool_version" {
			t.Fatalf("Field = %q, want tool_version", got.Field)
		}
	})

	t.Run("write failure wrapped", func(t *testing.T) {
		writeErr := errors.New("disk full")
		err := adapters.EncodeLock(failingWriter{err: writeErr}, app.Lock{
			ToolVersion:     "0.1.0",
			ManifestVersion: "0.1.0",
		})
		if !errors.Is(err, writeErr) {
			t.Fatalf("expected wrapped write error %v, got %v", writeErr, err)
		}
	})
}

func TestDecodeLockRejectsUnknownKeys(t *testing.T) {
	hash := testSHA256("hello\n")
	tests := []struct {
		name  string
		input string
		keys  []string
	}{
		{
			"extra top level key",
			`
tool_version = "0.1.0"
manifest_version = "0.1.0"
extra = true
`,
			[]string{"extra"},
		},
		{
			"extra pack key",
			`
tool_version = "0.1.0"
manifest_version = "0.1.0"

[[pack]]
id = "core"
version = "0.1.0"
extra = "nope"
`,
			[]string{"pack.extra"},
		},
		{
			"extra file key",
			`
tool_version = "0.1.0"
manifest_version = "0.1.0"

[[file]]
path = "README.md"
class = "owned"
sha256 = "` + hash + `"
mode = 644
`,
			[]string{"file.mode"},
		},
		{
			"unknown table",
			`
tool_version = "0.1.0"
manifest_version = "0.1.0"

[custom]
flag = true
`,
			[]string{"custom", "custom.flag"},
		},
		{
			"wrong case top level key",
			`
Tool_Version = "0.1.0"
manifest_version = "0.1.0"
`,
			[]string{"Tool_Version"},
		},
	}

	for _, tc := range tests {
		t.Run(tc.name, func(t *testing.T) {
			_, err := adapters.DecodeLock([]byte(tc.input))
			if err == nil {
				t.Fatalf("expected error for unknown keys %v", tc.keys)
			}
			var got *adapters.UnknownLockKeysError
			if !errors.As(err, &got) {
				t.Fatalf("expected *adapters.UnknownLockKeysError, got %T: %v", err, err)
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

func TestDecodeLockRejectsMalformedTOML(t *testing.T) {
	for _, input := range []string{
		`tool_version = [unclosed`,
		`tool_version = 42`,
		"[[file]]\npath = 123\n",
	} {
		if _, err := adapters.DecodeLock([]byte(input)); err == nil {
			t.Errorf("expected error for malformed TOML %q", input)
		}
	}
}

func TestDecodeLockPropagatesDomainValidationError(t *testing.T) {
	input := `
manifest_version = "0.1.0"
`
	_, err := adapters.DecodeLock([]byte(input))
	var got *app.ValidationError
	if !errors.As(err, &got) {
		t.Fatalf("expected *app.ValidationError, got %T: %v", err, err)
	}
	if got.Field != "tool_version" {
		t.Fatalf("Field = %q, want tool_version", got.Field)
	}
}
