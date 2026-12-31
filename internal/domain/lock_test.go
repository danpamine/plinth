package domain_test

import (
	"crypto/sha256"
	"encoding/hex"
	"reflect"
	"testing"

	"plinth/internal/domain"
)

func sha256Hex(data []byte) string {
	sum := sha256.Sum256(data)
	return hex.EncodeToString(sum[:])
}

func TestBuildLockProducesOneEntryPerFile(t *testing.T) {
	core := mustNewPack(t, domain.PackSpec{
		ID:           "core",
		Kind:         "core",
		DefaultClass: "managed",
		Files:        map[string]string{"AGENTS.md": "protected"},
		EmptyDirs:    []string{"specs/archive"},
	})
	api := mustNewPack(t, domain.PackSpec{
		ID:           "api-go",
		Kind:         "api",
		Requires:     []string{"core"},
		DefaultClass: "owned",
	})
	agentsContent := []byte("rules\n")
	makefileContent := []byte("all:\n")
	mainContent := []byte("package main\n")

	plan, err := domain.BuildPlan([]domain.PackInput{
		{
			Pack: core,
			Files: []domain.PackFile{
				{Path: "AGENTS.md", Content: agentsContent},
				{Path: "Makefile", Content: makefileContent},
			},
		},
		{
			Pack: api,
			Files: []domain.PackFile{
				{Path: "apps/api/main.go", Content: mainContent},
			},
		},
	})
	if err != nil {
		t.Fatalf("BuildPlan() unexpected error: %v", err)
	}

	spec := domain.LockSpec{
		ToolVersion:     "0.1.0",
		ManifestVersion: "0.2.0",
		Packs: []domain.LockPack{
			{ID: "core", Version: "0.1.0"},
			{ID: "api-go", Version: "0.3.0"},
		},
	}
	lock, err := domain.BuildLock(spec, plan)
	if err != nil {
		t.Fatalf("BuildLock() unexpected error: %v", err)
	}

	want := domain.Lock{
		ToolVersion:     "0.1.0",
		ManifestVersion: "0.2.0",
		Packs: []domain.LockPack{
			{ID: "api-go", Version: "0.3.0"},
			{ID: "core", Version: "0.1.0"},
		},
		Files: []domain.LockFile{
			{Path: "AGENTS.md", Class: domain.ClassProtected, SHA256: sha256Hex(agentsContent)},
			{Path: "Makefile", Class: domain.ClassManaged, SHA256: sha256Hex(makefileContent)},
			{Path: "apps/api/main.go", Class: domain.ClassOwned, SHA256: sha256Hex(mainContent)},
		},
	}
	if !reflect.DeepEqual(lock, want) {
		t.Fatalf("BuildLock() = %+v, want %+v", lock, want)
	}

	spec.Packs[0].Version = "mutated"
	if lock.Packs[1].Version != "0.1.0" {
		t.Fatalf("mutating spec mutated lock: %+v", lock.Packs)
	}
}

func TestBuildLockProducesIdenticalSHA256AcrossRuns(t *testing.T) {
	core := mustNewPack(t, domain.PackSpec{
		ID:           "core",
		Kind:         "core",
		DefaultClass: "managed",
	})
	api := mustNewPack(t, domain.PackSpec{
		ID:           "api-go",
		Kind:         "api",
		DefaultClass: "owned",
	})
	planA, err := domain.BuildPlan([]domain.PackInput{
		{Pack: core, Files: []domain.PackFile{{Path: "README.md", Content: []byte("same\n")}}},
		{Pack: api, Files: []domain.PackFile{{Path: "apps/api/go.mod", Content: []byte("module demo\n")}}},
	})
	if err != nil {
		t.Fatalf("BuildPlan(planA) unexpected error: %v", err)
	}
	planB, err := domain.BuildPlan([]domain.PackInput{
		{Pack: api, Files: []domain.PackFile{{Path: "apps/api/go.mod", Content: []byte("module demo\n")}}},
		{Pack: core, Files: []domain.PackFile{{Path: "README.md", Content: []byte("same\n")}}},
	})
	if err != nil {
		t.Fatalf("BuildPlan(planB) unexpected error: %v", err)
	}

	first, err := domain.BuildLock(domain.LockSpec{
		ToolVersion:     "0.1.0",
		ManifestVersion: "0.1.0",
		Packs: []domain.LockPack{
			{ID: "core", Version: "0.1.0"},
			{ID: "api-go", Version: "0.1.0"},
		},
	}, planA)
	if err != nil {
		t.Fatalf("BuildLock(first) unexpected error: %v", err)
	}
	second, err := domain.BuildLock(domain.LockSpec{
		ToolVersion:     "0.1.0",
		ManifestVersion: "0.1.0",
		Packs: []domain.LockPack{
			{ID: "api-go", Version: "0.1.0"},
			{ID: "core", Version: "0.1.0"},
		},
	}, planB)
	if err != nil {
		t.Fatalf("BuildLock(second) unexpected error: %v", err)
	}
	if !reflect.DeepEqual(first, second) {
		t.Fatalf("BuildLock() not deterministic: %+v vs %+v", first, second)
	}
}

func TestBuildLockAcceptsEmptyPlan(t *testing.T) {
	lock, err := domain.BuildLock(domain.LockSpec{
		ToolVersion:     "0.1.0",
		ManifestVersion: "0.1.0",
	}, domain.Plan{})
	if err != nil {
		t.Fatalf("BuildLock() unexpected error: %v", err)
	}
	if lock.Packs != nil || lock.Files != nil {
		t.Fatalf("expected nil Packs and Files, got %+v", lock)
	}
}

func TestBuildLockRejectsInvalidInputs(t *testing.T) {
	validSpec := domain.LockSpec{
		ToolVersion:     "0.1.0",
		ManifestVersion: "0.1.0",
		Packs:           []domain.LockPack{{ID: "core", Version: "0.1.0"}},
	}
	validPlan := domain.Plan{
		Ops: []domain.FileOp{
			{Kind: domain.OpWriteFile, Path: "README.md", Class: domain.ClassOwned, PackID: "core"},
		},
	}

	tests := []struct {
		name  string
		spec  domain.LockSpec
		plan  domain.Plan
		field string
		value string
	}{
		{
			"missing tool version",
			domain.LockSpec{ManifestVersion: "0.1.0"},
			domain.Plan{},
			"tool_version",
			"",
		},
		{
			"blank tool version",
			domain.LockSpec{ToolVersion: "   ", ManifestVersion: "0.1.0"},
			domain.Plan{},
			"tool_version",
			"",
		},
		{
			"missing manifest version",
			domain.LockSpec{ToolVersion: "0.1.0"},
			domain.Plan{},
			"manifest_version",
			"",
		},
		{
			"missing pack id",
			domain.LockSpec{
				ToolVersion:     "0.1.0",
				ManifestVersion: "0.1.0",
				Packs:           []domain.LockPack{{Version: "0.1.0"}},
			},
			domain.Plan{},
			"packs.id",
			"",
		},
		{
			"invalid pack id",
			domain.LockSpec{
				ToolVersion:     "0.1.0",
				ManifestVersion: "0.1.0",
				Packs:           []domain.LockPack{{ID: "Bad", Version: "0.1.0"}},
			},
			domain.Plan{},
			"packs.id",
			"Bad",
		},
		{
			"missing pack version",
			domain.LockSpec{
				ToolVersion:     "0.1.0",
				ManifestVersion: "0.1.0",
				Packs:           []domain.LockPack{{ID: "core"}},
			},
			domain.Plan{},
			"packs.version",
			"",
		},
		{
			"duplicate pack id",
			domain.LockSpec{
				ToolVersion:     "0.1.0",
				ManifestVersion: "0.1.0",
				Packs: []domain.LockPack{
					{ID: "core", Version: "0.1.0"},
					{ID: "core", Version: "0.2.0"},
				},
			},
			domain.Plan{},
			"packs.id",
			"core",
		},
		{
			"invalid file path in plan",
			validSpec,
			domain.Plan{
				Ops: []domain.FileOp{
					{Kind: domain.OpWriteFile, Path: "../bad", Class: domain.ClassOwned, PackID: "core"},
				},
			},
			"file.path",
			"../bad",
		},
		{
			"duplicate file path in plan",
			validSpec,
			domain.Plan{
				Ops: []domain.FileOp{
					{Kind: domain.OpWriteFile, Path: "README.md", Class: domain.ClassOwned, PackID: "core"},
					{Kind: domain.OpWriteFile, Path: "README.md", Class: domain.ClassOwned, PackID: "core"},
				},
			},
			"file.path",
			"README.md",
		},
		{
			"invalid file class in plan",
			validSpec,
			domain.Plan{
				Ops: []domain.FileOp{
					{Kind: domain.OpWriteFile, Path: "README.md", Class: "readonly", PackID: "core"},
				},
			},
			"file.class",
			"readonly",
		},
		{
			"file pack id not listed in spec",
			validSpec,
			domain.Plan{
				Ops: []domain.FileOp{
					{Kind: domain.OpWriteFile, Path: "apps/api/main.go", Class: domain.ClassOwned, PackID: "api-go"},
				},
			},
			"file.pack_id",
			"api-go",
		},
		{
			"empty plan file pack id",
			validSpec,
			domain.Plan{
				Ops: []domain.FileOp{
					{Kind: domain.OpWriteFile, Path: "README.md", Class: domain.ClassOwned},
				},
			},
			"file.pack_id",
			"",
		},
	}

	for _, tc := range tests {
		t.Run(tc.name, func(t *testing.T) {
			_, err := domain.BuildLock(tc.spec, tc.plan)
			assertValidationField(t, err, tc.field, tc.value)
		})
	}

	lock, err := domain.BuildLock(validSpec, validPlan)
	if err != nil {
		t.Fatalf("BuildLock(valid) unexpected error: %v", err)
	}
	if len(lock.Files) != 1 || lock.Files[0].Path != "README.md" {
		t.Fatalf("unexpected lock files: %+v", lock.Files)
	}
}

func TestNewLockValidatesAndClones(t *testing.T) {
	hash := sha256Hex([]byte("hello\n"))
	input := domain.Lock{
		ToolVersion:     "0.1.0",
		ManifestVersion: "0.2.0",
		Packs:           []domain.LockPack{{ID: "core", Version: "0.1.0"}},
		Files:           []domain.LockFile{{Path: "README.md", Class: domain.ClassOwned, SHA256: hash}},
	}
	got, err := domain.NewLock(input)
	if err != nil {
		t.Fatalf("NewLock() unexpected error: %v", err)
	}
	if !reflect.DeepEqual(got, input) {
		t.Fatalf("NewLock() = %+v, want %+v", got, input)
	}

	input.Packs[0].Version = "mutated"
	input.Files[0].Path = "mutated"
	if got.Packs[0].Version != "0.1.0" || got.Files[0].Path != "README.md" {
		t.Fatalf("mutating input mutated returned lock: %+v", got)
	}
}

func TestNewLockAcceptsEmptyCollections(t *testing.T) {
	got, err := domain.NewLock(domain.Lock{
		ToolVersion:     "0.1.0",
		ManifestVersion: "0.1.0",
	})
	if err != nil {
		t.Fatalf("NewLock() unexpected error: %v", err)
	}
	if got.Packs != nil || got.Files != nil {
		t.Fatalf("expected nil Packs and Files, got %+v", got)
	}
}

func TestNewLockRejectsInvalidFields(t *testing.T) {
	hash := sha256Hex([]byte("hello\n"))
	tests := []struct {
		name  string
		lock  domain.Lock
		field string
		value string
	}{
		{
			"missing tool version",
			domain.Lock{ManifestVersion: "0.1.0"},
			"tool_version",
			"",
		},
		{
			"invalid file path",
			domain.Lock{
				ToolVersion:     "0.1.0",
				ManifestVersion: "0.1.0",
				Files:           []domain.LockFile{{Path: "/abs", Class: domain.ClassOwned, SHA256: hash}},
			},
			"file.path",
			"/abs",
		},
		{
			"duplicate file path",
			domain.Lock{
				ToolVersion:     "0.1.0",
				ManifestVersion: "0.1.0",
				Files: []domain.LockFile{
					{Path: "README.md", Class: domain.ClassOwned, SHA256: hash},
					{Path: "README.md", Class: domain.ClassManaged, SHA256: hash},
				},
			},
			"file.path",
			"README.md",
		},
		{
			"invalid file class",
			domain.Lock{
				ToolVersion:     "0.1.0",
				ManifestVersion: "0.1.0",
				Files:           []domain.LockFile{{Path: "README.md", Class: "readonly", SHA256: hash}},
			},
			"file.class",
			"readonly",
		},
		{
			"invalid sha256 length",
			domain.Lock{
				ToolVersion:     "0.1.0",
				ManifestVersion: "0.1.0",
				Files:           []domain.LockFile{{Path: "README.md", Class: domain.ClassOwned, SHA256: "abc"}},
			},
			"file.sha256",
			"abc",
		},
		{
			"uppercase sha256 rejected",
			domain.Lock{
				ToolVersion:     "0.1.0",
				ManifestVersion: "0.1.0",
				Files: []domain.LockFile{
					{Path: "README.md", Class: domain.ClassOwned, SHA256: "AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA"},
				},
			},
			"file.sha256",
			"AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA",
		},
	}

	for _, tc := range tests {
		t.Run(tc.name, func(t *testing.T) {
			_, err := domain.NewLock(tc.lock)
			assertValidationField(t, err, tc.field, tc.value)
		})
	}
}
