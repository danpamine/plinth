package adapters

import (
	"bytes"
	"errors"
	"fmt"
	"io/fs"
	"os"
	"path/filepath"
	"slices"
	"testing"
	"testing/fstest"
)

type errFS struct {
	openErr    error
	statErr    error
	readDirErr error
}

func (f errFS) Open(string) (fs.File, error) {
	if f.openErr != nil {
		return nil, f.openErr
	}
	return nil, fs.ErrNotExist
}

func (f errFS) Stat(string) (fs.FileInfo, error) {
	return nil, f.statErr
}

func (f errFS) ReadDir(string) ([]fs.DirEntry, error) {
	return nil, f.readDirErr
}

type unreadableFileFS struct {
	inner   fstest.MapFS
	failFor string
	err     error
}

func (f unreadableFileFS) Open(name string) (fs.File, error) {
	if name == f.failFor {
		return nil, f.err
	}
	file, err := f.inner.Open(name)
	if err != nil {
		return nil, fmt.Errorf("open %q: %w", name, err)
	}
	return file, nil
}

func TestEmbeddedPacksMatchDiskAndForbidGoFiles(t *testing.T) {
	diskRoot := "packs"
	diskFiles := map[string][]byte{}
	err := filepath.WalkDir(diskRoot, func(path string, entry fs.DirEntry, walkErr error) error {
		if walkErr != nil {
			return walkErr
		}
		if entry.IsDir() {
			return nil
		}
		rel, err := filepath.Rel(diskRoot, path)
		if err != nil {
			return fmt.Errorf("rel %q: %w", path, err)
		}
		rel = filepath.ToSlash(rel)
		if entry.Name() == "go.mod" || filepath.Ext(entry.Name()) == ".go" {
			t.Errorf("embedded pack contains forbidden Go file: %s", rel)
		}
		data, err := fs.ReadFile(os.DirFS(diskRoot), rel)
		if err != nil {
			return fmt.Errorf("read %q: %w", rel, err)
		}
		diskFiles[rel] = data
		return nil
	})
	if err != nil {
		t.Fatalf("walk disk packs: %v", err)
	}

	embedded, err := fs.Sub(embeddedPacks, "packs")
	if err != nil {
		t.Fatalf("fs.Sub(embeddedPacks): %v", err)
	}
	embeddedFiles := map[string][]byte{}
	err = fs.WalkDir(embedded, ".", func(path string, entry fs.DirEntry, walkErr error) error {
		if walkErr != nil {
			return walkErr
		}
		if entry.IsDir() {
			return nil
		}
		data, err := fs.ReadFile(embedded, path)
		if err != nil {
			return fmt.Errorf("read embedded %q: %w", path, err)
		}
		embeddedFiles[path] = data
		return nil
	})
	if err != nil {
		t.Fatalf("walk embedded packs: %v", err)
	}

	if len(embeddedFiles) != len(diskFiles) {
		t.Fatalf("embedded file count = %d, disk = %d", len(embeddedFiles), len(diskFiles))
	}
	for path, want := range diskFiles {
		got, ok := embeddedFiles[path]
		if !ok {
			t.Errorf("missing embedded file %s", path)
			continue
		}
		if !bytes.Equal(got, want) {
			t.Errorf("embedded file %s differs from disk", path)
		}
	}

	source, err := NewEmbeddedPackSource()
	if err != nil {
		t.Fatalf("NewEmbeddedPackSource() unexpected error: %v", err)
	}
	list, err := source.List()
	if err != nil {
		t.Fatalf("List() unexpected error: %v", err)
	}
	if !slices.Equal(list, []string{"core"}) {
		t.Fatalf("List() = %v, want [core]", list)
	}
	core, err := source.Load("core")
	if err != nil {
		t.Fatalf("Load(core) unexpected error: %v", err)
	}
	if core.Pack.ID != "core" || core.Pack.Kind != "core" {
		t.Fatalf("unexpected core pack: %+v", core.Pack)
	}
	if !slices.Equal(core.Pack.EmptyDirs, []string{"infra"}) {
		t.Fatalf("core EmptyDirs = %v, want [infra]", core.Pack.EmptyDirs)
	}
	wantFiles := []string{
		".agents/agents/architecture-auditor.md",
		".agents/agents/spec-architect.md",
		".agents/agents/tdd-test-engineer.md",
		".claude/agents/architecture-auditor.md",
		".claude/agents/spec-architect.md",
		".claude/agents/tdd-test-engineer.md",
		".claude/settings.json",
		".devsecops/steps/specs-structure.sh",
		".opencode/agents/architecture-auditor.md",
		".opencode/agents/spec-architect.md",
		".opencode/agents/tdd-test-engineer.md",
		".opencode/opencode.jsonc",
		"AGENTS.md",
		"CLAUDE.md",
		"README.md.tmpl",
		"config/commit-scopes.txt",
		"docs/runbooks/antigravity-cli.md",
		"hooks/commit-msg",
		"hooks/post-commit",
		"hooks/pre-commit",
		"hooks/pre-push",
		"hooks/tests/commit-msg.test.sh",
		"hooks/tests/pipeline-hooks.test.sh",
		"hooks/tests/post-commit.test.sh",
		"specs/README.md",
		"specs/_template/contracts/.gitkeep",
		"specs/_template/spec.md",
		"specs/_template/tasks.md",
		"tests/agents-parity.test.sh",
	}
	gotFiles := make([]string, len(core.Files))
	for i, file := range core.Files {
		gotFiles[i] = file.Path
	}
	if !slices.Equal(gotFiles, wantFiles) {
		t.Fatalf("core files = %v, want %v", gotFiles, wantFiles)
	}
}

func TestFSPackSourceLoadsAndValidates(t *testing.T) {
	t.Run("lists sorted pack directories and loads pack without files dir", func(t *testing.T) {
		fsys := fstest.MapFS{
			"core/pack.toml": &fstest.MapFile{
				Data: []byte("id = \"core\"\nkind = \"core\"\ndefault_class = \"managed\"\n"),
			},
			"api-custom/pack.toml": &fstest.MapFile{
				Data: []byte("id = \"api-custom\"\nkind = \"api\"\ndefault_class = \"owned\"\n"),
			},
			"api-custom/files/sub/a.txt": &fstest.MapFile{Data: []byte("hello\n")},
		}
		source := NewFSPackSource(fsys)
		list, err := source.List()
		if err != nil {
			t.Fatalf("List() unexpected error: %v", err)
		}
		if !slices.Equal(list, []string{"api-custom", "core"}) {
			t.Fatalf("List() = %v, want [api-custom core]", list)
		}
		core, err := source.Load("core")
		if err != nil {
			t.Fatalf("Load(core) unexpected error: %v", err)
		}
		if len(core.Files) != 0 {
			t.Fatalf("expected no files for core, got %v", core.Files)
		}
		api, err := source.Load("api-custom")
		if err != nil {
			t.Fatalf("Load(api-custom) unexpected error: %v", err)
		}
		if len(api.Files) != 1 || api.Files[0].Path != "sub/a.txt" {
			t.Fatalf("api files = %+v", api.Files)
		}
	})

	t.Run("rejects invalid sub directory and filesystem errors", func(t *testing.T) {
		sentinel := errors.New("boom")
		if _, err := newSubPackSource(fstest.MapFS{}, "../bad"); err == nil {
			t.Fatal("expected error for invalid sub dir")
		}
		if _, err := NewFSPackSource(errFS{readDirErr: sentinel}).List(); !errors.Is(err, sentinel) {
			t.Fatalf("expected wrapped sentinel from List, got %v", err)
		}
		if _, err := NewFSPackSource(errFS{statErr: sentinel}).readPackFiles("core/files"); !errors.Is(err, sentinel) {
			t.Fatalf("expected wrapped sentinel from stat, got %v", err)
		}
		badPack := fstest.MapFS{
			"core/pack.toml": &fstest.MapFile{Data: []byte("bad = true\n")},
		}
		if _, err := NewFSPackSource(badPack).Load("core"); err == nil {
			t.Fatal("expected decode error for invalid pack.toml")
		}
		unreadable := unreadableFileFS{
			inner: fstest.MapFS{
				"core/pack.toml":   &fstest.MapFile{Data: []byte("id = \"core\"\nkind = \"core\"\ndefault_class = \"managed\"\n")},
				"core/files/a.txt": &fstest.MapFile{Data: []byte("hello\n")},
			},
			failFor: "core/files/a.txt",
			err:     sentinel,
		}
		if _, err := NewFSPackSource(unreadable).Load("core"); !errors.Is(err, sentinel) {
			t.Fatalf("expected wrapped sentinel from read file, got %v", err)
		}
		unreadableDir := unreadableFileFS{
			inner: fstest.MapFS{
				"core/pack.toml":       &fstest.MapFile{Data: []byte("id = \"core\"\nkind = \"core\"\ndefault_class = \"managed\"\n")},
				"core/files/sub/a.txt": &fstest.MapFile{Data: []byte("hello\n")},
			},
			failFor: "core/files/sub",
			err:     sentinel,
		}
		if _, err := NewFSPackSource(unreadableDir).Load("core"); !errors.Is(err, sentinel) {
			t.Fatalf("expected wrapped sentinel from unreadable dir, got %v", err)
		}
	})

	t.Run("rejects non-directory entry at packs root", func(t *testing.T) {
		fsys := fstest.MapFS{
			"stray.txt": &fstest.MapFile{Data: []byte("x")},
		}
		source := NewFSPackSource(fsys)
		if _, err := source.List(); err == nil {
			t.Fatal("expected error for stray file in packs root")
		}
	})

	t.Run("rejects symlink inside override packs dir", func(t *testing.T) {
		root := t.TempDir()
		packDir := filepath.Join(root, "core", "files")
		if err := os.MkdirAll(packDir, 0o750); err != nil {
			t.Fatal(err)
		}
		if err := os.WriteFile(filepath.Join(root, "core", "pack.toml"),
			[]byte("id = \"core\"\nkind = \"core\"\ndefault_class = \"managed\"\n"), 0o600); err != nil {
			t.Fatal(err)
		}
		if err := os.Symlink("/dev/null", filepath.Join(packDir, "link")); err != nil {
			t.Fatal(err)
		}
		source := NewFSPackSource(os.DirFS(root))
		if _, err := source.Load("core"); err == nil {
			t.Fatal("expected error for symlink inside pack files")
		}
	})

	t.Run("rejects non-directory files entry and invalid pack.toml", func(t *testing.T) {
		fsys := fstest.MapFS{
			"core/pack.toml": &fstest.MapFile{
				Data: []byte("id = \"core\"\nkind = \"core\"\ndefault_class = \"managed\"\n"),
			},
			"core/files": &fstest.MapFile{Data: []byte("not a dir")},
		}
		source := NewFSPackSource(fsys)
		if _, err := source.Load("core"); err == nil {
			t.Fatal("expected error when files is not a directory")
		}
		if _, err := source.Load("missing"); err == nil {
			t.Fatal("expected error when pack.toml is missing")
		}
	})
}
