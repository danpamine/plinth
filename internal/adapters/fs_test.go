package adapters

import (
	"bytes"
	"context"
	"errors"
	"fmt"
	"io/fs"
	"os"
	"path/filepath"
	"slices"
	"strings"
	"syscall"
	"testing"

	"plinth/internal/app"
)

func assertParentEntries(t *testing.T, parent string, want ...string) {
	t.Helper()
	entries, err := os.ReadDir(parent)
	if err != nil {
		t.Fatalf("ReadDir(%q) unexpected error: %v", parent, err)
	}
	got := make([]string, len(entries))
	for i, entry := range entries {
		got[i] = entry.Name()
	}
	slices.Sort(want)
	if !slices.Equal(got, want) {
		t.Fatalf("entries in %q = %v, want %v", parent, got, want)
	}
}

func samplePlan() app.Plan {
	return app.Plan{
		Ops: []app.FileOp{
			{
				Kind:    app.OpWriteFile,
				Path:    "AGENTS.md",
				Class:   app.ClassProtected,
				Mode:    app.ModeFile,
				Content: []byte("rules\n"),
				PackID:  "core",
			},
			{
				Kind:    app.OpWriteFile,
				Path:    "hooks/pre-commit",
				Class:   app.ClassProtected,
				Mode:    app.ModeExecutable,
				Content: []byte("#!/usr/bin/env bash\nexit 0\n"),
				PackID:  "core",
			},
			{
				Kind:   app.OpCreateDir,
				Path:   "specs/_template",
				Mode:   app.ModeDir,
				PackID: "core",
			},
			{
				Kind:    app.OpWriteFile,
				Path:    "docs/adr/0001.md",
				Class:   app.ClassManaged,
				Mode:    app.ModeFile,
				Content: []byte("# ADR 0001\n"),
				PackID:  "core",
			},
		},
	}
}

func assertTreeMatches(t *testing.T, root string, plan app.Plan) {
	t.Helper()
	for _, op := range plan.Ops {
		fullPath := filepath.Join(root, filepath.FromSlash(op.Path))
		info, err := os.Stat(fullPath)
		if err != nil {
			t.Fatalf("Stat(%q) unexpected error: %v", op.Path, err)
		}
		switch op.Kind {
		case app.OpCreateDir:
			if !info.IsDir() {
				t.Fatalf("%q is not a directory", op.Path)
			}
		case app.OpWriteFile:
			if info.IsDir() {
				t.Fatalf("%q is a directory, want file", op.Path)
			}
			got, readErr := fs.ReadFile(os.DirFS(root), op.Path)
			if readErr != nil {
				t.Fatalf("ReadFile(%q) unexpected error: %v", op.Path, readErr)
			}
			if !bytes.Equal(got, op.Content) {
				t.Fatalf("content of %q = %q, want %q", op.Path, got, op.Content)
			}
			wantMode := op.Mode
			if wantMode == 0 {
				wantMode = app.ModeFile
			}
			if info.Mode().Perm() != wantMode {
				t.Fatalf("mode of %q = %o, want %o", op.Path, info.Mode().Perm(), wantMode)
			}
		default:
			t.Fatalf("unexpected op kind %q", op.Kind)
		}
	}
}

func TestOSFileSystemIsEmpty(t *testing.T) {
	fileSystem := NewOSFileSystem()

	t.Run("missing directory", func(t *testing.T) {
		target := filepath.Join(t.TempDir(), "missing")
		empty, err := fileSystem.IsEmpty(target)
		if err != nil || !empty {
			t.Fatalf("IsEmpty(missing) = (%t, %v), want (true, nil)", empty, err)
		}
	})

	t.Run("empty directory", func(t *testing.T) {
		target := filepath.Join(t.TempDir(), "empty")
		if err := os.Mkdir(target, 0o750); err != nil {
			t.Fatalf("Mkdir unexpected error: %v", err)
		}
		empty, err := fileSystem.IsEmpty(target)
		if err != nil || !empty {
			t.Fatalf("IsEmpty(empty) = (%t, %v), want (true, nil)", empty, err)
		}
	})

	t.Run("non-empty directory", func(t *testing.T) {
		target := filepath.Join(t.TempDir(), "nonempty")
		if err := os.Mkdir(target, 0o750); err != nil {
			t.Fatalf("Mkdir unexpected error: %v", err)
		}
		if err := os.WriteFile(filepath.Join(target, "keep.txt"), []byte("keep"), 0o600); err != nil {
			t.Fatalf("WriteFile unexpected error: %v", err)
		}
		empty, err := fileSystem.IsEmpty(target)
		if err != nil || empty {
			t.Fatalf("IsEmpty(nonempty) = (%t, %v), want (false, nil)", empty, err)
		}
	})

	t.Run("regular file", func(t *testing.T) {
		target := filepath.Join(t.TempDir(), "file")
		if err := os.WriteFile(target, []byte("data"), 0o600); err != nil {
			t.Fatalf("WriteFile unexpected error: %v", err)
		}
		empty, err := fileSystem.IsEmpty(target)
		if err != nil || empty {
			t.Fatalf("IsEmpty(file) = (%t, %v), want (false, nil)", empty, err)
		}
	})

	t.Run("dangling symlink", func(t *testing.T) {
		parent := t.TempDir()
		target := filepath.Join(parent, "dangling")
		if err := os.Symlink(filepath.Join(parent, "nowhere"), target); err != nil {
			t.Fatalf("Symlink unexpected error: %v", err)
		}
		empty, err := fileSystem.IsEmpty(target)
		if err != nil || empty {
			t.Fatalf("IsEmpty(dangling) = (%t, %v), want (false, nil)", empty, err)
		}
	})

	t.Run("symlink to directory", func(t *testing.T) {
		parent := t.TempDir()
		realDir := filepath.Join(parent, "real")
		if err := os.Mkdir(realDir, 0o750); err != nil {
			t.Fatalf("Mkdir unexpected error: %v", err)
		}
		target := filepath.Join(parent, "link")
		if err := os.Symlink(realDir, target); err != nil {
			t.Fatalf("Symlink unexpected error: %v", err)
		}
		empty, err := fileSystem.IsEmpty(target)
		if err != nil || empty {
			t.Fatalf("IsEmpty(link) = (%t, %v), want (false, nil)", empty, err)
		}
	})

	t.Run("blank path", func(t *testing.T) {
		_, err := fileSystem.IsEmpty("   ")
		var got *app.ValidationError
		if !errors.As(err, &got) || got.Field != "target" {
			t.Fatalf("expected ValidationError for target, got %T: %v", err, err)
		}
	})

	t.Run("stat error", func(t *testing.T) {
		sentinel := errors.New("lstat boom")
		injected := newOSFileSystemWithOps(defaultFSOps())
		injected.ops.lstat = func(string) (fs.FileInfo, error) {
			return nil, sentinel
		}
		_, err := injected.IsEmpty("demo")
		if !errors.Is(err, sentinel) {
			t.Fatalf("expected wrapped sentinel, got %v", err)
		}
	})

	t.Run("read dir error", func(t *testing.T) {
		sentinel := errors.New("readdir boom")
		target := t.TempDir()
		injected := newOSFileSystemWithOps(defaultFSOps())
		injected.ops.readDir = func(string) ([]os.DirEntry, error) {
			return nil, sentinel
		}
		_, err := injected.IsEmpty(target)
		if !errors.Is(err, sentinel) {
			t.Fatalf("expected wrapped sentinel, got %v", err)
		}
	})
}

func TestOSFileSystemApplyFailsWhenTargetNotEmpty(t *testing.T) {
	fileSystem := NewOSFileSystem()

	t.Run("non-empty directory is untouched", func(t *testing.T) {
		parent := t.TempDir()
		target := filepath.Join(parent, "demo")
		if err := os.Mkdir(target, 0o750); err != nil {
			t.Fatalf("Mkdir unexpected error: %v", err)
		}
		existing := filepath.Join(target, "keep.txt")
		if err := os.WriteFile(existing, []byte("original"), 0o600); err != nil {
			t.Fatalf("WriteFile unexpected error: %v", err)
		}

		err := fileSystem.Apply(target, samplePlan())
		var targetErr *app.TargetNotEmptyError
		if !errors.As(err, &targetErr) {
			t.Fatalf("expected *app.TargetNotEmptyError, got %T: %v", err, err)
		}
		if targetErr.Target != target {
			t.Fatalf("Target = %q, want %q", targetErr.Target, target)
		}
		assertParentEntries(t, parent, "demo")
		assertParentEntries(t, target, "keep.txt")
		got, readErr := fs.ReadFile(os.DirFS(target), "keep.txt")
		if readErr != nil || string(got) != "original" {
			t.Fatalf("existing file = (%q, %v), want (original, nil)", got, readErr)
		}
	})

	t.Run("existing file is untouched", func(t *testing.T) {
		parent := t.TempDir()
		target := filepath.Join(parent, "demo")
		if err := os.WriteFile(target, []byte("original"), 0o600); err != nil {
			t.Fatalf("WriteFile unexpected error: %v", err)
		}

		err := fileSystem.Apply(target, samplePlan())
		var targetErr *app.TargetNotEmptyError
		if !errors.As(err, &targetErr) {
			t.Fatalf("expected *app.TargetNotEmptyError, got %T: %v", err, err)
		}
		assertParentEntries(t, parent, "demo")
	})

	t.Run("blank target rejected before filesystem access", func(t *testing.T) {
		ops := defaultFSOps()
		ops.mkdirTemp = func(string, string) (string, error) {
			t.Fatal("mkdirTemp must not be called for blank target")
			return "", nil
		}
		injected := newOSFileSystemWithOps(ops)
		err := injected.Apply("", samplePlan())
		var got *app.ValidationError
		if !errors.As(err, &got) || got.Field != "target" {
			t.Fatalf("expected ValidationError for target, got %T: %v", err, err)
		}
	})
}

func TestOSFileSystemApplySuccess(t *testing.T) {
	fileSystem := NewOSFileSystem()

	t.Run("writes full tree into missing target", func(t *testing.T) {
		parent := t.TempDir()
		target := filepath.Join(parent, "demo")
		plan := samplePlan()

		if err := fileSystem.Apply(target, plan); err != nil {
			t.Fatalf("Apply() unexpected error: %v", err)
		}
		assertParentEntries(t, parent, "demo")
		assertTreeMatches(t, target, plan)
		info, err := os.Stat(target)
		if err != nil {
			t.Fatalf("Stat(target) unexpected error: %v", err)
		}
		if info.Mode().Perm() != app.ModeDir {
			t.Fatalf("target mode = %o, want %o", info.Mode().Perm(), app.ModeDir)
		}
	})

	t.Run("writes full tree into missing nested parent", func(t *testing.T) {
		parent := t.TempDir()
		target := filepath.Join(parent, "workspace", "projects", "demo")
		plan := samplePlan()

		if err := fileSystem.Apply(target, plan); err != nil {
			t.Fatalf("Apply() unexpected error: %v", err)
		}
		assertParentEntries(t, filepath.Join(parent, "workspace", "projects"), "demo")
		assertTreeMatches(t, target, plan)
	})

	t.Run("writes full tree into existing empty dir and preserves mode", func(t *testing.T) {
		parent := t.TempDir()
		target := filepath.Join(parent, "demo")
		if err := os.Mkdir(target, 0o750); err != nil {
			t.Fatalf("Mkdir unexpected error: %v", err)
		}
		before, err := os.Stat(target)
		if err != nil {
			t.Fatalf("Stat(target) before unexpected error: %v", err)
		}
		plan := samplePlan()

		if err := fileSystem.Apply(target, plan); err != nil {
			t.Fatalf("Apply() unexpected error: %v", err)
		}
		assertParentEntries(t, parent, "demo")
		assertTreeMatches(t, target, plan)
		after, err := os.Stat(target)
		if err != nil {
			t.Fatalf("Stat(target) after unexpected error: %v", err)
		}
		if after.Mode().Perm() != before.Mode().Perm() {
			t.Fatalf("target mode = %o, want %o", after.Mode().Perm(), before.Mode().Perm())
		}
	})

	t.Run("applies default modes when op mode is zero", func(t *testing.T) {
		parent := t.TempDir()
		target := filepath.Join(parent, "demo")
		plan := app.Plan{
			Ops: []app.FileOp{
				{Kind: app.OpCreateDir, Path: "empty"},
				{Kind: app.OpWriteFile, Path: "note.txt", Content: []byte("hi\n")},
			},
		}

		if err := fileSystem.Apply(target, plan); err != nil {
			t.Fatalf("Apply() unexpected error: %v", err)
		}
		assertTreeMatches(t, target, plan)
	})

	t.Run("writes full tree under symlinked parent directory", func(t *testing.T) {
		base := t.TempDir()
		realParent := filepath.Join(base, "real")
		if err := os.Mkdir(realParent, 0o750); err != nil {
			t.Fatalf("Mkdir unexpected error: %v", err)
		}
		linkParent := filepath.Join(base, "link")
		if err := os.Symlink(realParent, linkParent); err != nil {
			t.Fatalf("Symlink unexpected error: %v", err)
		}
		target := filepath.Join(linkParent, "demo")
		plan := samplePlan()

		if err := fileSystem.Apply(target, plan); err != nil {
			t.Fatalf("Apply() unexpected error: %v", err)
		}
		assertParentEntries(t, realParent, "demo")
		assertTreeMatches(t, target, plan)
	})

	t.Run("applies modes independently of restrictive umask", func(t *testing.T) {
		oldMask := syscall.Umask(0o077)
		t.Cleanup(func() {
			syscall.Umask(oldMask)
		})
		parent := t.TempDir()
		target := filepath.Join(parent, "demo")
		plan := samplePlan()
		plan.Ops = append(plan.Ops, app.FileOp{
			Kind:   app.OpCreateDir,
			Path:   "nested/custom",
			Mode:   0o750,
			PackID: "core",
		})

		if err := fileSystem.Apply(target, plan); err != nil {
			t.Fatalf("Apply() unexpected error: %v", err)
		}
		assertTreeMatches(t, target, plan)
		for _, tc := range []struct {
			rel  string
			want fs.FileMode
		}{
			{".", app.ModeDir},
			{"hooks", app.ModeDir},
			{"docs", app.ModeDir},
			{"docs/adr", app.ModeDir},
			{"specs", app.ModeDir},
			{"specs/_template", app.ModeDir},
			{"nested", app.ModeDir},
			{"nested/custom", 0o750},
		} {
			fullPath := filepath.Join(target, filepath.FromSlash(tc.rel))
			info, err := os.Stat(fullPath)
			if err != nil {
				t.Fatalf("Stat(%q) unexpected error: %v", tc.rel, err)
			}
			if !info.IsDir() {
				t.Fatalf("%q is not a directory", tc.rel)
			}
			if info.Mode().Perm() != tc.want {
				t.Fatalf("mode of %q = %o, want %o", tc.rel, info.Mode().Perm(), tc.want)
			}
		}
	})

	t.Run("empty plan creates empty directory", func(t *testing.T) {
		parent := t.TempDir()
		target := filepath.Join(parent, "demo")

		if err := fileSystem.Apply(target, app.Plan{}); err != nil {
			t.Fatalf("Apply() unexpected error: %v", err)
		}
		assertParentEntries(t, parent, "demo")
		assertParentEntries(t, target)
	})
}

func TestOSFileSystemApplyRejectsInvalidOps(t *testing.T) {
	fileSystem := NewOSFileSystem()

	for _, tc := range []struct {
		name string
		op   app.FileOp
	}{
		{"empty path", app.FileOp{Kind: app.OpWriteFile, Path: ""}},
		{"absolute path", app.FileOp{Kind: app.OpWriteFile, Path: "/etc/passwd"}},
		{"dot path", app.FileOp{Kind: app.OpCreateDir, Path: "."}},
		{"parent traversal", app.FileOp{Kind: app.OpWriteFile, Path: "../escape"}},
		{"nested traversal", app.FileOp{Kind: app.OpWriteFile, Path: "a/../b"}},
		{"backslash", app.FileOp{Kind: app.OpWriteFile, Path: `a\b`}},
		{"trailing slash", app.FileOp{Kind: app.OpCreateDir, Path: "dir/"}},
		{"unknown op kind", app.FileOp{Kind: app.OpKind("symlink"), Path: "link"}},
	} {
		t.Run(tc.name, func(t *testing.T) {
			parent := t.TempDir()
			target := filepath.Join(parent, "demo")
			err := fileSystem.Apply(target, app.Plan{Ops: []app.FileOp{tc.op}})
			if err == nil {
				t.Fatalf("expected error for invalid op %+v", tc.op)
			}
			assertParentEntries(t, parent)
		})
	}
}

func TestOSFileSystemApplyFailureLeavesNoPartialOutput(t *testing.T) {
	sentinel := errors.New("injected failure")

	t.Run("write failure in middle of plan leaves parent empty", func(t *testing.T) {
		parent := t.TempDir()
		target := filepath.Join(parent, "demo")
		ops := defaultFSOps()
		calls := 0
		ops.writeFile = func(name string, data []byte, perm fs.FileMode) error {
			calls++
			if calls == 2 {
				return sentinel
			}
			return os.WriteFile(name, data, perm)
		}
		err := newOSFileSystemWithOps(ops).Apply(target, samplePlan())
		if !errors.Is(err, sentinel) {
			t.Fatalf("expected wrapped sentinel, got %v", err)
		}
		assertParentEntries(t, parent)
	})

	t.Run("write failure cleans up created nested parents", func(t *testing.T) {
		parent := t.TempDir()
		target := filepath.Join(parent, "nested", "sub", "demo")
		ops := defaultFSOps()
		ops.writeFile = func(string, []byte, fs.FileMode) error {
			return sentinel
		}
		err := newOSFileSystemWithOps(ops).Apply(target, samplePlan())
		if !errors.Is(err, sentinel) {
			t.Fatalf("expected wrapped sentinel, got %v", err)
		}
		assertParentEntries(t, parent)
	})

	t.Run("chmod failure on directory cleans up stage", func(t *testing.T) {
		parent := t.TempDir()
		target := filepath.Join(parent, "demo")
		ops := defaultFSOps()
		ops.chmod = func(path string, perm fs.FileMode) error {
			if strings.HasSuffix(path, "specs/_template") {
				return sentinel
			}
			return os.Chmod(path, perm)
		}
		err := newOSFileSystemWithOps(ops).Apply(target, samplePlan())
		if !errors.Is(err, sentinel) {
			t.Fatalf("expected wrapped sentinel, got %v", err)
		}
		assertParentEntries(t, parent)
	})

	t.Run("chmod failure on file cleans up stage", func(t *testing.T) {
		parent := t.TempDir()
		target := filepath.Join(parent, "demo")
		ops := defaultFSOps()
		ops.chmod = func(string, fs.FileMode) error {
			return sentinel
		}
		err := newOSFileSystemWithOps(ops).Apply(target, samplePlan())
		if !errors.Is(err, sentinel) {
			t.Fatalf("expected wrapped sentinel, got %v", err)
		}
		assertParentEntries(t, parent)
	})

	t.Run("mkdirAll failure on create dir cleans up stage", func(t *testing.T) {
		parent := t.TempDir()
		target := filepath.Join(parent, "demo")
		ops := defaultFSOps()
		ops.mkdirAll = func(path string, _ fs.FileMode) error {
			if strings.HasSuffix(path, "specs/_template") {
				return sentinel
			}
			return os.MkdirAll(path, 0o750)
		}
		err := newOSFileSystemWithOps(ops).Apply(target, samplePlan())
		if !errors.Is(err, sentinel) {
			t.Fatalf("expected wrapped sentinel, got %v", err)
		}
		assertParentEntries(t, parent)
	})

	t.Run("mkdirAll failure on file parent cleans up stage", func(t *testing.T) {
		parent := t.TempDir()
		target := filepath.Join(parent, "demo")
		ops := defaultFSOps()
		ops.mkdirAll = func(string, fs.FileMode) error {
			return sentinel
		}
		err := newOSFileSystemWithOps(ops).Apply(target, samplePlan())
		if !errors.Is(err, sentinel) {
			t.Fatalf("expected wrapped sentinel, got %v", err)
		}
		assertParentEntries(t, parent)
	})

	t.Run("chmod failure on stage root cleans up stage", func(t *testing.T) {
		parent := t.TempDir()
		target := filepath.Join(parent, "demo")
		ops := defaultFSOps()
		ops.chmod = func(string, fs.FileMode) error {
			return sentinel
		}
		err := newOSFileSystemWithOps(ops).Apply(target, app.Plan{})
		if !errors.Is(err, sentinel) {
			t.Fatalf("expected wrapped sentinel, got %v", err)
		}
		assertParentEntries(t, parent)
	})

	t.Run("rename failure cleans up stage and keeps existing empty target", func(t *testing.T) {
		parent := t.TempDir()
		target := filepath.Join(parent, "demo")
		if err := os.Mkdir(target, 0o750); err != nil {
			t.Fatalf("Mkdir unexpected error: %v", err)
		}
		ops := defaultFSOps()
		ops.rename = func(string, string) error {
			return sentinel
		}
		err := newOSFileSystemWithOps(ops).Apply(target, samplePlan())
		if !errors.Is(err, sentinel) {
			t.Fatalf("expected wrapped sentinel, got %v", err)
		}
		assertParentEntries(t, parent, "demo")
		assertParentEntries(t, target)
	})

	t.Run("target populated before rename fails without overwriting", func(t *testing.T) {
		parent := t.TempDir()
		target := filepath.Join(parent, "demo")
		if err := os.Mkdir(target, 0o750); err != nil {
			t.Fatalf("Mkdir unexpected error: %v", err)
		}
		ops := defaultFSOps()
		ops.rename = func(oldpath, newpath string) error {
			if err := os.WriteFile(filepath.Join(newpath, "race.txt"), []byte("keep"), 0o600); err != nil {
				return fmt.Errorf("write race file: %w", err)
			}
			if err := syscall.Rename(oldpath, newpath); err != nil {
				return fmt.Errorf("rename over raced dir: %w", err)
			}
			return nil
		}
		err := newOSFileSystemWithOps(ops).Apply(target, samplePlan())
		if err == nil {
			t.Fatal("expected rename error when target became non-empty")
		}
		assertParentEntries(t, parent, "demo")
		assertParentEntries(t, target, "race.txt")
	})

	t.Run("abs failure returns wrapped error", func(t *testing.T) {
		parent := t.TempDir()
		target := filepath.Join(parent, "demo")
		ops := defaultFSOps()
		ops.abs = func(string) (string, error) {
			return "", sentinel
		}
		err := newOSFileSystemWithOps(ops).Apply(target, samplePlan())
		if !errors.Is(err, sentinel) {
			t.Fatalf("expected wrapped sentinel, got %v", err)
		}
		assertParentEntries(t, parent)
	})

	t.Run("parent stat failure returns wrapped error", func(t *testing.T) {
		parent := t.TempDir()
		nestedParent := filepath.Join(parent, "nested")
		target := filepath.Join(nestedParent, "demo")
		ops := defaultFSOps()
		ops.stat = func(path string) (fs.FileInfo, error) {
			if path == nestedParent {
				return nil, sentinel
			}
			return os.Stat(path)
		}
		err := newOSFileSystemWithOps(ops).Apply(target, samplePlan())
		if !errors.Is(err, sentinel) {
			t.Fatalf("expected wrapped sentinel, got %v", err)
		}
		assertParentEntries(t, parent)
	})

	t.Run("non-directory parent fails without creating output", func(t *testing.T) {
		parent := t.TempDir()
		fileParent := filepath.Join(parent, "blocker")
		if err := os.WriteFile(fileParent, []byte("file"), 0o600); err != nil {
			t.Fatalf("WriteFile unexpected error: %v", err)
		}
		fileInfo, err := os.Stat(fileParent)
		if err != nil {
			t.Fatalf("Stat unexpected error: %v", err)
		}
		nestedParent := filepath.Join(parent, "nested")
		target := filepath.Join(nestedParent, "demo")
		ops := defaultFSOps()
		ops.stat = func(path string) (fs.FileInfo, error) {
			if path == nestedParent {
				return fileInfo, nil
			}
			return os.Stat(path)
		}
		applyErr := newOSFileSystemWithOps(ops).Apply(target, samplePlan())
		if !errors.Is(applyErr, syscall.ENOTDIR) {
			t.Fatalf("expected ENOTDIR error, got %v", applyErr)
		}
		assertParentEntries(t, parent, "blocker")
	})

	t.Run("parent mkdir failure cleans up created ancestors", func(t *testing.T) {
		parent := t.TempDir()
		target := filepath.Join(parent, "a", "b", "demo")
		ops := defaultFSOps()
		calls := 0
		ops.mkdir = func(path string, perm fs.FileMode) error {
			calls++
			if calls == 2 {
				return sentinel
			}
			return os.Mkdir(path, perm)
		}
		err := newOSFileSystemWithOps(ops).Apply(target, samplePlan())
		if !errors.Is(err, sentinel) {
			t.Fatalf("expected wrapped sentinel, got %v", err)
		}
		assertParentEntries(t, parent)
	})

	t.Run("mkdirTemp failure cleans up created parents", func(t *testing.T) {
		parent := t.TempDir()
		target := filepath.Join(parent, "nested", "demo")
		ops := defaultFSOps()
		ops.mkdirTemp = func(string, string) (string, error) {
			return "", sentinel
		}
		err := newOSFileSystemWithOps(ops).Apply(target, samplePlan())
		if !errors.Is(err, sentinel) {
			t.Fatalf("expected wrapped sentinel, got %v", err)
		}
		assertParentEntries(t, parent)
	})

	t.Run("cleanup errors are joined with original failure", func(t *testing.T) {
		parent := t.TempDir()
		target := filepath.Join(parent, "nested", "demo")
		removeAllErr := errors.New("removeAll boom")
		removeErr := errors.New("remove boom")
		ops := defaultFSOps()
		ops.writeFile = func(string, []byte, fs.FileMode) error {
			return sentinel
		}
		ops.removeAll = func(string) error {
			return removeAllErr
		}
		ops.remove = func(string) error {
			return removeErr
		}
		err := newOSFileSystemWithOps(ops).Apply(target, samplePlan())
		if !errors.Is(err, sentinel) || !errors.Is(err, removeAllErr) || !errors.Is(err, removeErr) {
			t.Fatalf("expected all three errors joined, got %v", err)
		}
	})
}

func TestOSFileSystemApplyContextCancellation(t *testing.T) {
	t.Run("cancels during ops and removes staging directory", func(t *testing.T) {
		parent := t.TempDir()
		target := filepath.Join(parent, "demo")
		ctx, cancel := context.WithCancel(context.Background())
		ops := defaultFSOps()
		origWrite := ops.writeFile
		ops.writeFile = func(name string, data []byte, mode fs.FileMode) error {
			cancel()
			return origWrite(name, data, mode)
		}
		err := newOSFileSystemWithOps(ops).ApplyContext(ctx, target, samplePlan())
		if !errors.Is(err, context.Canceled) {
			t.Fatalf("expected context.Canceled, got %v", err)
		}
		assertParentEntries(t, parent)
	})

	t.Run("cancels before staging dir is created", func(t *testing.T) {
		parent := t.TempDir()
		target := filepath.Join(parent, "demo")
		ctx, cancel := context.WithCancel(context.Background())
		cancel()
		err := NewOSFileSystem().ApplyContext(ctx, target, samplePlan())
		if !errors.Is(err, context.Canceled) {
			t.Fatalf("expected context.Canceled, got %v", err)
		}
		assertParentEntries(t, parent)
	})

	t.Run("cancels after last op and before rename", func(t *testing.T) {
		parent := t.TempDir()
		target := filepath.Join(parent, "demo")
		plan := app.Plan{
			Ops: []app.FileOp{{Kind: app.OpWriteFile, Path: "a.txt", Mode: app.ModeFile, Content: []byte("a")}},
		}
		ctx1, cancel1 := context.WithCancel(context.Background())
		ops1 := defaultFSOps()
		origWrite := ops1.writeFile
		ops1.writeFile = func(name string, data []byte, mode fs.FileMode) error {
			cancel1()
			return origWrite(name, data, mode)
		}
		if err := newOSFileSystemWithOps(ops1).ApplyContext(ctx1, target, plan); !errors.Is(err, context.Canceled) {
			t.Fatalf("expected context.Canceled after last op, got %v", err)
		}
		assertParentEntries(t, parent)

		ctx2, cancel2 := context.WithCancel(context.Background())
		ops2 := defaultFSOps()
		origChmod := ops2.chmod
		ops2.chmod = func(name string, mode fs.FileMode) error {
			err := origChmod(name, mode)
			if mode == app.ModeDir && filepath.Dir(name) == parent {
				cancel2()
			}
			return err
		}
		if err := newOSFileSystemWithOps(ops2).ApplyContext(ctx2, target, app.Plan{}); !errors.Is(err, context.Canceled) {
			t.Fatalf("expected context.Canceled before rename, got %v", err)
		}
		assertParentEntries(t, parent)
	})
}
