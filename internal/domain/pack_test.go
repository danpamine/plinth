package domain_test

import (
	"errors"
	"maps"
	"slices"
	"strconv"
	"strings"
	"testing"

	"plinth/internal/domain"
)

func validPackSpec() domain.PackSpec {
	return domain.PackSpec{
		ID:           "api-go",
		Kind:         "api",
		Requires:     []string{"core"},
		Placeholders: []string{"project_name", "owner"},
		DefaultClass: "managed",
		Files: map[string]string{
			"hooks/pre-commit": "protected",
			"README.md":        "owned",
		},
		Executable: []string{"hooks/pre-commit"},
		EmptyDirs:  []string{"specs/archive"},
	}
}

func assertValidationField(t *testing.T, err error, field, value string) {
	t.Helper()
	if err == nil {
		t.Fatalf("expected validation error for field %q, got nil", field)
	}
	var got *domain.ValidationError
	if !errors.As(err, &got) {
		t.Fatalf("expected *domain.ValidationError, got %T: %v", err, err)
	}
	if got.Field != field {
		t.Fatalf("error field = %q, want %q (error: %v)", got.Field, field, got)
	}
	if value != "" && got.Value != value {
		t.Fatalf("error value = %q, want %q (error: %v)", got.Value, value, got)
	}
	msg := got.Error()
	if !strings.Contains(msg, field) {
		t.Fatalf("error message %q does not name field %q", msg, field)
	}
	if value != "" && !strings.Contains(msg, strconv.Quote(value)) {
		t.Fatalf("error message %q does not name value %q", msg, value)
	}
}

func TestNewPackBuildsValidPack(t *testing.T) {
	spec := validPackSpec()
	pack, err := domain.NewPack(spec)
	if err != nil {
		t.Fatalf("NewPack() unexpected error: %v", err)
	}
	if pack.ID != "api-go" || pack.Kind != "api" || pack.DefaultClass != domain.ClassManaged {
		t.Fatalf("unexpected pack header: %+v", pack)
	}
	if !slices.Equal(pack.Requires, []string{"core"}) {
		t.Fatalf("Requires = %v", pack.Requires)
	}
	if !slices.Equal(pack.Placeholders, []string{"project_name", "owner"}) {
		t.Fatalf("Placeholders = %v", pack.Placeholders)
	}
	wantFiles := map[string]domain.FileClass{
		"hooks/pre-commit": domain.ClassProtected,
		"README.md":        domain.ClassOwned,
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

	spec.Requires[0] = "mutated"
	spec.Placeholders[0] = "mutated"
	spec.Files["README.md"] = "protected"
	spec.Executable[0] = "mutated"
	spec.EmptyDirs[0] = "mutated"
	if pack.Requires[0] != "core" || pack.Placeholders[0] != "project_name" ||
		pack.Files["README.md"] != domain.ClassOwned ||
		pack.Executable[0] != "hooks/pre-commit" ||
		pack.EmptyDirs[0] != "specs/archive" {
		t.Fatalf("mutating spec mutated returned pack: %+v", pack)
	}
}

func TestNewPackAcceptsAnyValidKind(t *testing.T) {
	for _, kind := range []string{"core", "api", "web", "database", "framework-v2", "a"} {
		t.Run(kind, func(t *testing.T) {
			spec := validPackSpec()
			spec.Kind = kind
			pack, err := domain.NewPack(spec)
			if err != nil {
				t.Fatalf("NewPack() rejected valid kind %q: %v", kind, err)
			}
			if pack.Kind != kind {
				t.Fatalf("Kind = %q, want %q", pack.Kind, kind)
			}
		})
	}
}

func TestNewPackAcceptsMinimalSpec(t *testing.T) {
	pack, err := domain.NewPack(domain.PackSpec{
		ID:           "a",
		Kind:         strings.Repeat("k", 64),
		DefaultClass: "owned",
	})
	if err != nil {
		t.Fatalf("NewPack() unexpected error: %v", err)
	}
	if len(pack.Requires) != 0 || len(pack.Placeholders) != 0 ||
		len(pack.Files) != 0 || len(pack.Executable) != 0 || len(pack.EmptyDirs) != 0 {
		t.Fatalf("expected empty optional fields: %+v", pack)
	}
}

func TestNewPackRejectsMissingRequiredFields(t *testing.T) {
	tests := []struct {
		name  string
		edit  func(*domain.PackSpec)
		field string
	}{
		{"missing id", func(s *domain.PackSpec) { s.ID = "" }, "id"},
		{"missing kind", func(s *domain.PackSpec) { s.Kind = "" }, "kind"},
		{"missing default_class", func(s *domain.PackSpec) { s.DefaultClass = "" }, "default_class"},
	}
	for _, tc := range tests {
		t.Run(tc.name, func(t *testing.T) {
			spec := validPackSpec()
			tc.edit(&spec)
			_, err := domain.NewPack(spec)
			assertValidationField(t, err, tc.field, "")
		})
	}
}

func TestNewPackRejectsInvalidNames(t *testing.T) {
	badNames := []string{
		"Api",
		"1api",
		"-api",
		"api-",
		"api--go",
		"api_go",
		"api/go",
		strings.Repeat("a", 65),
	}
	for _, name := range badNames {
		t.Run("id/"+name, func(t *testing.T) {
			spec := validPackSpec()
			spec.ID = name
			_, err := domain.NewPack(spec)
			assertValidationField(t, err, "id", name)
		})
		t.Run("kind/"+name, func(t *testing.T) {
			spec := validPackSpec()
			spec.Kind = name
			_, err := domain.NewPack(spec)
			assertValidationField(t, err, "kind", name)
		})
		t.Run("requires/"+name, func(t *testing.T) {
			spec := validPackSpec()
			spec.Requires = []string{name}
			_, err := domain.NewPack(spec)
			assertValidationField(t, err, "requires", name)
		})
	}
}

func TestNewPackRejectsInvalidRequires(t *testing.T) {
	t.Run("self requirement", func(t *testing.T) {
		spec := validPackSpec()
		spec.Requires = []string{"core", "api-go"}
		_, err := domain.NewPack(spec)
		assertValidationField(t, err, "requires", "api-go")
	})
	t.Run("duplicate requirement", func(t *testing.T) {
		spec := validPackSpec()
		spec.Requires = []string{"core", "core"}
		_, err := domain.NewPack(spec)
		assertValidationField(t, err, "requires", "core")
	})
}

func TestNewPackRejectsInvalidPlaceholders(t *testing.T) {
	for _, bad := range []string{"", "1name", "_name", "Name", "project-name", "project.name"} {
		t.Run(bad, func(t *testing.T) {
			spec := validPackSpec()
			spec.Placeholders = []string{bad}
			_, err := domain.NewPack(spec)
			assertValidationField(t, err, "placeholders", bad)
		})
	}
	t.Run("duplicate placeholder", func(t *testing.T) {
		spec := validPackSpec()
		spec.Placeholders = []string{"owner", "owner"}
		_, err := domain.NewPack(spec)
		assertValidationField(t, err, "placeholders", "owner")
	})
}

func TestNewPackRejectsInvalidClasses(t *testing.T) {
	t.Run("default_class", func(t *testing.T) {
		spec := validPackSpec()
		spec.DefaultClass = "custom"
		_, err := domain.NewPack(spec)
		assertValidationField(t, err, "default_class", "custom")
	})
	t.Run("files entry class", func(t *testing.T) {
		spec := validPackSpec()
		spec.Files["docs/a.md"] = "readonly"
		_, err := domain.NewPack(spec)
		assertValidationField(t, err, "files", "readonly")
	})
}

func TestNewPackRejectsInvalidPaths(t *testing.T) {
	badPaths := []string{
		"",
		"/abs/path",
		"dir/",
		"a//b",
		".",
		"..",
		"a/./b",
		"a/../b",
		"a\\b",
		"a\x00b",
	}
	for _, bad := range badPaths {
		t.Run("files/"+bad, func(t *testing.T) {
			spec := validPackSpec()
			spec.Files = map[string]string{bad: "owned"}
			_, err := domain.NewPack(spec)
			assertValidationField(t, err, "files", bad)
		})
		t.Run("executable/"+bad, func(t *testing.T) {
			spec := validPackSpec()
			spec.Executable = []string{bad}
			_, err := domain.NewPack(spec)
			assertValidationField(t, err, "executable", bad)
		})
		t.Run("empty_dirs/"+bad, func(t *testing.T) {
			spec := validPackSpec()
			spec.EmptyDirs = []string{bad}
			_, err := domain.NewPack(spec)
			assertValidationField(t, err, "empty_dirs", bad)
		})
	}
}

func TestNewPackRejectsDuplicatesAndDirectoryConflicts(t *testing.T) {
	tests := []struct {
		name  string
		edit  func(*domain.PackSpec)
		field string
		value string
	}{
		{
			"duplicate executable",
			func(s *domain.PackSpec) { s.Executable = []string{"a.sh", "a.sh"} },
			"executable",
			"a.sh",
		},
		{
			"duplicate empty_dirs",
			func(s *domain.PackSpec) { s.EmptyDirs = []string{"d", "d"} },
			"empty_dirs",
			"d",
		},
		{
			"executable is directory in files",
			func(s *domain.PackSpec) {
				s.Files = map[string]string{"hooks/pre-commit": "protected"}
				s.Executable = []string{"hooks"}
			},
			"executable",
			"hooks",
		},
		{
			"empty_dirs equals file in files",
			func(s *domain.PackSpec) {
				s.Files = map[string]string{"docs/keep": "owned"}
				s.EmptyDirs = []string{"docs/keep"}
			},
			"empty_dirs",
			"docs/keep",
		},
		{
			"empty_dirs is parent of file in files",
			func(s *domain.PackSpec) {
				s.Files = map[string]string{"docs/sub/file.md": "owned"}
				s.EmptyDirs = []string{"docs"}
			},
			"empty_dirs",
			"docs",
		},
		{
			"empty_dirs equals executable",
			func(s *domain.PackSpec) {
				s.Executable = []string{"scripts"}
				s.EmptyDirs = []string{"scripts"}
			},
			"empty_dirs",
			"scripts",
		},
		{
			"empty_dirs is parent of executable",
			func(s *domain.PackSpec) {
				s.Executable = []string{"scripts/run.sh"}
				s.EmptyDirs = []string{"scripts"}
			},
			"empty_dirs",
			"scripts",
		},
	}
	for _, tc := range tests {
		t.Run(tc.name, func(t *testing.T) {
			spec := validPackSpec()
			tc.edit(&spec)
			_, err := domain.NewPack(spec)
			assertValidationField(t, err, tc.field, tc.value)
		})
	}
}
