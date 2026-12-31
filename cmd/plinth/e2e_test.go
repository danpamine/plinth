package main

import (
	"context"
	"crypto/sha256"
	"encoding/hex"
	"fmt"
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

func buildPlinthBinary(t *testing.T, ldflags string) string {
	t.Helper()
	bin := filepath.Join(t.TempDir(), "plinth")
	args := []string{"build", "-o", bin}
	if ldflags != "" {
		args = append(args, "-ldflags", ldflags)
	}
	args = append(args, ".")
	cmd := exec.CommandContext(context.Background(), "go", args...)
	out, err := cmd.CombinedOutput()
	if err != nil {
		t.Fatalf("go build failed: %v\n%s", err, string(out))
	}
	return bin
}

func sha256Hex(t *testing.T, path string) string {
	t.Helper()
	data, err := os.ReadFile(path)
	if err != nil {
		t.Fatalf("read %s: %v", path, err)
	}
	sum := sha256.Sum256(data)
	return hex.EncodeToString(sum[:])
}

func TestEndToEndNewCommand(t *testing.T) {
	defaultBin := buildPlinthBinary(t, "")
	versionedBin := buildPlinthBinary(t, "-X main.version=1.2.3")

	t.Run("creates core project with default dev version", func(t *testing.T) {
		work := t.TempDir()
		cmd := exec.CommandContext(context.Background(), defaultBin, "new", "demo")
		cmd.Dir = work
		out, err := cmd.CombinedOutput()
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
		readme, err := os.ReadFile(filepath.Join(target, "README.md"))
		if err != nil {
			t.Fatal(err)
		}
		if string(readme) != "# demo\n" {
			t.Fatalf("README.md = %q, want %q", string(readme), "# demo\n")
		}
		lockBytes, err := os.ReadFile(filepath.Join(target, ".plinth", "lock.toml"))
		if err != nil {
			t.Fatal(err)
		}
		lock, err := adapters.DecodeLock(lockBytes)
		if err != nil {
			t.Fatalf("DecodeLock: %v", err)
		}
		if lock.ToolVersion != "dev" {
			t.Fatalf("ToolVersion = %q, want dev", lock.ToolVersion)
		}
		if len(lock.Packs) != 1 || lock.Packs[0].ID != "core" || lock.Packs[0].Version != "dev" {
			t.Fatalf("Packs = %+v, want core@dev", lock.Packs)
		}
		if len(lock.Files) != 1 || lock.Files[0].Path != "README.md" {
			t.Fatalf("Files = %+v, want [README.md]", lock.Files)
		}
		if lock.Files[0].SHA256 != sha256Hex(t, filepath.Join(target, "README.md")) {
			t.Fatalf("lock hash mismatch for README.md")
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

		cmd := exec.CommandContext(context.Background(), versionedBin,
			"new", "my-app",
			"--packs-dir", packsDir,
			"--api", "api-go",
			"--web", "web-ts",
			"--signer-key", pubKey,
			"--owner", "danpamine",
		)
		cmd.Dir = work
		out, err := cmd.CombinedOutput()
		if err != nil {
			t.Fatalf("plinth new my-app failed: %v\n%s", err, string(out))
		}

		target := filepath.Join(work, "my-app")
		gotMeta, err := os.ReadFile(filepath.Join(target, "meta.txt"))
		if err != nil {
			t.Fatal(err)
		}
		if string(gotMeta) != "p=my-app r=myapp\n" {
			t.Fatalf("meta.txt = %q, want %q", string(gotMeta), "p=my-app r=myapp\n")
		}
		gotSigners, err := os.ReadFile(filepath.Join(target, "allowed_signers"))
		if err != nil {
			t.Fatal(err)
		}
		if string(gotSigners) != "owner@example.test ssh-ed25519 AAAATestKey\n" {
			t.Fatalf("allowed_signers = %q", string(gotSigners))
		}
		gotOwners, err := os.ReadFile(filepath.Join(target, ".github", "CODEOWNERS"))
		if err != nil {
			t.Fatal(err)
		}
		wantOwners := "/AGENTS.md @danpamine\n/allowed_signers @danpamine\n"
		if string(gotOwners) != wantOwners {
			t.Fatalf("CODEOWNERS = %q, want %q", string(gotOwners), wantOwners)
		}

		lockBytes, err := os.ReadFile(filepath.Join(target, ".plinth", "lock.toml"))
		if err != nil {
			t.Fatal(err)
		}
		lock, err := adapters.DecodeLock(lockBytes)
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
			if got := sha256Hex(t, filepath.Join(target, f.Path)); f.SHA256 != got {
				t.Errorf("hash mismatch for %s: lock=%s disk=%s", f.Path, f.SHA256, got)
			}
		}

		bad := exec.CommandContext(context.Background(), versionedBin,
			"new", "other", "--packs-dir", packsDir, "--api", "nope")
		bad.Dir = work
		badOut, badErr := bad.CombinedOutput()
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
		cmd := exec.CommandContext(context.Background(), defaultBin, "new", "slow", "--packs-dir", packsDir)
		cmd.Dir = work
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
