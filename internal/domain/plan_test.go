package domain_test

import (
	"bytes"
	"errors"
	"slices"
	"strconv"
	"strings"
	"testing"

	"plinth/internal/domain"
)

func mustNewPack(t *testing.T, spec domain.PackSpec) domain.Pack {
	t.Helper()
	pack, err := domain.NewPack(spec)
	if err != nil {
		t.Fatalf("NewPack(%q) unexpected error: %v", spec.ID, err)
	}
	return pack
}

func assertPathConflict(t *testing.T, err error, path, firstPackID, secondPackID string) {
	t.Helper()
	if err == nil {
		t.Fatalf("expected conflict error for %q, got nil", path)
	}
	var got *domain.PathConflictError
	if !errors.As(err, &got) {
		t.Fatalf("expected *domain.PathConflictError, got %T: %v", err, err)
	}
	if got.Path != path || got.FirstPackID != firstPackID || got.SecondPackID != secondPackID {
		t.Fatalf("got conflict %+v, want path=%q first=%q second=%q", got, path, firstPackID, secondPackID)
	}
	msg := got.Error()
	if !strings.Contains(msg, strconv.Quote(path)) ||
		!strings.Contains(msg, strconv.Quote(firstPackID)) ||
		!strings.Contains(msg, strconv.Quote(secondPackID)) {
		t.Fatalf("conflict error message %q missing expected fields", msg)
	}
}

func TestFileClassIsValid(t *testing.T) {
	tests := []struct {
		class domain.FileClass
		want  bool
	}{
		{domain.ClassProtected, true},
		{domain.ClassManaged, true},
		{domain.ClassOwned, true},
		{"", false},
		{"readonly", false},
	}
	for _, tc := range tests {
		t.Run(string(tc.class), func(t *testing.T) {
			if got := tc.class.IsValid(); got != tc.want {
				t.Fatalf("FileClass(%q).IsValid() = %t, want %t", tc.class, got, tc.want)
			}
		})
	}
}

func TestPackClassFor(t *testing.T) {
	pack := mustNewPack(t, domain.PackSpec{
		ID:           "core",
		Kind:         "core",
		DefaultClass: "managed",
		Files: map[string]string{
			"AGENTS.md": "protected",
			"README.md": "owned",
		},
	})
	tests := []struct {
		path string
		want domain.FileClass
	}{
		{"AGENTS.md", domain.ClassProtected},
		{"README.md", domain.ClassOwned},
		{"Makefile", domain.ClassManaged},
	}
	for _, tc := range tests {
		t.Run(tc.path, func(t *testing.T) {
			if got := pack.ClassFor(tc.path); got != tc.want {
				t.Fatalf("ClassFor(%q) = %q, want %q", tc.path, got, tc.want)
			}
		})
	}
}

func TestBuildPlanSinglePackAndImmutability(t *testing.T) {
	pack := mustNewPack(t, domain.PackSpec{
		ID:           "core",
		Kind:         "core",
		DefaultClass: "managed",
		Files: map[string]string{
			"hooks/pre-commit": "protected",
			"README.md":        "owned",
		},
		Executable: []string{"hooks/pre-commit"},
		EmptyDirs:  []string{"specs/archive"},
	})
	readmeContent := []byte("hello\n")
	hookContent := []byte("#!/bin/sh\n")
	makefileContent := []byte("all:\n")

	plan, err := domain.BuildPlan([]domain.PackInput{
		{
			Pack: pack,
			Files: []domain.PackFile{
				{Path: "README.md", Content: readmeContent},
				{Path: "hooks/pre-commit", Content: hookContent},
				{Path: "Makefile", Content: makefileContent},
			},
		},
	})
	if err != nil {
		t.Fatalf("BuildPlan() unexpected error: %v", err)
	}

	wantOps := []domain.FileOp{
		{
			Kind:    domain.OpWriteFile,
			Path:    "Makefile",
			Class:   domain.ClassManaged,
			Mode:    domain.ModeFile,
			Content: []byte("all:\n"),
			PackID:  "core",
		},
		{
			Kind:    domain.OpWriteFile,
			Path:    "README.md",
			Class:   domain.ClassOwned,
			Mode:    domain.ModeFile,
			Content: []byte("hello\n"),
			PackID:  "core",
		},
		{
			Kind:    domain.OpWriteFile,
			Path:    "hooks/pre-commit",
			Class:   domain.ClassProtected,
			Mode:    domain.ModeExecutable,
			Content: []byte("#!/bin/sh\n"),
			PackID:  "core",
		},
		{
			Kind:   domain.OpCreateDir,
			Path:   "specs/archive",
			Mode:   domain.ModeDir,
			PackID: "core",
		},
	}
	if len(plan.Ops) != len(wantOps) {
		t.Fatalf("len(Ops) = %d, want %d (%+v)", len(plan.Ops), len(wantOps), plan.Ops)
	}
	for i, want := range wantOps {
		got := plan.Ops[i]
		if got.Kind != want.Kind || got.Path != want.Path || got.Class != want.Class ||
			got.Mode != want.Mode || got.PackID != want.PackID || !bytes.Equal(got.Content, want.Content) {
			t.Fatalf("Ops[%d] = %+v, want %+v", i, got, want)
		}
	}

	readmeContent[0] = 'X'
	if string(plan.Ops[1].Content) != "hello\n" {
		t.Fatalf("mutating input content mutated plan: %q", plan.Ops[1].Content)
	}

	for _, tc := range []struct {
		path  string
		class domain.FileClass
		ok    bool
	}{
		{"Makefile", domain.ClassManaged, true},
		{"README.md", domain.ClassOwned, true},
		{"hooks/pre-commit", domain.ClassProtected, true},
		{"specs/archive", "", false},
		{"missing.txt", "", false},
	} {
		class, ok := plan.ClassFor(tc.path)
		if class != tc.class || ok != tc.ok {
			t.Fatalf("plan.ClassFor(%q) = (%q, %t), want (%q, %t)", tc.path, class, ok, tc.class, tc.ok)
		}
	}
}

func TestBuildPlanEmptyInputs(t *testing.T) {
	plan, err := domain.BuildPlan(nil)
	if err != nil {
		t.Fatalf("BuildPlan(nil) unexpected error: %v", err)
	}
	if len(plan.Ops) != 0 {
		t.Fatalf("expected empty Ops, got %+v", plan.Ops)
	}
}

func TestBuildPlanMultiplePacksIsDeterministic(t *testing.T) {
	core := mustNewPack(t, domain.PackSpec{
		ID:           "core",
		Kind:         "core",
		DefaultClass: "managed",
		Files:        map[string]string{"AGENTS.md": "protected"},
	})
	api := mustNewPack(t, domain.PackSpec{
		ID:           "api-go",
		Kind:         "api",
		Requires:     []string{"core"},
		DefaultClass: "owned",
		Files:        map[string]string{"apps/api/go.mod": "managed"},
	})
	coreInput := domain.PackInput{
		Pack: core,
		Files: []domain.PackFile{
			{Path: "AGENTS.md", Content: []byte("rules")},
			{Path: "Makefile", Content: []byte("target")},
		},
	}
	apiInput := domain.PackInput{
		Pack: api,
		Files: []domain.PackFile{
			{Path: "apps/api/go.mod", Content: []byte("module demo")},
			{Path: "apps/api/main.go", Content: []byte("package main")},
		},
	}

	first, err := domain.BuildPlan([]domain.PackInput{coreInput, apiInput})
	if err != nil {
		t.Fatalf("BuildPlan(first) unexpected error: %v", err)
	}
	second, err := domain.BuildPlan([]domain.PackInput{apiInput, coreInput})
	if err != nil {
		t.Fatalf("BuildPlan(second) unexpected error: %v", err)
	}

	wantPaths := []string{"AGENTS.md", "Makefile", "apps/api/go.mod", "apps/api/main.go"}
	gotFirst := make([]string, len(first.Ops))
	gotSecond := make([]string, len(second.Ops))
	for i := range first.Ops {
		gotFirst[i] = first.Ops[i].Path
		if !first.Ops[i].Class.IsValid() {
			t.Fatalf("generated path %q has invalid class %q", first.Ops[i].Path, first.Ops[i].Class)
		}
	}
	for i := range second.Ops {
		gotSecond[i] = second.Ops[i].Path
		if second.Ops[i].Path != first.Ops[i].Path || second.Ops[i].Class != first.Ops[i].Class ||
			second.Ops[i].PackID != first.Ops[i].PackID {
			t.Fatalf("order changed plan at %d: %+v vs %+v", i, first.Ops[i], second.Ops[i])
		}
	}
	if !slices.Equal(gotFirst, wantPaths) || !slices.Equal(gotSecond, wantPaths) {
		t.Fatalf("paths = %v / %v, want %v", gotFirst, gotSecond, wantPaths)
	}
}

func TestBuildPlanRejectsConflicts(t *testing.T) {
	t.Run("same file from different packs", func(t *testing.T) {
		core := mustNewPack(t, domain.PackSpec{ID: "core", Kind: "core", DefaultClass: "managed"})
		api := mustNewPack(t, domain.PackSpec{ID: "api-go", Kind: "api", DefaultClass: "owned"})
		_, err := domain.BuildPlan([]domain.PackInput{
			{Pack: core, Files: []domain.PackFile{{Path: "README.md"}}},
			{Pack: api, Files: []domain.PackFile{{Path: "README.md"}}},
		})
		assertPathConflict(t, err, "README.md", "core", "api-go")
	})

	t.Run("duplicate file within same pack", func(t *testing.T) {
		core := mustNewPack(t, domain.PackSpec{ID: "core", Kind: "core", DefaultClass: "managed"})
		_, err := domain.BuildPlan([]domain.PackInput{
			{Pack: core, Files: []domain.PackFile{{Path: "README.md"}, {Path: "README.md"}}},
		})
		assertPathConflict(t, err, "README.md", "core", "core")
	})

	t.Run("file equals empty dir across packs", func(t *testing.T) {
		core := mustNewPack(t, domain.PackSpec{ID: "core", Kind: "core", DefaultClass: "managed", EmptyDirs: []string{"specs/archive"}})
		api := mustNewPack(t, domain.PackSpec{ID: "api-go", Kind: "api", DefaultClass: "owned"})
		_, err := domain.BuildPlan([]domain.PackInput{
			{Pack: core},
			{Pack: api, Files: []domain.PackFile{{Path: "specs/archive"}}},
		})
		assertPathConflict(t, err, "specs/archive", "core", "api-go")
	})

	t.Run("file is parent of child file", func(t *testing.T) {
		core := mustNewPack(t, domain.PackSpec{ID: "core", Kind: "core", DefaultClass: "managed"})
		api := mustNewPack(t, domain.PackSpec{ID: "api-go", Kind: "api", DefaultClass: "owned"})
		_, err := domain.BuildPlan([]domain.PackInput{
			{Pack: core, Files: []domain.PackFile{{Path: "apps/api"}}},
			{Pack: api, Files: []domain.PackFile{{Path: "apps/api/main.go"}}},
		})
		assertPathConflict(t, err, "apps/api/main.go", "core", "api-go")
	})

	t.Run("child file precedes parent file", func(t *testing.T) {
		core := mustNewPack(t, domain.PackSpec{ID: "core", Kind: "core", DefaultClass: "managed"})
		api := mustNewPack(t, domain.PackSpec{ID: "api-go", Kind: "api", DefaultClass: "owned"})
		_, err := domain.BuildPlan([]domain.PackInput{
			{Pack: api, Files: []domain.PackFile{{Path: "apps/api/main.go"}}},
			{Pack: core, Files: []domain.PackFile{{Path: "apps/api"}}},
		})
		assertPathConflict(t, err, "apps/api", "api-go", "core")
	})

	t.Run("empty dir is parent of child file", func(t *testing.T) {
		core := mustNewPack(t, domain.PackSpec{ID: "core", Kind: "core", DefaultClass: "managed", EmptyDirs: []string{"apps"}})
		api := mustNewPack(t, domain.PackSpec{ID: "api-go", Kind: "api", DefaultClass: "owned"})
		_, err := domain.BuildPlan([]domain.PackInput{
			{Pack: core},
			{Pack: api, Files: []domain.PackFile{{Path: "apps/api/main.go"}}},
		})
		assertPathConflict(t, err, "apps/api/main.go", "core", "api-go")
	})

	t.Run("duplicate empty dir across packs", func(t *testing.T) {
		core := mustNewPack(t, domain.PackSpec{ID: "core", Kind: "core", DefaultClass: "managed", EmptyDirs: []string{"infra"}})
		api := mustNewPack(t, domain.PackSpec{ID: "api-go", Kind: "api", DefaultClass: "owned", EmptyDirs: []string{"infra"}})
		_, err := domain.BuildPlan([]domain.PackInput{{Pack: core}, {Pack: api}})
		assertPathConflict(t, err, "infra", "core", "api-go")
	})
}

func TestBuildPlanRejectsInvalidInputs(t *testing.T) {
	t.Run("missing pack id", func(t *testing.T) {
		_, err := domain.BuildPlan([]domain.PackInput{
			{Pack: domain.Pack{DefaultClass: domain.ClassManaged}},
		})
		assertValidationField(t, err, "id", "")
	})

	t.Run("duplicate pack id", func(t *testing.T) {
		core := mustNewPack(t, domain.PackSpec{ID: "core", Kind: "core", DefaultClass: "managed"})
		_, err := domain.BuildPlan([]domain.PackInput{{Pack: core}, {Pack: core}})
		assertValidationField(t, err, "id", "core")
	})

	t.Run("missing default class", func(t *testing.T) {
		_, err := domain.BuildPlan([]domain.PackInput{
			{Pack: domain.Pack{ID: "core"}},
		})
		assertValidationField(t, err, "default_class", "")
	})

	t.Run("invalid default class", func(t *testing.T) {
		_, err := domain.BuildPlan([]domain.PackInput{
			{Pack: domain.Pack{ID: "core", DefaultClass: "custom"}},
		})
		assertValidationField(t, err, "default_class", "custom")
	})

	t.Run("invalid path in pack files map", func(t *testing.T) {
		_, err := domain.BuildPlan([]domain.PackInput{
			{
				Pack: domain.Pack{
					ID:           "core",
					DefaultClass: domain.ClassManaged,
					Files:        map[string]domain.FileClass{"../bad": domain.ClassOwned},
				},
			},
		})
		assertValidationField(t, err, "files", "../bad")
	})

	t.Run("invalid class in pack files map", func(t *testing.T) {
		_, err := domain.BuildPlan([]domain.PackInput{
			{
				Pack: domain.Pack{
					ID:           "core",
					DefaultClass: domain.ClassManaged,
					Files:        map[string]domain.FileClass{"README.md": "readonly"},
				},
			},
		})
		assertValidationField(t, err, "files", "readonly")
	})

	t.Run("invalid file path", func(t *testing.T) {
		core := mustNewPack(t, domain.PackSpec{ID: "core", Kind: "core", DefaultClass: "managed"})
		_, err := domain.BuildPlan([]domain.PackInput{
			{Pack: core, Files: []domain.PackFile{{Path: "/abs"}}},
		})
		assertValidationField(t, err, "path", "/abs")
	})

	t.Run("invalid empty dir path", func(t *testing.T) {
		_, err := domain.BuildPlan([]domain.PackInput{
			{
				Pack: domain.Pack{
					ID:           "core",
					DefaultClass: domain.ClassManaged,
					EmptyDirs:    []string{"dir/"},
				},
			},
		})
		assertValidationField(t, err, "empty_dirs", "dir/")
	})
}

func TestBuildPlanValidatesPackFileReferences(t *testing.T) {
	t.Run("executable path not in pack files", func(t *testing.T) {
		core := mustNewPack(t, domain.PackSpec{
			ID:           "core",
			Kind:         "core",
			DefaultClass: "managed",
			Executable:   []string{"hooks/pre-comit"},
		})
		_, err := domain.BuildPlan([]domain.PackInput{
			{
				Pack:  core,
				Files: []domain.PackFile{{Path: "hooks/pre-commit", Content: []byte("#!/bin/sh\n")}},
			},
		})
		assertValidationField(t, err, "executable", "hooks/pre-comit")
	})

	t.Run("files override key not in pack files", func(t *testing.T) {
		core := mustNewPack(t, domain.PackSpec{
			ID:           "core",
			Kind:         "core",
			DefaultClass: "managed",
			Files:        map[string]string{"AGENTS.m": "protected"},
		})
		_, err := domain.BuildPlan([]domain.PackInput{
			{
				Pack:  core,
				Files: []domain.PackFile{{Path: "AGENTS.md", Content: []byte("rules\n")}},
			},
		})
		assertValidationField(t, err, "files", "AGENTS.m")
	})

	t.Run("executable and files override match pack files", func(t *testing.T) {
		core := mustNewPack(t, domain.PackSpec{
			ID:           "core",
			Kind:         "core",
			DefaultClass: "managed",
			Files:        map[string]string{"hooks/pre-commit": "protected"},
			Executable:   []string{"hooks/pre-commit"},
		})
		plan, err := domain.BuildPlan([]domain.PackInput{
			{
				Pack:  core,
				Files: []domain.PackFile{{Path: "hooks/pre-commit", Content: []byte("#!/bin/sh\n")}},
			},
		})
		if err != nil {
			t.Fatalf("BuildPlan() unexpected error: %v", err)
		}
		if len(plan.Ops) != 1 || plan.Ops[0].Mode != domain.ModeExecutable ||
			plan.Ops[0].Class != domain.ClassProtected {
			t.Fatalf("unexpected ops: %+v", plan.Ops)
		}
	})
}
