package domain_test

import (
	"errors"
	"strings"
	"testing"

	"plinth/internal/domain"
)

func validToolSHA256(seed byte) string {
	return strings.Repeat(string(seed), 64)
}

func validManifest() domain.Manifest {
	return domain.Manifest{
		Version: "0.1.0",
		Languages: map[string]string{
			"go": "1.27.5",
		},
		Tools: map[string]domain.ToolEntry{
			"rumdl": {
				Version: "0.3.10",
				Archive: map[string]string{
					domain.PlatformLinuxX8664: validToolSHA256('c'),
				},
				SHA256: map[string]string{
					domain.PlatformLinuxX8664: validToolSHA256('a'),
				},
			},
		},
	}
}

func TestSupportedPlatformsContainsLinuxX8664AndCopies(t *testing.T) {
	platforms := domain.SupportedPlatforms()
	if len(platforms) != 1 || platforms[0] != domain.PlatformLinuxX8664 {
		t.Fatalf("SupportedPlatforms() = %v, want [%s]", platforms, domain.PlatformLinuxX8664)
	}
	platforms[0] = "mutated"
	fresh := domain.SupportedPlatforms()
	if fresh[0] != domain.PlatformLinuxX8664 {
		t.Fatalf("SupportedPlatforms() returned shared slice: %v", fresh)
	}
}

func TestNewManifestReadsVersionsFromManifestOnly(t *testing.T) {
	input := validManifest()
	manifest, err := domain.NewManifest(input)
	if err != nil {
		t.Fatalf("NewManifest() unexpected error: %v", err)
	}

	input.Languages["go"] = "9.9.9"
	input.Tools["rumdl"] = domain.ToolEntry{
		Version: "9.9.9",
		Archive: map[string]string{
			domain.PlatformLinuxX8664: validToolSHA256('d'),
		},
		SHA256: map[string]string{
			domain.PlatformLinuxX8664: validToolSHA256('b'),
		},
	}

	langVersion, ok := manifest.LanguageVersion("go")
	if !ok || langVersion != "1.27.5" {
		t.Fatalf("LanguageVersion(go) = (%q, %v), want (1.27.5, true)", langVersion, ok)
	}
	if _, ok := manifest.LanguageVersion("unknown"); ok {
		t.Fatal("LanguageVersion(unknown) unexpectedly found")
	}

	toolVersion, ok := manifest.ToolVersion("rumdl")
	if !ok || toolVersion != "0.3.10" {
		t.Fatalf("ToolVersion(rumdl) = (%q, %v), want (0.3.10, true)", toolVersion, ok)
	}
	if _, ok := manifest.ToolVersion("unknown"); ok {
		t.Fatal("ToolVersion(unknown) unexpectedly found")
	}

	sum, ok := manifest.ToolSHA256("rumdl", domain.PlatformLinuxX8664)
	if !ok || sum != validToolSHA256('a') {
		t.Fatalf("ToolSHA256(rumdl) = (%q, %v), want (%q, true)", sum, ok, validToolSHA256('a'))
	}
	if _, ok := manifest.ToolSHA256("unknown", domain.PlatformLinuxX8664); ok {
		t.Fatal("ToolSHA256(unknown) unexpectedly found")
	}
	if _, ok := manifest.ToolSHA256("rumdl", "unsupported-platform"); ok {
		t.Fatal("ToolSHA256(unsupported-platform) unexpectedly found")
	}

	archiveSum, ok := manifest.ToolArchiveSHA256("rumdl", domain.PlatformLinuxX8664)
	if !ok || archiveSum != validToolSHA256('c') {
		t.Fatalf("ToolArchiveSHA256(rumdl) = (%q, %v), want (%q, true)", archiveSum, ok, validToolSHA256('c'))
	}
	if _, ok := manifest.ToolArchiveSHA256("unknown", domain.PlatformLinuxX8664); ok {
		t.Fatal("ToolArchiveSHA256(unknown) unexpectedly found")
	}
	if _, ok := manifest.ToolArchiveSHA256("rumdl", "unsupported-platform"); ok {
		t.Fatal("ToolArchiveSHA256(unsupported-platform) unexpectedly found")
	}
}

func TestNewManifestAcceptsToolWithoutArchive(t *testing.T) {
	manifest, err := domain.NewManifest(domain.Manifest{
		Version: "0.1.0",
		Tools: map[string]domain.ToolEntry{
			"govulncheck": {
				Version: "1.11.0",
				SHA256: map[string]string{
					domain.PlatformLinuxX8664: validToolSHA256('a'),
				},
			},
		},
	})
	if err != nil {
		t.Fatalf("NewManifest() unexpected error: %v", err)
	}
	if _, ok := manifest.ToolArchiveSHA256("govulncheck", domain.PlatformLinuxX8664); ok {
		t.Fatal("ToolArchiveSHA256(govulncheck) unexpectedly found")
	}
}

func TestNewManifestAcceptsEmptyLanguagesAndTools(t *testing.T) {
	manifest, err := domain.NewManifest(domain.Manifest{Version: "0.1.0"})
	if err != nil {
		t.Fatalf("NewManifest() unexpected error: %v", err)
	}
	if manifest.Languages != nil || manifest.Tools != nil {
		t.Fatalf("expected nil maps for empty manifest, got %+v", manifest)
	}
}

func TestNewManifestValidationErrors(t *testing.T) {
	tests := []struct {
		name      string
		manifest  domain.Manifest
		wantField string
		wantValue string
	}{
		{
			"missing manifest version",
			domain.Manifest{},
			"version",
			"",
		},
		{
			"blank manifest version",
			domain.Manifest{Version: "   "},
			"version",
			"",
		},
		{
			"invalid language name",
			domain.Manifest{
				Version:   "0.1.0",
				Languages: map[string]string{"Go": "1.27.5"},
			},
			"languages",
			"Go",
		},
		{
			"blank language version",
			domain.Manifest{
				Version:   "0.1.0",
				Languages: map[string]string{"go": " "},
			},
			"languages.go",
			"",
		},
		{
			"invalid tool name",
			domain.Manifest{
				Version: "0.1.0",
				Tools: map[string]domain.ToolEntry{
					"Rumdl": {
						Version: "0.3.10",
						SHA256:  map[string]string{domain.PlatformLinuxX8664: validToolSHA256('a')},
					},
				},
			},
			"tools",
			"Rumdl",
		},
		{
			"missing tool version",
			domain.Manifest{
				Version: "0.1.0",
				Tools: map[string]domain.ToolEntry{
					"rumdl": {
						Version: "",
						SHA256:  map[string]string{domain.PlatformLinuxX8664: validToolSHA256('a')},
					},
				},
			},
			"tools.rumdl.version",
			"",
		},
		{
			"missing sha256 table for supported platform",
			domain.Manifest{
				Version: "0.1.0",
				Tools: map[string]domain.ToolEntry{
					"rumdl": {Version: "0.3.10"},
				},
			},
			"tools.rumdl.sha256." + domain.PlatformLinuxX8664,
			"",
		},
		{
			"missing sha256 entry for supported platform",
			domain.Manifest{
				Version: "0.1.0",
				Tools: map[string]domain.ToolEntry{
					"rumdl": {
						Version: "0.3.10",
						SHA256:  map[string]string{"other-platform": validToolSHA256('a')},
					},
				},
			},
			"tools.rumdl.sha256." + domain.PlatformLinuxX8664,
			"",
		},
		{
			"unsupported platform in sha256 table",
			domain.Manifest{
				Version: "0.1.0",
				Tools: map[string]domain.ToolEntry{
					"rumdl": {
						Version: "0.3.10",
						SHA256: map[string]string{
							domain.PlatformLinuxX8664: validToolSHA256('a'),
							"darwin-arm64":            validToolSHA256('b'),
						},
					},
				},
			},
			"tools.rumdl.sha256",
			"darwin-arm64",
		},
		{
			"invalid sha256 digest",
			domain.Manifest{
				Version: "0.1.0",
				Tools: map[string]domain.ToolEntry{
					"rumdl": {
						Version: "0.3.10",
						SHA256: map[string]string{
							domain.PlatformLinuxX8664: "NOT-A-HASH",
						},
					},
				},
			},
			"tools.rumdl.sha256." + domain.PlatformLinuxX8664,
			"NOT-A-HASH",
		},
		{
			"uppercase sha256 digest",
			domain.Manifest{
				Version: "0.1.0",
				Tools: map[string]domain.ToolEntry{
					"rumdl": {
						Version: "0.3.10",
						SHA256: map[string]string{
							domain.PlatformLinuxX8664: strings.Repeat("A", 64),
						},
					},
				},
			},
			"tools.rumdl.sha256." + domain.PlatformLinuxX8664,
			strings.Repeat("A", 64),
		},
		{
			"unsupported platform in archive table",
			domain.Manifest{
				Version: "0.1.0",
				Tools: map[string]domain.ToolEntry{
					"rumdl": {
						Version: "0.3.10",
						Archive: map[string]string{
							"darwin-arm64": validToolSHA256('b'),
						},
						SHA256: map[string]string{
							domain.PlatformLinuxX8664: validToolSHA256('a'),
						},
					},
				},
			},
			"tools.rumdl.archive",
			"darwin-arm64",
		},
		{
			"invalid archive sha256 digest",
			domain.Manifest{
				Version: "0.1.0",
				Tools: map[string]domain.ToolEntry{
					"rumdl": {
						Version: "0.3.10",
						Archive: map[string]string{
							domain.PlatformLinuxX8664: "NOT-A-HASH",
						},
						SHA256: map[string]string{
							domain.PlatformLinuxX8664: validToolSHA256('a'),
						},
					},
				},
			},
			"tools.rumdl.archive." + domain.PlatformLinuxX8664,
			"NOT-A-HASH",
		},
		{
			"uppercase archive sha256 digest",
			domain.Manifest{
				Version: "0.1.0",
				Tools: map[string]domain.ToolEntry{
					"rumdl": {
						Version: "0.3.10",
						Archive: map[string]string{
							domain.PlatformLinuxX8664: strings.Repeat("B", 64),
						},
						SHA256: map[string]string{
							domain.PlatformLinuxX8664: validToolSHA256('a'),
						},
					},
				},
			},
			"tools.rumdl.archive." + domain.PlatformLinuxX8664,
			strings.Repeat("B", 64),
		},
	}

	for _, tc := range tests {
		t.Run(tc.name, func(t *testing.T) {
			_, err := domain.NewManifest(tc.manifest)
			var got *domain.ValidationError
			if !errors.As(err, &got) {
				t.Fatalf("expected *domain.ValidationError, got %T: %v", err, err)
			}
			if got.Field != tc.wantField {
				t.Fatalf("Field = %q, want %q", got.Field, tc.wantField)
			}
			if got.Value != tc.wantValue {
				t.Fatalf("Value = %q, want %q", got.Value, tc.wantValue)
			}
		})
	}
}

func TestCheckPackVersionLiteralsRejectsLiteralVersions(t *testing.T) {
	tests := []struct {
		name        string
		files       []domain.PackFile
		wantPath    string
		wantLine    int
		wantLiteral string
	}{
		{
			"bare semver in config",
			[]domain.PackFile{
				{Path: "go.mod.tmpl", Content: []byte("module demo\n\ngo 1.27.5\n")},
			},
			"go.mod.tmpl",
			3,
			"1.27.5",
		},
		{
			"prefixed v semver",
			[]domain.PackFile{
				{Path: "tools.toml", Content: []byte("version = \"v0.3.10\"\n")},
			},
			"tools.toml",
			1,
			"v0.3.10",
		},
		{
			"prerelease semver",
			[]domain.PackFile{
				{Path: "README.md", Content: []byte("line one\nuses 2.1.0-rc.1 today\n")},
			},
			"README.md",
			2,
			"2.1.0-rc.1",
		},
		{
			"build metadata semver",
			[]domain.PackFile{
				{Path: "README.md", Content: []byte("build 1.0.0+exp.sha\n")},
			},
			"README.md",
			1,
			"1.0.0+exp.sha",
		},
		{
			"semver followed by punctuation",
			[]domain.PackFile{
				{Path: "notes.md", Content: []byte("pinned to 3.4.5.\n")},
			},
			"notes.md",
			1,
			"3.4.5",
		},
	}

	for _, tc := range tests {
		t.Run(tc.name, func(t *testing.T) {
			err := domain.CheckPackVersionLiterals(tc.files)
			var got *domain.VersionLiteralError
			if !errors.As(err, &got) {
				t.Fatalf("expected *domain.VersionLiteralError, got %T: %v", err, err)
			}
			if got.Path != tc.wantPath || got.Line != tc.wantLine || got.Literal != tc.wantLiteral {
				t.Fatalf("got (%q, %d, %q), want (%q, %d, %q)",
					got.Path, got.Line, got.Literal, tc.wantPath, tc.wantLine, tc.wantLiteral)
			}
			msg := got.Error()
			if !strings.Contains(msg, tc.wantPath) || !strings.Contains(msg, tc.wantLiteral) {
				t.Fatalf("error message %q missing path or literal", msg)
			}
		})
	}
}

func TestCheckPackVersionLiteralsAcceptsPlaceholdersAndText(t *testing.T) {
	files := []domain.PackFile{
		{Path: "go.mod.tmpl", Content: []byte("module <% .module %>\n\ngo <% .go_version %>\n")},
		{Path: "README.md", Content: []byte("See section 1.2 and ADR 0008.\n")},
		{Path: "empty.txt", Content: nil},
	}
	if err := domain.CheckPackVersionLiterals(files); err != nil {
		t.Fatalf("CheckPackVersionLiterals() unexpected error: %v", err)
	}
}
