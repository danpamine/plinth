package main

import (
	"context"
	"crypto/sha256"
	"encoding/hex"
	"fmt"
	"io/fs"
	"os"
	"os/exec"
	"path/filepath"
	"runtime"
	"slices"
	"strings"
	"syscall"
	"testing"

	"plinth/internal/adapters"
)

func buildPlinthBinary(t *testing.T, withVersion bool) string {
	t.Helper()
	binDir := t.TempDir()
	var cmd *exec.Cmd
	if withVersion {
		cmd = exec.CommandContext(context.Background(), "go", "install", "-ldflags", "-X main.version=1.2.3", ".")
	} else {
		cmd = exec.CommandContext(context.Background(), "go", "install", ".")
	}
	cmd.Env = append(os.Environ(), "GOBIN="+binDir)
	out, err := cmd.CombinedOutput()
	if err != nil {
		t.Fatalf("go install failed: %v\n%s", err, string(out))
	}
	return filepath.Join(binDir, "plinth")
}

func runBinary(workDir, bin string, args ...string) *exec.Cmd {
	cmd := &exec.Cmd{
		Path: bin,
		Args: append([]string{bin}, args...),
		Dir:  workDir,
	}
	return cmd
}

func readFileInDir(t *testing.T, root, rel string) []byte {
	t.Helper()
	data, err := fs.ReadFile(os.DirFS(root), rel)
	if err != nil {
		t.Fatalf("read %s: %v", rel, err)
	}
	return data
}

func sha256Hex(t *testing.T, root, rel string) string {
	t.Helper()
	sum := sha256.Sum256(readFileInDir(t, root, rel))
	return hex.EncodeToString(sum[:])
}

func TestEndToEndNewCommand(t *testing.T) {
	defaultBin := buildPlinthBinary(t, false)
	versionedBin := buildPlinthBinary(t, true)

	t.Run("creates core project with default dev version", func(t *testing.T) {
		work := t.TempDir()
		out, err := runBinary(work, defaultBin, "new", "demo").CombinedOutput()
		if err != nil {
			t.Fatalf("plinth new demo failed: %v\n%s", err, string(out))
		}
		target := filepath.Join(work, "demo")
		for _, dir := range []string{"docs", "infra", "specs"} {
			info, statErr := os.Stat(filepath.Join(target, dir))
			if statErr != nil || !info.IsDir() {
				t.Fatalf("expected dir %s: %v", dir, statErr)
			}
		}
		readme := readFileInDir(t, target, "README.md")
		if string(readme) != "# demo\n" {
			t.Fatalf("README.md = %q, want %q", string(readme), "# demo\n")
		}
		lock, err := adapters.DecodeLock(readFileInDir(t, target, ".plinth/lock.toml"))
		if err != nil {
			t.Fatalf("DecodeLock: %v", err)
		}
		if lock.ToolVersion != "dev" {
			t.Fatalf("ToolVersion = %q, want dev", lock.ToolVersion)
		}
		if len(lock.Packs) != 1 || lock.Packs[0].ID != "core" || lock.Packs[0].Version != "dev" {
			t.Fatalf("Packs = %+v, want core@dev", lock.Packs)
		}
		if len(lock.Files) != 16 {
			t.Fatalf("len(Files) = %d, want 16 (%+v)", len(lock.Files), lock.Files)
		}
		protectedCount := 0
		for _, f := range lock.Files {
			if f.SHA256 != sha256Hex(t, target, f.Path) {
				t.Fatalf("lock hash mismatch for %s", f.Path)
			}
			if f.Class == "protected" {
				protectedCount++
			}
		}
		if protectedCount != 13 {
			t.Fatalf("protected file count = %d, want 13", protectedCount)
		}
		parityScript := filepath.Join(target, "tests", "agents-parity.test.sh")
		parityInfo, statErr := os.Stat(parityScript)
		if statErr != nil || parityInfo.Mode().Perm() != 0o755 {
			t.Fatalf("parity script stat = %v (err=%v), want 0755", parityInfo, statErr)
		}
		parityOut, parityErr := runBinary(target, "/bin/sh", parityScript).CombinedOutput()
		if parityErr != nil {
			t.Fatalf("agents-parity failed on intact project: %v\n%s", parityErr, string(parityOut))
		}
		broken := filepath.Join(work, "demo-broken")
		if err := os.CopyFS(broken, os.DirFS(target)); err != nil {
			t.Fatalf("CopyFS failed: %v", err)
		}
		if err := os.Remove(filepath.Join(broken, ".agents", "agents", "spec-architect.md")); err != nil {
			t.Fatal(err)
		}
		brokenScript := filepath.Join(broken, "tests", "agents-parity.test.sh")
		brokenOut, brokenErr := runBinary(broken, "/bin/sh", brokenScript).CombinedOutput()
		if brokenErr == nil {
			t.Fatalf("agents-parity passed with deleted role file:\n%s", string(brokenOut))
		}
	})

	t.Run("supports packs-dir, api, web, signer-key, owner, and link-time version", func(t *testing.T) {
		work := t.TempDir()
		packsDir := filepath.Join(work, "packs")
		writePackFile := func(rel, content string) {
			t.Helper()
			full := filepath.Join(packsDir, rel)
			if err := os.MkdirAll(filepath.Dir(full), 0o750); err != nil {
				t.Fatal(err)
			}
			if err := os.WriteFile(full, []byte(content), 0o600); err != nil {
				t.Fatal(err)
			}
		}
		writePackFile("core/pack.toml", strings.Join([]string{
			`id = "core"`,
			`kind = "core"`,
			`placeholders = ["project_name", "root_package", "signer"]`,
			`default_class = "managed"`,
			`empty_dirs = ["docs", "infra", "specs"]`,
			`[files]`,
			`"allowed_signers" = "protected"`,
			`"AGENTS.md" = "protected"`,
		}, "\n")+"\n")
		writePackFile("core/files/AGENTS.md", "rules\n")
		writePackFile("core/files/allowed_signers", "<% .signer %>\n")
		writePackFile("core/files/meta.txt.tmpl", "p=<% .project_name %> r=<% .root_package %>\n")
		writePackFile("api-go/pack.toml", strings.Join([]string{
			`id = "api-go"`,
			`kind = "api"`,
			`requires = ["core"]`,
			`placeholders = ["project_name", "root_package"]`,
			`default_class = "owned"`,
		}, "\n")+"\n")
		writePackFile("api-go/files/apps/api/go.mod.tmpl", "module <% .root_package %>\n")
		writePackFile("web-ts/pack.toml", strings.Join([]string{
			`id = "web-ts"`,
			`kind = "web"`,
			`default_class = "owned"`,
		}, "\n")+"\n")
		writePackFile("web-ts/files/apps/web/index.ts", "export const ok = true\n")

		pubKey := filepath.Join(work, "owner.pub")
		if err := os.WriteFile(pubKey, []byte("ssh-ed25519 AAAATestKey owner@example.test\n"), 0o600); err != nil {
			t.Fatal(err)
		}

		out, err := runBinary(work, versionedBin,
			"new", "my-app",
			"--packs-dir", packsDir,
			"--api", "api-go",
			"--web", "web-ts",
			"--signer-key", pubKey,
			"--owner", "danpamine",
		).CombinedOutput()
		if err != nil {
			t.Fatalf("plinth new my-app failed: %v\n%s", err, string(out))
		}

		target := filepath.Join(work, "my-app")
		gotMeta := readFileInDir(t, target, "meta.txt")
		if string(gotMeta) != "p=my-app r=myapp\n" {
			t.Fatalf("meta.txt = %q, want %q", string(gotMeta), "p=my-app r=myapp\n")
		}
		gotSigners := readFileInDir(t, target, "allowed_signers")
		if string(gotSigners) != "owner@example.test ssh-ed25519 AAAATestKey\n" {
			t.Fatalf("allowed_signers = %q", string(gotSigners))
		}
		gotOwners := readFileInDir(t, target, ".github/CODEOWNERS")
		wantOwners := "/.github/CODEOWNERS @danpamine\n/AGENTS.md @danpamine\n/allowed_signers @danpamine\n"
		if string(gotOwners) != wantOwners {
			t.Fatalf("CODEOWNERS = %q, want %q", string(gotOwners), wantOwners)
		}

		lock, err := adapters.DecodeLock(readFileInDir(t, target, ".plinth/lock.toml"))
		if err != nil {
			t.Fatal(err)
		}
		if lock.ToolVersion != "1.2.3" {
			t.Fatalf("ToolVersion = %q, want 1.2.3", lock.ToolVersion)
		}
		wantPacks := []string{"api-go:1.2.3", "core:1.2.3", "web-ts:1.2.3"}
		gotPacks := make([]string, len(lock.Packs))
		for i, p := range lock.Packs {
			gotPacks[i] = p.ID + ":" + p.Version
		}
		if !slices.Equal(gotPacks, wantPacks) {
			t.Fatalf("packs = %v, want %v", gotPacks, wantPacks)
		}
		for _, f := range lock.Files {
			if got := sha256Hex(t, target, f.Path); f.SHA256 != got {
				t.Errorf("hash mismatch for %s: lock=%s disk=%s", f.Path, f.SHA256, got)
			}
		}

		badOut, badErr := runBinary(work, versionedBin,
			"new", "other", "--packs-dir", packsDir, "--api", "nope").CombinedOutput()
		if badErr == nil {
			t.Fatal("expected failure for unknown --api pack")
		}
		for _, packID := range []string{"api-go", "core", "web-ts"} {
			if !strings.Contains(string(badOut), packID) {
				t.Errorf("output %q missing pack %q", string(badOut), packID)
			}
		}
	})

	t.Run("removes staging directory on SIGTERM", func(t *testing.T) {
		work := t.TempDir()
		packsDir := filepath.Join(work, "packs")
		if err := os.MkdirAll(filepath.Join(packsDir, "core", "files"), 0o750); err != nil {
			t.Fatal(err)
		}
		if err := os.WriteFile(filepath.Join(packsDir, "core", "pack.toml"),
			[]byte("id = \"core\"\nkind = \"core\"\ndefault_class = \"managed\"\n"), 0o600); err != nil {
			t.Fatal(err)
		}
		for i := range 2500 {
			name := filepath.Join(packsDir, "core", "files", fmt.Sprintf("f-%04d.txt", i))
			if err := os.WriteFile(name, []byte("x\n"), 0o600); err != nil {
				t.Fatal(err)
			}
		}
		cmd := runBinary(work, defaultBin, "new", "slow", "--packs-dir", packsDir)
		if err := cmd.Start(); err != nil {
			t.Fatal(err)
		}
		signaled := false
		for range 500000 {
			entries, readErr := os.ReadDir(work)
			if readErr != nil {
				t.Fatal(readErr)
			}
			for _, entry := range entries {
				if strings.HasPrefix(entry.Name(), ".plinth-tmp-") {
					if sigErr := cmd.Process.Signal(syscall.SIGTERM); sigErr == nil {
						signaled = true
					}
					break
				}
			}
			if signaled {
				break
			}
			runtime.Gosched()
		}
		waitErr := cmd.Wait()
		if !signaled {
			t.Fatalf("staging directory was never observed before completion (waitErr=%v)", waitErr)
		}
		if waitErr == nil {
			t.Fatal("expected non-zero exit after SIGTERM")
		}
		entries, err := os.ReadDir(work)
		if err != nil {
			t.Fatal(err)
		}
		for _, entry := range entries {
			if strings.HasPrefix(entry.Name(), ".plinth-tmp-") {
				t.Fatalf("leftover staging directory: %s", entry.Name())
			}
		}
		if _, err := os.Stat(filepath.Join(work, "slow")); !os.IsNotExist(err) {
			t.Fatalf("target directory should not exist after SIGTERM, err=%v", err)
		}
	})
}
