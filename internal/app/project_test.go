package app_test

import (
	"errors"
	"slices"
	"testing"

	"plinth/internal/app"
)

func TestNewValidatesProjectNameAndOwner(t *testing.T) {
	core := mustPackInput(t, "core", "core", "managed", nil,
		app.PackFile{Path: "README.md", Content: []byte("core\n")},
	)
	sources := newFakePackSource(core)

	for _, bad := range []string{"", ".", "..", "a/b", "/demo", "demo/"} {
		fileSystem := &fakeFileSystem{empty: true}
		_, err := app.New(sources, fileSystem, app.NewOptions{Name: bad})
		var got *app.ValidationError
		if !errors.As(err, &got) || got.Field != "name" {
			t.Fatalf("New(%q) = %v, want ValidationError on name", bad, err)
		}
		if len(fileSystem.checked) != 0 || len(fileSystem.applied) != 0 {
			t.Fatalf("New(%q) touched filesystem: checked=%v applied=%v", bad, fileSystem.checked, fileSystem.applied)
		}
	}

	t.Run("rejects invalid owner before checking filesystem", func(t *testing.T) {
		fileSystem := &fakeFileSystem{empty: true}
		_, err := app.New(sources, fileSystem, app.NewOptions{Name: "demo", Owner: "-bad"})
		var got *app.ValidationError
		if !errors.As(err, &got) || got.Field != "owner" {
			t.Fatalf("New() = %v, want ValidationError on owner", err)
		}
		if len(fileSystem.checked) != 0 || len(fileSystem.applied) != 0 {
			t.Fatalf("New() touched filesystem: checked=%v applied=%v", fileSystem.checked, fileSystem.applied)
		}
	})
}

func TestNewAddsCodeOwnersWhenOwnerIsGiven(t *testing.T) {
	corePack, err := app.NewPack(app.PackSpec{
		ID:           "core",
		Kind:         "core",
		DefaultClass: "managed",
		Files: map[string]string{
			"AGENTS.md": "protected",
		},
	})
	if err != nil {
		t.Fatalf("NewPack() unexpected error: %v", err)
	}
	core := app.PackInput{
		Pack: corePack,
		Files: []app.PackFile{
			{Path: "AGENTS.md", Content: []byte("rules\n")},
			{Path: "README.md", Content: []byte("hello\n")},
		},
	}

	t.Run("writes CODEOWNERS with protected paths sorted", func(t *testing.T) {
		plan, err := app.New(newFakePackSource(core), &fakeFileSystem{empty: true}, app.NewOptions{
			Name:  "demo",
			Owner: "alice",
		})
		if err != nil {
			t.Fatalf("New() unexpected error: %v", err)
		}
		want := []string{".github/CODEOWNERS", "AGENTS.md", "README.md"}
		if got := planPaths(plan); !slices.Equal(got, want) {
			t.Fatalf("paths = %v, want %v", got, want)
		}
		wantOwners := "/.github/CODEOWNERS @alice\n/AGENTS.md @alice\n"
		if string(plan.Ops[0].Content) != wantOwners {
			t.Fatalf("CODEOWNERS = %q, want %q", string(plan.Ops[0].Content), wantOwners)
		}
		if plan.Ops[0].Class != app.ClassProtected {
			t.Fatalf("CODEOWNERS class = %q, want protected", plan.Ops[0].Class)
		}
	})

	t.Run("fails when pack already defines CODEOWNERS", func(t *testing.T) {
		conflict := mustPackInput(t, "core", "core", "managed", nil,
			app.PackFile{Path: ".github/CODEOWNERS", Content: []byte("existing\n")},
		)
		_, err := app.New(newFakePackSource(conflict), &fakeFileSystem{empty: true}, app.NewOptions{
			Name:  "demo",
			Owner: "alice",
		})
		var got *app.PathConflictError
		if !errors.As(err, &got) || got.Path != ".github/CODEOWNERS" {
			t.Fatalf("expected PathConflictError for .github/CODEOWNERS, got %v", err)
		}
	})
}

func TestAppBuildPlaceholdersAndDeriveRootPackage(t *testing.T) {
	placeholders := app.BuildPlaceholders("my-app", "alice ssh-ed25519 AAAA")
	if placeholders["project_name"] != "my-app" || placeholders["root_package"] != "myapp" {
		t.Fatalf("unexpected placeholders: %v", placeholders)
	}
	if _, ok := app.BuildPlaceholders("123", "")["root_package"]; ok {
		t.Fatal("expected root_package to be omitted for leading-digit name")
	}
	if err := app.ValidateProjectName("demo"); err != nil {
		t.Fatalf("ValidateProjectName(demo) unexpected error: %v", err)
	}
	if err := app.ValidateProjectName("a/b"); err == nil {
		t.Fatal("expected error for nested project name")
	}
	if err := app.ValidateOwnerLogin("alice"); err != nil {
		t.Fatalf("ValidateOwnerLogin(alice) unexpected error: %v", err)
	}
	if err := app.ValidateOwnerLogin("-alice"); err == nil {
		t.Fatal("expected error for invalid owner login")
	}
	plan := app.Plan{
		Ops: []app.FileOp{{Kind: app.OpWriteFile, Path: "a.txt", PackID: app.CorePackID}},
	}
	updated, err := app.AppendFileOp(plan, app.FileOp{Kind: app.OpWriteFile, Path: "b.txt", PackID: app.CorePackID})
	if err != nil || len(updated.Ops) != 2 {
		t.Fatalf("AppendFileOp() = (%+v, %v), want 2 ops", updated.Ops, err)
	}
	if _, err := app.AppendFileOp(plan, app.FileOp{Kind: app.OpWriteFile, Path: "a.txt", PackID: app.CorePackID}); err == nil {
		t.Fatal("expected conflict error from AppendFileOp")
	}
}
