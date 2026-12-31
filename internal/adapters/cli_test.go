package adapters

import (
	"bytes"
	"errors"
	"io"
	"os"
	"path/filepath"
	"strings"
	"testing"

	"plinth/internal/app"
)

type errWriter struct {
	err error
}

func (w errWriter) Write([]byte) (int, error) {
	return 0, w.err
}

func TestRunHelpAndErrors(t *testing.T) {
	t.Run("help flags succeed and print usage", func(t *testing.T) {
		for _, args := range [][]string{{"--help"}, {"-h"}, {"new", "--help"}, {"new", "-h"}} {
			var stdout, stderr bytes.Buffer
			code := Run(args, "dev", &stdout, &stderr)
			if code != 0 {
				t.Errorf("Run(%v) = %d, want 0 (stderr: %s)", args, code, stderr.String())
			}
			if !strings.Contains(stdout.String(), "plinth") {
				t.Errorf("Run(%v) stdout = %q, want usage text", args, stdout.String())
			}
			if stderr.Len() != 0 {
				t.Errorf("Run(%v) stderr = %q, want empty", args, stderr.String())
			}
		}
	})

	t.Run("rejects missing command and unknown command", func(t *testing.T) {
		for _, args := range [][]string{{}, {"unknown"}} {
			var stdout, stderr bytes.Buffer
			code := Run(args, "dev", &stdout, &stderr)
			if code == 0 {
				t.Errorf("Run(%v) = 0, want non-zero", args)
			}
			if stderr.Len() == 0 {
				t.Errorf("Run(%v) expected error message on stderr", args)
			}
		}
	})

	t.Run("rejects bad new flag syntax and positional counts", func(t *testing.T) {
		cases := [][]string{
			{"new"},
			{"new", "a", "b"},
			{"new", "--unknown", "demo"},
			{"new", "demo", "--api"},
			{"new", "demo", "--api", "--web"},
			{"new", "demo", "--api="},
			{"new", "demo", "--web="},
			{"new", "demo", "--owner="},
			{"new", "demo", "--signer-key="},
			{"new", "demo", "--packs-dir="},
			{"new", "--", "-demo", "extra"},
		}
		for _, args := range cases {
			var stdout, stderr bytes.Buffer
			code := Run(args, "dev", &stdout, &stderr)
			if code == 0 {
				t.Errorf("Run(%v) = 0, want non-zero", args)
			}
			if stderr.Len() == 0 {
				t.Errorf("Run(%v) expected stderr output", args)
			}
		}
	})

	t.Run("supports flags before and after name and honors --", func(t *testing.T) {
		dir := t.TempDir()
		t.Chdir(dir)
		var stdout, stderr bytes.Buffer
		code := Run([]string{"new", "demo"}, "1.2.3", &stdout, &stderr)
		if code != 0 {
			t.Fatalf("Run() = %d, stderr=%s", code, stderr.String())
		}
		data, err := os.ReadFile(filepath.Join(dir, "demo", ".plinth", "lock.toml"))
		if err != nil {
			t.Fatalf("read lock.toml: %v", err)
		}
		lock, err := DecodeLock(data)
		if err != nil {
			t.Fatalf("DecodeLock() error: %v", err)
		}
		if lock.ToolVersion != "1.2.3" {
			t.Fatalf("ToolVersion = %q, want 1.2.3", lock.ToolVersion)
		}
		if len(lock.Packs) != 1 || lock.Packs[0] != (app.LockPack{ID: "core", Version: "1.2.3"}) {
			t.Fatalf("Packs = %+v, want [{ID:core Version:1.2.3}]", lock.Packs)
		}

		var out2, err2 bytes.Buffer
		code = Run([]string{"new", "--owner", "alice", "--", "second"}, "dev", &out2, &err2)
		if code != 0 {
			t.Fatalf("Run(second) = %d, stderr=%s", code, err2.String())
		}
		if _, err := os.Stat(filepath.Join(dir, "second", ".github", "CODEOWNERS")); err != nil {
			t.Fatalf("expected .github/CODEOWNERS: %v", err)
		}

		packsDir := filepath.Join(dir, "packs")
		for rel, content := range map[string]string{
			"core/pack.toml":       "id = \"core\"\nkind = \"core\"\nplaceholders = [\"signer\"]\ndefault_class = \"managed\"\n",
			"core/files/s.txt":     "<% .signer %>\n",
			"api-go/pack.toml":     "id = \"api-go\"\nkind = \"api\"\ndefault_class = \"owned\"\n",
			"api-go/files/a.txt":   "api\n",
			"web-ts/pack.toml":     "id = \"web-ts\"\nkind = \"web\"\ndefault_class = \"owned\"\n",
			"web-ts/files/web.txt": "web\n",
		} {
			full := filepath.Join(packsDir, rel)
			if err := os.MkdirAll(filepath.Dir(full), 0o750); err != nil {
				t.Fatal(err)
			}
			if err := os.WriteFile(full, []byte(content), 0o600); err != nil {
				t.Fatal(err)
			}
		}
		pubKey := filepath.Join(dir, "owner.pub")
		if err := os.WriteFile(pubKey, []byte("ssh-ed25519 AAAATest owner@example.test\n"), 0o600); err != nil {
			t.Fatal(err)
		}
		var out3, err3 bytes.Buffer
		code = Run([]string{"new", "full", "--packs-dir", packsDir, "--api", "api-go", "--web", "web-ts", "--signer-key", pubKey}, "2.0.0", &out3, &err3)
		if code != 0 {
			t.Fatalf("Run(full) = %d, stderr=%s", code, err3.String())
		}
		gotSigner, err := os.ReadFile(filepath.Join(dir, "full", "s.txt"))
		if err != nil {
			t.Fatal(err)
		}
		if string(gotSigner) != "owner@example.test ssh-ed25519 AAAATest\n" {
			t.Fatalf("s.txt = %q", string(gotSigner))
		}
	})

	t.Run("validates name, owner, signer, dependencies, and target state", func(t *testing.T) {
		dir := t.TempDir()
		t.Chdir(dir)
		badKey := filepath.Join(dir, "priv")
		if err := os.WriteFile(badKey, []byte("-----BEGIN OPENSSH PRIVATE KEY-----\n"), 0o600); err != nil {
			t.Fatal(err)
		}
		for _, args := range [][]string{
			{"new", "a/b"},
			{"new", "demo", "--owner", "bad_login"},
			{"new", "demo", "--signer-key", badKey},
		} {
			var stdout, stderr bytes.Buffer
			if code := Run(args, "dev", &stdout, &stderr); code == 0 {
				t.Errorf("Run(%v) = 0, want non-zero", args)
			}
		}

		sentinel := errors.New("dep boom")
		deps := defaultCLIDeps()
		deps.selectPacks = func(string) (*FSPackSource, error) { return nil, sentinel }
		if err := runNewWithDeps(newCommandOptions{name: "demo"}, "dev", deps); !errors.Is(err, sentinel) {
			t.Fatalf("expected selectPacks error, got %v", err)
		}

		deps = defaultCLIDeps()
		deps.loadManifest = func() (app.Manifest, error) { return app.Manifest{}, sentinel }
		if err := runNewWithDeps(newCommandOptions{name: "demo"}, "dev", deps); !errors.Is(err, sentinel) {
			t.Fatalf("expected loadManifest error, got %v", err)
		}

		deps = defaultCLIDeps()
		deps.encodeLock = func(io.Writer, app.Lock) error { return sentinel }
		if err := runNewWithDeps(newCommandOptions{name: "demo"}, "dev", deps); !errors.Is(err, sentinel) {
			t.Fatalf("expected encodeLock error, got %v", err)
		}

		if _, err := attachLockFile(app.Plan{}, newCommandOptions{name: "demo"}, "", "0.1.0", EncodeLock); err == nil {
			t.Fatal("expected BuildLock error for empty tool version")
		}

		nonEmpty := filepath.Join(dir, "existing")
		if err := os.Mkdir(nonEmpty, 0o750); err != nil {
			t.Fatal(err)
		}
		if err := os.WriteFile(filepath.Join(nonEmpty, "keep"), []byte("1"), 0o600); err != nil {
			t.Fatal(err)
		}
		deps = defaultCLIDeps()
		if err := runNewWithDeps(newCommandOptions{name: "existing"}, "dev", deps); err == nil {
			t.Fatal("expected error for non-empty target")
		}

		failOps := defaultFSOps()
		failOps.rename = func(string, string) error { return sentinel }
		deps = defaultCLIDeps()
		deps.newFS = func() *OSFileSystem { return newOSFileSystemWithOps(failOps) }
		if err := runNewWithDeps(newCommandOptions{name: "rename-fail"}, "dev", deps); !errors.Is(err, sentinel) {
			t.Fatalf("expected apply error, got %v", err)
		}

		writeLine(errWriter{err: sentinel}, "ignored")
	})

	t.Run("rejects lock path conflict in override pack", func(t *testing.T) {
		root := t.TempDir()
		packsDir := filepath.Join(root, "packs")
		if err := os.MkdirAll(filepath.Join(packsDir, "core", "files", ".plinth"), 0o750); err != nil {
			t.Fatal(err)
		}
		if err := os.WriteFile(filepath.Join(packsDir, "core", "pack.toml"),
			[]byte("id = \"core\"\nkind = \"core\"\ndefault_class = \"managed\"\n"), 0o600); err != nil {
			t.Fatal(err)
		}
		if err := os.WriteFile(filepath.Join(packsDir, "core", "files", ".plinth", "lock.toml"),
			[]byte("override\n"), 0o600); err != nil {
			t.Fatal(err)
		}
		t.Chdir(root)
		var stdout, stderr bytes.Buffer
		code := Run([]string{"new", "demo", "--packs-dir", packsDir}, "dev", &stdout, &stderr)
		if code == 0 {
			t.Fatal("expected non-zero exit for .plinth/lock.toml conflict")
		}
		if !strings.Contains(stderr.String(), ".plinth/lock.toml") {
			t.Fatalf("stderr = %q, want .plinth/lock.toml", stderr.String())
		}
	})
}

func TestMainCallsExitOnlyOnNonZero(t *testing.T) {
	var stdout, stderr bytes.Buffer
	exitCode := -1
	Main([]string{"--help"}, "dev", &stdout, &stderr, func(code int) {
		exitCode = code
	})
	if exitCode != -1 {
		t.Fatalf("exit called with %d on success", exitCode)
	}

	stdout.Reset()
	stderr.Reset()
	Main([]string{"unknown"}, "dev", &stdout, &stderr, func(code int) {
		exitCode = code
	})
	if exitCode == -1 || exitCode == 0 {
		t.Fatalf("exit called with %d, want non-zero", exitCode)
	}
}
