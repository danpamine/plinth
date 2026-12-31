package app_test

import (
	"errors"
	"strings"
	"testing"

	"plinth/internal/app"
)

func TestSupportedPlatformsDelegatesToDomain(t *testing.T) {
	platforms := app.SupportedPlatforms()
	if len(platforms) != 1 || platforms[0] != app.PlatformLinuxX8664 {
		t.Fatalf("SupportedPlatforms() = %v, want [%s]", platforms, app.PlatformLinuxX8664)
	}
}

func TestNewManifestDelegatesToDomain(t *testing.T) {
	manifest, err := app.NewManifest(app.Manifest{
		Version:   "0.1.0",
		Languages: map[string]string{"go": "1.27.5"},
		Tools: map[string]app.ToolEntry{
			"rumdl": {
				Version: "0.3.10",
				SHA256: map[string]string{
					app.PlatformLinuxX8664: strings.Repeat("a", 64),
				},
			},
		},
	})
	if err != nil {
		t.Fatalf("NewManifest() unexpected error: %v", err)
	}
	version, ok := manifest.ToolVersion("rumdl")
	if !ok || version != "0.3.10" {
		t.Fatalf("ToolVersion(rumdl) = (%q, %v), want (0.3.10, true)", version, ok)
	}
}

func TestNewManifestWrapsDomainValidationError(t *testing.T) {
	_, err := app.NewManifest(app.Manifest{})
	var got *app.ValidationError
	if !errors.As(err, &got) {
		t.Fatalf("expected *app.ValidationError, got %T: %v", err, err)
	}
	if got.Field != "version" {
		t.Fatalf("Field = %q, want version", got.Field)
	}
}

func TestCheckPackVersionLiteralsDelegatesToDomain(t *testing.T) {
	err := app.CheckPackVersionLiterals([]app.PackFile{
		{Path: "go.mod.tmpl", Content: []byte("go <% .go_version %>\n")},
	})
	if err != nil {
		t.Fatalf("CheckPackVersionLiterals() unexpected error: %v", err)
	}
}

func TestCheckPackVersionLiteralsWrapsDomainError(t *testing.T) {
	err := app.CheckPackVersionLiterals([]app.PackFile{
		{Path: "go.mod.tmpl", Content: []byte("go 1.27.5\n")},
	})
	var got *app.VersionLiteralError
	if !errors.As(err, &got) {
		t.Fatalf("expected *app.VersionLiteralError, got %T: %v", err, err)
	}
	if got.Literal != "1.27.5" {
		t.Fatalf("Literal = %q, want 1.27.5", got.Literal)
	}
}
