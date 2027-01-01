#!/usr/bin/env bash
# Pipeline step: enforce the Go dependency direction table in
# config/architecture/dependencies.toml (ER-010, ADR-010) outside the test
# binary of the tree under test. Runs `go list std` and `go list -e -json ./...`
# from a checker compiled in a temporary directory, so no Go code, initializer
# or test binary of the module under test is ever compiled or executed.
set -u -o pipefail
# shellcheck source=../lib/go.sh
source "$(dirname "${BASH_SOURCE[0]}")/../lib/go.sh"
go_setup go-architecture

module_root=$(pwd) || exit 1
tmp=$(mktemp -d "${TMPDIR:-/tmp}/plinth-go-arch-step.XXXXXX") || exit 1
trap 'rm -rf "$tmp"' EXIT HUP INT TERM

cat <<'EOF' >"$tmp/check.go" || exit 1
package main

import (
	"context"
	"encoding/json"
	"fmt"
	"io/fs"
	"maps"
	"os"
	"os/exec"
	"slices"
	"strconv"
	"strings"
)

const tableFile = "config/architecture/dependencies.toml"

type rule struct {
	imports     []string
	testImports []string
}

type listedPackage struct {
	ImportPath     string
	Imports        []string
	TestImports    []string
	XTestImports   []string
	IgnoredGoFiles []string
	Error          *struct{ Err string }
	Module         struct{ Path string }
}

func readTable(text string) (map[string]rule, error) {
	rules := map[string]rule{}
	dir, inEntry := "", false
	for line := range strings.Lines(text) {
		line = strings.TrimSpace(line)
		if line == "" || strings.HasPrefix(line, "#") {
			continue
		}
		if strings.HasPrefix(line, "[[") {
			dir, inEntry = "", line == "[[go_package]]"
			continue
		}
		if !inEntry {
			continue
		}
		key, value, found := strings.Cut(line, " = ")
		if !found {
			return nil, fmt.Errorf("dependency table: unreadable line %q", line)
		}
		if key == "dir" {
			name, err := strconv.Unquote(value)
			if err != nil {
				return nil, fmt.Errorf("dependency table: unreadable line %q: %w", line, err)
			}
			if _, exists := rules[name]; exists {
				return nil, fmt.Errorf("dependency table: duplicate dir %q", name)
			}
			dir = name
			rules[dir] = rule{}
			continue
		}
		var list []string
		if err := json.Unmarshal([]byte(value), &list); err != nil || dir == "" {
			return nil, fmt.Errorf("dependency table: unreadable line %q", line)
		}
		entry := rules[dir]
		switch key {
		case "imports":
			entry.imports = list
		case "test_imports":
			entry.testImports = list
		default:
			return nil, fmt.Errorf("dependency table: unknown key in line %q", line)
		}
		rules[dir] = entry
	}
	if len(rules) == 0 {
		return nil, fmt.Errorf("dependency table: no go_package entry")
	}
	return rules, nil
}

func goList(root string, args ...string) (string, error) {
	command := exec.CommandContext(context.Background(), "go", args...)
	command.Dir = root
	command.Env = append(os.Environ(), "GOOS=linux", "GOARCH=amd64",
		"GOENV=off", "GOWORK=off", "GOFLAGS=", "GOPROXY=off", "GOTOOLCHAIN=local")
	var stderr strings.Builder
	command.Stderr = &stderr
	output, err := command.Output()
	if err != nil {
		return "", fmt.Errorf("go list: %w: %s", err, stderr.String())
	}
	return string(output), nil
}

func listPackages(root string) ([]listedPackage, error) {
	output, err := goList(root, "list", "-e", "-json", "./...")
	if err != nil {
		return nil, err
	}
	var packages []listedPackage
	decoder := json.NewDecoder(strings.NewReader(output))
	for decoder.More() {
		var found listedPackage
		if err := decoder.Decode(&found); err != nil {
			return nil, fmt.Errorf("decode the go list output: %w", err)
		}
		packages = append(packages, found)
	}
	return packages, nil
}

func check(root string) error {
	text, err := fs.ReadFile(os.DirFS(root), tableFile)
	if err != nil {
		return fmt.Errorf("read the dependency table: %w", err)
	}
	rules, err := readTable(string(text))
	if err != nil {
		return err
	}
	std, err := goList(root, "list", "std")
	if err != nil {
		return err
	}
	standard := map[string]bool{}
	for _, name := range strings.Fields(std) {
		standard[name] = true
	}
	packages, err := listPackages(root)
	if err != nil {
		return err
	}
	var violations, loadErrors []string
	entries, err := os.ReadDir(root)
	if err != nil {
		return fmt.Errorf("read the module root: %w", err)
	}
	for _, entry := range entries {
		if !entry.IsDir() && strings.HasSuffix(entry.Name(), ".go") {
			violations = append(violations, ".: "+entry.Name()+" is a Go file in the module root")
		}
	}
	seen := map[string]bool{}
	for _, found := range packages {
		module := found.Module.Path
		dir := strings.TrimPrefix(strings.TrimPrefix(found.ImportPath, module), "/")
		if dir == "" {
			dir = "."
		}
		if found.Error != nil {
			loadErrors = append(loadErrors, dir+": "+found.Error.Err)
		}
		if dir == "." {
			continue
		}
		for _, file := range found.IgnoredGoFiles {
			violations = append(violations, dir+": "+file+" is excluded from the build")
		}
		entry, listed := rules[dir]
		if !listed {
			violations = append(violations, dir+" is not in the table")
			continue
		}
		seen[dir] = true
		forbidden := func(imports, allowed []string) {
			for _, name := range imports {
				local := strings.TrimPrefix(name, module+"/")
				if !standard[name] && !slices.Contains(allowed, local) {
					violations = append(violations, dir+" -> "+local)
				}
			}
		}
		forbidden(found.Imports, entry.imports)
		inTests := slices.Concat(entry.imports, entry.testImports, []string{dir})
		forbidden(slices.Concat(found.TestImports, found.XTestImports), inTests)
	}
	for _, dir := range slices.Sorted(maps.Keys(rules)) {
		if !seen[dir] {
			violations = append(violations, dir+" is in the table and has no package")
		}
	}
	if len(violations) != 0 {
		return fmt.Errorf("forbidden dependencies: %s", strings.Join(violations, "; "))
	}
	if len(loadErrors) != 0 {
		return fmt.Errorf("packages do not load: %s", strings.Join(loadErrors, "; "))
	}
	return nil
}

func main() {
	if len(os.Args) != 2 {
		fmt.Fprintln(os.Stderr, "go-architecture: missing module root argument")
		os.Exit(1)
	}
	if err := check(os.Args[1]); err != nil {
		fmt.Fprintf(os.Stderr, "go-architecture: %v\n", err)
		os.Exit(1)
	}
}
EOF

(cd "$tmp" && go run check.go "$module_root") || exit 1
printf 'go-architecture: every package imports only allowed dependencies\n'
