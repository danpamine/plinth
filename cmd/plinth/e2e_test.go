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
		wantReadme := "# demo\n\nEnable the git hooks once per clone: `git config core.hooksPath hooks`.\n"
		if string(readme) != wantReadme {
			t.Fatalf("README.md = %q, want %q", string(readme), wantReadme)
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
		if len(lock.Files) != 29 {
			t.Fatalf("len(Files) = %d, want 29 (%+v)", len(lock.Files), lock.Files)
		}
		protectedCount := 0
		classesByPath := make(map[string]string, len(lock.Files))
		for _, f := range lock.Files {
			if f.SHA256 != sha256Hex(t, target, f.Path) {
				t.Fatalf("lock hash mismatch for %s", f.Path)
			}
			classesByPath[f.Path] = string(f.Class)
			if f.Class == "protected" {
				protectedCount++
			}
		}
		if protectedCount != 23 {
			t.Fatalf("protected file count = %d, want 23", protectedCount)
		}
		if classesByPath[".devsecops/steps/specs-structure.sh"] != "protected" {
			t.Fatalf(".devsecops/steps/specs-structure.sh class = %q, want protected", classesByPath[".devsecops/steps/specs-structure.sh"])
		}
		if classesByPath["specs/_template/spec.md"] != "protected" {
			t.Fatalf("specs/_template/spec.md class = %q, want protected", classesByPath["specs/_template/spec.md"])
		}
		if classesByPath["specs/README.md"] != "owned" {
			t.Fatalf("specs/README.md class = %q, want owned", classesByPath["specs/README.md"])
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
		verifySpecsLayout(t, target, work)
		verifyHooks(t, target, classesByPath)
	})

	t.Run("core project with owner passes agents-parity", func(t *testing.T) {
		work := t.TempDir()
		out, err := runBinary(work, defaultBin, "new", "demo", "--owner", "danpamine").CombinedOutput()
		if err != nil {
			t.Fatalf("plinth new demo --owner danpamine failed: %v\n%s", err, string(out))
		}
		target := filepath.Join(work, "demo")
		parityScript := filepath.Join(target, "tests", "agents-parity.test.sh")
		parityOut, parityErr := runBinary(target, "/bin/sh", parityScript).CombinedOutput()
		if parityErr != nil {
			t.Fatalf("agents-parity failed on project with --owner: %v\n%s", parityErr, string(parityOut))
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

func runSpecsStructure(t *testing.T, projectDir string) (string, error) {
	t.Helper()
	bashPath, err := exec.LookPath("bash")
	if err != nil {
		t.Fatalf("bash not found: %v", err)
	}
	script := filepath.Join(projectDir, ".devsecops", "steps", "specs-structure.sh")
	cmd := runBinary(projectDir, bashPath, script)
	cmd.Env = append(os.Environ(), "PROJECT_ROOT="+projectDir)
	out, err := cmd.CombinedOutput()
	return string(out), err
}

func copyProjectDir(t *testing.T, src, dst string) {
	t.Helper()
	if err := os.CopyFS(dst, os.DirFS(src)); err != nil {
		t.Fatalf("CopyFS %s -> %s: %v", src, dst, err)
	}
}

func writeProjectFile(t *testing.T, root, rel, content string) {
	t.Helper()
	full := filepath.Join(root, rel)
	if err := os.MkdirAll(filepath.Dir(full), 0o750); err != nil {
		t.Fatalf("mkdir %s: %v", full, err)
	}
	if err := os.WriteFile(full, []byte(content), 0o600); err != nil {
		t.Fatalf("write %s: %v", full, err)
	}
}

func verifySpecsLayout(t *testing.T, target, work string) {
	t.Helper()
	if _, err := os.Stat(filepath.Join(target, "contracts")); !os.IsNotExist(err) {
		t.Fatalf("root contracts/ directory must not exist, err=%v", err)
	}
	for _, rel := range []string{
		"specs/_template",
		"specs/_template/contracts",
	} {
		info, err := os.Stat(filepath.Join(target, rel))
		if err != nil || !info.IsDir() {
			t.Fatalf("expected directory %s: %v", rel, err)
		}
	}
	for _, rel := range []string{
		"specs/README.md",
		"specs/_template/spec.md",
		"specs/_template/tasks.md",
	} {
		info, err := os.Stat(filepath.Join(target, rel))
		if err != nil || info.IsDir() {
			t.Fatalf("expected file %s: %v", rel, err)
		}
	}
	readmeText := strings.ToLower(string(readFileInDir(t, target, "specs/README.md")))
	if !strings.Contains(readmeText, "contracts/") || !strings.Contains(readmeText, "at least one file") {
		t.Fatalf("specs/README.md must state contracts/ requires at least one file: %q", readmeText)
	}
	for _, rel := range []string{
		"AGENTS.md",
		".claude/settings.json",
		".opencode/opencode.jsonc",
	} {
		content := string(readFileInDir(t, target, rel))
		if !strings.Contains(content, "**/spec.md") {
			t.Fatalf("%s must protect **/spec.md", rel)
		}
	}
	walkErr := filepath.WalkDir(target, func(p string, entry fs.DirEntry, err error) error {
		if err != nil {
			return err
		}
		if entry.IsDir() {
			return nil
		}
		lower := strings.ToLower(entry.Name())
		for _, forbidden := range []string{"openapi", "swagger", "error-catalog", "errors.json", "locale", "pt-br", "i18n"} {
			if strings.Contains(lower, forbidden) {
				t.Errorf("generated forbidden file %s matching %q", p, forbidden)
			}
		}
		return nil
	})
	if walkErr != nil {
		t.Fatalf("walk generated project: %v", walkErr)
	}
	stepScript := filepath.Join(target, ".devsecops", "steps", "specs-structure.sh")
	stepInfo, err := os.Stat(stepScript)
	if err != nil || stepInfo.Mode().Perm() != 0o755 {
		t.Fatalf("specs-structure.sh stat = %v (err=%v), want 0755", stepInfo, err)
	}
	if out, runErr := runSpecsStructure(t, target); runErr != nil {
		t.Fatalf("specs-structure failed on intact project: %v\n%s", runErr, out)
	}
	verifyValidFeatureFolder(t, target, work)
	verifyInvalidFeatureFolders(t, target, work)
}

func verifyValidFeatureFolder(t *testing.T, target, work string) {
	t.Helper()
	valid := filepath.Join(work, "demo-valid-feature")
	copyProjectDir(t, target, valid)
	writeProjectFile(t, valid, "specs/001-sample/spec.md", "# Sample\n")
	writeProjectFile(t, valid, "specs/001-sample/tasks.md", "# Tasks\n")
	writeProjectFile(t, valid, "specs/001-sample/contracts/interface.md", "# Interface\n")
	readme := string(readFileInDir(t, valid, "specs/README.md")) + "\n- `001-sample`\n"
	writeProjectFile(t, valid, "specs/README.md", readme)
	if out, err := runSpecsStructure(t, valid); err != nil {
		t.Fatalf("specs-structure failed on valid feature folder: %v\n%s", err, out)
	}
}

func verifyInvalidFeatureFolders(t *testing.T, target, work string) {
	t.Helper()
	cases := []struct {
		name      string
		mutate    func(dir string)
		wantParts []string
	}{
		{
			name: "missing spec.md",
			mutate: func(dir string) {
				writeProjectFile(t, dir, "specs/001-alpha/tasks.md", "# Tasks\n")
				writeProjectFile(t, dir, "specs/001-alpha/contracts/c.md", "# Contract\n")
				readme := string(readFileInDir(t, dir, "specs/README.md")) + "\n- `001-alpha`\n"
				writeProjectFile(t, dir, "specs/README.md", readme)
			},
			wantParts: []string{"specs/001-alpha", "spec.md"},
		},
		{
			name: "missing tasks.md",
			mutate: func(dir string) {
				writeProjectFile(t, dir, "specs/002-beta/spec.md", "# Spec\n")
				writeProjectFile(t, dir, "specs/002-beta/contracts/c.md", "# Contract\n")
				readme := string(readFileInDir(t, dir, "specs/README.md")) + "\n- `002-beta`\n"
				writeProjectFile(t, dir, "specs/README.md", readme)
			},
			wantParts: []string{"specs/002-beta", "tasks.md"},
		},
		{
			name: "missing contracts dir",
			mutate: func(dir string) {
				writeProjectFile(t, dir, "specs/003-gamma/spec.md", "# Spec\n")
				writeProjectFile(t, dir, "specs/003-gamma/tasks.md", "# Tasks\n")
				readme := string(readFileInDir(t, dir, "specs/README.md")) + "\n- `003-gamma`\n"
				writeProjectFile(t, dir, "specs/README.md", readme)
			},
			wantParts: []string{"specs/003-gamma", "contracts/"},
		},
		{
			name: "empty contracts dir",
			mutate: func(dir string) {
				writeProjectFile(t, dir, "specs/004-delta/spec.md", "# Spec\n")
				writeProjectFile(t, dir, "specs/004-delta/tasks.md", "# Tasks\n")
				if err := os.MkdirAll(filepath.Join(dir, "specs", "004-delta", "contracts"), 0o750); err != nil {
					t.Fatal(err)
				}
				readme := string(readFileInDir(t, dir, "specs/README.md")) + "\n- `004-delta`\n"
				writeProjectFile(t, dir, "specs/README.md", readme)
			},
			wantParts: []string{"specs/004-delta", "contracts/"},
		},
		{
			name: "contracts dir holds only gitkeep",
			mutate: func(dir string) {
				writeProjectFile(t, dir, "specs/005-epsilon/spec.md", "# Spec\n")
				writeProjectFile(t, dir, "specs/005-epsilon/tasks.md", "# Tasks\n")
				writeProjectFile(t, dir, "specs/005-epsilon/contracts/.gitkeep", "")
				readme := string(readFileInDir(t, dir, "specs/README.md")) + "\n- `005-epsilon`\n"
				writeProjectFile(t, dir, "specs/README.md", readme)
			},
			wantParts: []string{"specs/005-epsilon", "contracts/"},
		},
		{
			name: "feature missing from index",
			mutate: func(dir string) {
				writeProjectFile(t, dir, "specs/006-zeta/spec.md", "# Spec\n")
				writeProjectFile(t, dir, "specs/006-zeta/tasks.md", "# Tasks\n")
				writeProjectFile(t, dir, "specs/006-zeta/contracts/c.md", "# Contract\n")
			},
			wantParts: []string{"specs/006-zeta", "specs/README.md"},
		},
	}
	for _, tc := range cases {
		t.Run(tc.name, func(t *testing.T) {
			dir := filepath.Join(work, "case-"+strings.ReplaceAll(tc.name, " ", "-"))
			copyProjectDir(t, target, dir)
			tc.mutate(dir)
			out, err := runSpecsStructure(t, dir)
			if err == nil {
				t.Fatalf("specs-structure passed for %s:\n%s", tc.name, out)
			}
			for _, part := range tc.wantParts {
				if !strings.Contains(out, part) {
					t.Errorf("output %q does not contain %q", out, part)
				}
			}
		})
	}
}

func verifyHooks(t *testing.T, target string, classesByPath map[string]string) {
	t.Helper()
	if classesByPath["config/commit-scopes.txt"] != "protected" {
		t.Fatalf("config/commit-scopes.txt class = %q, want protected", classesByPath["config/commit-scopes.txt"])
	}
	scopesContent := string(readFileInDir(t, target, "config/commit-scopes.txt"))
	for _, scope := range []string{"contracts", "infra", "docs", "specs"} {
		if !slices.Contains(strings.Split(scopesContent, "\n"), scope) {
			t.Errorf("config/commit-scopes.txt missing scope %q", scope)
		}
	}
	scripts := []string{
		"hooks/commit-msg",
		"hooks/post-commit",
		"hooks/pre-commit",
		"hooks/pre-push",
		"hooks/tests/commit-msg.test.sh",
		"hooks/tests/pipeline-hooks.test.sh",
		"hooks/tests/post-commit.test.sh",
	}
	for _, rel := range scripts {
		if classesByPath[rel] != "protected" {
			t.Errorf("%s class = %q, want protected", rel, classesByPath[rel])
		}
		info, err := os.Stat(filepath.Join(target, rel))
		if err != nil || info.Mode().Perm() != 0o755 {
			t.Fatalf("%s stat = %v (err=%v), want 0755", rel, info, err)
		}
	}
	for _, testRel := range []string{
		"hooks/tests/commit-msg.test.sh",
		"hooks/tests/pipeline-hooks.test.sh",
		"hooks/tests/post-commit.test.sh",
	} {
		script := filepath.Join(target, testRel)
		out, err := runBinary(target, "/bin/sh", script).CombinedOutput()
		if err != nil {
			t.Fatalf("%s failed: %v\n%s", testRel, err, string(out))
		}
	}
}
