package domain_test

import (
	"errors"
	"maps"
	"slices"
	"strings"
	"testing"

	"plinth/internal/domain"
)

func TestValidateProjectName(t *testing.T) {
	t.Run("accepts single directory names", func(t *testing.T) {
		for _, name := range []string{"demo", "my-app", "My_App.1", "a", "123"} {
			if err := domain.ValidateProjectName(name); err != nil {
				t.Errorf("ValidateProjectName(%q) unexpected error: %v", name, err)
			}
		}
	})

	t.Run("rejects invalid directory names", func(t *testing.T) {
		for _, name := range []string{"", "   ", ".", "..", "a/b", "/demo", "demo/", "a\x00b"} {
			err := domain.ValidateProjectName(name)
			var got *domain.ValidationError
			if !errors.As(err, &got) || got.Field != "name" {
				t.Errorf("ValidateProjectName(%q) = %v, want ValidationError on name", name, err)
			}
		}
	})
}

func TestDeriveRootPackage(t *testing.T) {
	cases := []struct {
		name string
		want string
		ok   bool
	}{
		{name: "demo", want: "demo", ok: true},
		{name: "my-app", want: "myapp", ok: true},
		{name: "My_App.Core", want: "myappcore", ok: true},
		{name: "api2", want: "api2", ok: true},
		{name: "123app", want: "", ok: false},
		{name: "123", want: "", ok: false},
		{name: "---", want: "", ok: false},
		{name: "é", want: "", ok: false},
		{name: "a-é-b", want: "ab", ok: true},
	}

	for _, tc := range cases {
		got, ok := domain.DeriveRootPackage(tc.name)
		if got != tc.want || ok != tc.ok {
			t.Errorf("DeriveRootPackage(%q) = (%q, %v), want (%q, %v)", tc.name, got, ok, tc.want, tc.ok)
		}
	}
}

func TestBuildPlaceholders(t *testing.T) {
	t.Run("includes root_package when valid", func(t *testing.T) {
		got := domain.BuildPlaceholders("my-app", "alice ssh-ed25519 AAAA")
		wantKeys := []string{"project_name", "root_package", "signer"}
		if keys := slices.Sorted(maps.Keys(got)); !slices.Equal(keys, wantKeys) {
			t.Fatalf("keys = %v, want %v", keys, wantKeys)
		}
		if got["project_name"] != "my-app" || got["root_package"] != "myapp" || got["signer"] != "alice ssh-ed25519 AAAA" {
			t.Fatalf("unexpected values: %v", got)
		}
	})

	t.Run("omits root_package when empty or leading digit", func(t *testing.T) {
		got := domain.BuildPlaceholders("123-app", "")
		wantKeys := []string{"project_name", "signer"}
		if keys := slices.Sorted(maps.Keys(got)); !slices.Equal(keys, wantKeys) {
			t.Fatalf("keys = %v, want %v", keys, wantKeys)
		}
		if got["project_name"] != "123-app" || got["signer"] != "" {
			t.Fatalf("unexpected values: %v", got)
		}
	})
}

func TestValidateOwnerLogin(t *testing.T) {
	t.Run("accepts valid GitHub logins", func(t *testing.T) {
		maxLen := strings.Repeat("a", 39)
		for _, login := range []string{"a", "danpamine", "Octo-Cat1", "a-", maxLen} {
			if err := domain.ValidateOwnerLogin(login); err != nil {
				t.Errorf("ValidateOwnerLogin(%q) unexpected error: %v", login, err)
			}
		}
	})

	t.Run("rejects invalid GitHub logins", func(t *testing.T) {
		tooLong := strings.Repeat("a", 40)
		for _, login := range []string{"", "-alice", "alice_bob", "alice.bob", "alice bob", "@alice", tooLong} {
			err := domain.ValidateOwnerLogin(login)
			var got *domain.ValidationError
			if !errors.As(err, &got) || got.Field != "owner" {
				t.Errorf("ValidateOwnerLogin(%q) = %v, want ValidationError on owner", login, err)
			}
		}
	})
}

func TestBuildCodeOwners(t *testing.T) {
	plan := domain.Plan{
		Ops: []domain.FileOp{
			{Kind: domain.OpCreateDir, Path: "docs", Mode: domain.ModeDir, PackID: "core"},
			{Kind: domain.OpWriteFile, Path: "z.md", Class: domain.ClassProtected, Mode: domain.ModeFile, PackID: "core"},
			{Kind: domain.OpWriteFile, Path: "README.md", Class: domain.ClassManaged, Mode: domain.ModeFile, PackID: "core"},
			{Kind: domain.OpWriteFile, Path: "AGENTS.md", Class: domain.ClassProtected, Mode: domain.ModeFile, PackID: "core"},
			{Kind: domain.OpWriteFile, Path: "apps/api/main.go", Class: domain.ClassOwned, Mode: domain.ModeFile, PackID: "api-go"},
		},
	}

	op, err := domain.BuildCodeOwners(plan, "danpamine")
	if err != nil {
		t.Fatalf("BuildCodeOwners() unexpected error: %v", err)
	}
	want := "/.github/CODEOWNERS @danpamine\n/AGENTS.md @danpamine\n/z.md @danpamine\n"
	if op.Path != ".github/CODEOWNERS" || op.Class != domain.ClassProtected || op.Mode != domain.ModeFile {
		t.Fatalf("unexpected op metadata: %+v", op)
	}
	if string(op.Content) != want {
		t.Fatalf("content = %q, want %q", string(op.Content), want)
	}

	t.Run("lists only CODEOWNERS when no other protected files exist", func(t *testing.T) {
		noProtected := domain.Plan{
			Ops: []domain.FileOp{
				{Kind: domain.OpWriteFile, Path: "README.md", Class: domain.ClassManaged, Mode: domain.ModeFile, PackID: "core"},
			},
		}
		selfOnlyOp, selfOnlyErr := domain.BuildCodeOwners(noProtected, "danpamine")
		if selfOnlyErr != nil {
			t.Fatalf("BuildCodeOwners() unexpected error: %v", selfOnlyErr)
		}
		wantSelf := "/.github/CODEOWNERS @danpamine\n"
		if string(selfOnlyOp.Content) != wantSelf {
			t.Fatalf("content = %q, want %q", string(selfOnlyOp.Content), wantSelf)
		}
	})

	t.Run("rejects invalid owner login", func(t *testing.T) {
		if _, err := domain.BuildCodeOwners(plan, "-bad"); err == nil {
			t.Fatal("expected error for invalid owner login")
		}
	})
}

func TestAppendFileOp(t *testing.T) {
	base := domain.Plan{
		Ops: []domain.FileOp{
			{Kind: domain.OpWriteFile, Path: "README.md", Class: domain.ClassManaged, Mode: domain.ModeFile, PackID: "core"},
		},
	}

	t.Run("appends and sorts", func(t *testing.T) {
		updated, err := domain.AppendFileOp(base, domain.FileOp{
			Kind:   domain.OpWriteFile,
			Path:   ".plinth/lock.toml",
			Class:  domain.ClassManaged,
			Mode:   domain.ModeFile,
			PackID: "core",
		})
		if err != nil {
			t.Fatalf("AppendFileOp() unexpected error: %v", err)
		}
		if len(updated.Ops) != 2 || updated.Ops[0].Path != ".plinth/lock.toml" || updated.Ops[1].Path != "README.md" {
			t.Fatalf("unexpected ops: %+v", updated.Ops)
		}
	})

	t.Run("rejects conflict inside base plan", func(t *testing.T) {
		dup := domain.Plan{
			Ops: []domain.FileOp{
				{Kind: domain.OpWriteFile, Path: "a.txt", PackID: "core"},
				{Kind: domain.OpWriteFile, Path: "a.txt", PackID: "core"},
			},
		}
		if _, err := domain.AppendFileOp(dup, domain.FileOp{Kind: domain.OpWriteFile, Path: "b.txt", PackID: "core"}); err == nil {
			t.Fatal("expected conflict error")
		}
	})

	t.Run("rejects conflict with extra op", func(t *testing.T) {
		if _, err := domain.AppendFileOp(base, domain.FileOp{Kind: domain.OpWriteFile, Path: "README.md", PackID: "core"}); err == nil {
			t.Fatal("expected conflict error")
		}
	})
}
