package plinth_test

import (
	"context"
	"encoding/json"
	"fmt"
	"io/fs"
	"maps"
	"os"
	"os/exec"
	"path/filepath"
	"slices"
	"strconv"
	"strings"
	"testing"

	"plinth/internal/testkit"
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

// why: the standard library has no TOML parser; unknown lines are errors.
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
			return nil, fmt.Errorf("unreadable line %q", line)
		}
		if key == "dir" {
			name, err := strconv.Unquote(value)
			if err != nil {
				return nil, fmt.Errorf("unreadable line %q: %w", line, err)
			}
			dir = name
			rules[dir] = rule{}
			continue
		}
		var list []string
		if err := json.Unmarshal([]byte(value), &list); err != nil || dir == "" {
			return nil, fmt.Errorf("unreadable line %q", line)
		}
		entry := rules[dir]
		switch key {
		case "imports":
			entry.imports = list
		case "test_imports":
			entry.testImports = list
		default:
			return nil, fmt.Errorf("unknown key in line %q", line)
		}
		rules[dir] = entry
	}
	if len(rules) == 0 {
		return nil, fmt.Errorf("no go_package entry")
	}
	return rules, nil
}

func goList(root string, command *exec.Cmd) (string, error) {
	command.Dir = root
	command.Env = append(os.Environ(), "GOOS=linux", "GOARCH=amd64",
		"GOWORK=off", "GOFLAGS=", "GOPROXY=off", "GOTOOLCHAIN=local")
	var stderr strings.Builder
	command.Stderr = &stderr
	output, err := command.Output()
	if err != nil {
		return "", fmt.Errorf("go list: %w: %s", err, stderr.String())
	}
	return string(output), nil
}

func listPackages(root string) ([]listedPackage, error) {
	output, err := goList(root, exec.CommandContext(context.Background(),
		"go", "list", "-e", "-json", "./..."))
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
	std, err := goList(root,
		exec.CommandContext(context.Background(), "go", "list", "std"))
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
		for _, file := range found.IgnoredGoFiles {
			violations = append(violations, dir+": "+file+" is excluded from the build")
		}
		if dir == "." {
			if len(found.Imports) != 0 {
				violations = append(violations, ". holds code outside the table")
			}
			continue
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

func TestModuleHasOnlyAllowedImports(t *testing.T) {
	if err := check("."); err != nil {
		t.Fatal(err)
	}
}

const module = "plinth"

func write(t *testing.T, root, name, content string) {
	t.Helper()
	if err := testkit.WriteFile(root, name, content); err != nil {
		t.Fatal(err)
	}
}

func source(name, alias, imported string) string {
	if imported == "" {
		return "package " + name + "\n"
	}
	return "package " + name + "\n\nimport " + alias + " \"" + imported + "\"\n"
}

// why: every table entry needs a package, so a fixture starts with all of them.
func fixture(t *testing.T) string {
	t.Helper()
	table, err := os.ReadFile(tableFile)
	if err != nil {
		t.Fatal(err)
	}
	root := t.TempDir()
	write(t, root, tableFile, string(table))
	write(t, root, "go.mod", "module "+module+"\n\ngo 1.27\n")
	write(t, root, "cmd/plinth/main.go",
		source("main", "_", module+"/internal/adapters")+"\nfunc main() {}\n")
	write(t, root, "internal/domain/domain.go", source("domain", "_", "strings"))
	write(t, root, "internal/app/app.go",
		source("app", "_", module+"/internal/domain"))
	write(t, root, "internal/adapters/adapters.go",
		source("adapters", "_", module+"/internal/app"))
	write(t, root, "internal/testkit/testkit.go", source("testkit", "", ""))
	return root
}

func TestFixtureWithAllowedEdgesPasses(t *testing.T) {
	root := fixture(t)
	for _, name := range []string{"domain", "app", "adapters"} {
		write(t, root, "internal/"+name+"/kit_test.go",
			source(name+"_test", "_", module+"/internal/testkit")+
				"\nimport _ \""+module+"/internal/"+name+"\"\n")
	}
	if err := check(root); err != nil {
		t.Fatal(err)
	}
}

var forbiddenEdges = []struct {
	label, file, name, alias, imported, want string
}{
	{"domain to app", "internal/domain/bad.go", "domain", "",
		"internal/app", "internal/domain -> internal/app"},
	{"domain to third party", "internal/domain/bad.go", "domain", "",
		"example.com/lib", "internal/domain -> example.com/lib"},
	{"domain to cgo", "internal/domain/bad.go", "domain", "",
		"C", "internal/domain"},
	{"app to adapters", "internal/app/bad.go", "app", "",
		"internal/adapters", "internal/app -> internal/adapters"},
	{"adapters to domain", "internal/adapters/bad.go", "adapters", "",
		"internal/domain", "internal/adapters -> internal/domain"},
	{"cmd to app", "cmd/plinth/bad.go", "main", "",
		"internal/app", "cmd/plinth -> internal/app"},
	{"testkit to domain", "internal/testkit/bad.go", "testkit", "",
		"internal/domain", "internal/testkit -> internal/domain"},
	{"production code to testkit", "internal/app/bad.go", "app", "",
		"internal/testkit", "internal/app -> internal/testkit"},
	{"aliased import", "internal/domain/bad.go", "domain", "other",
		"internal/app", "internal/domain -> internal/app"},
	{"blank import", "internal/domain/bad.go", "domain", "_",
		"internal/app", "internal/domain -> internal/app"},
	{"dot import", "internal/domain/bad.go", "domain", ".",
		"internal/app", "internal/domain -> internal/app"},
	{"internal test file", "internal/domain/bad_test.go", "domain", "_",
		"internal/app", "internal/domain -> internal/app"},
	{"external test file", "internal/domain/bad_test.go", "domain_test", "_",
		"internal/adapters", "internal/domain -> internal/adapters"},
	{"file behind a build tag", "internal/domain/bad_windows.go", "domain", "_",
		"internal/app", "bad_windows.go is excluded"},
	{"package outside the table", "internal/extra/extra.go", "extra", "",
		"strings", "internal/extra is not in the table"},
}

func TestForbiddenEdgeIsRejected(t *testing.T) {
	for _, edge := range forbiddenEdges {
		t.Run(edge.label, func(t *testing.T) {
			root := fixture(t)
			imported := edge.imported
			if strings.HasPrefix(imported, "internal/") {
				imported = module + "/" + imported
			}
			write(t, root, edge.file, source(edge.name, edge.alias, imported))
			err := check(root)
			if err == nil || !strings.Contains(err.Error(), edge.want) {
				t.Fatalf("want %q in the error, got %v", edge.want, err)
			}
			t.Log(err)
		})
	}
}

func TestEveryTableEntryHasAForbiddenFixture(t *testing.T) {
	text, err := os.ReadFile(tableFile)
	if err != nil {
		t.Fatal(err)
	}
	rules, err := readTable(string(text))
	if err != nil {
		t.Fatal(err)
	}
	for dir := range rules {
		covered := slices.ContainsFunc(forbiddenEdges, func(edge struct {
			label, file, name, alias, imported, want string
		}) bool {
			return strings.HasPrefix(edge.want, dir+" -> ")
		})
		if !covered {
			t.Errorf("no forbidden fixture for %s", dir)
		}
	}
}

func TestTableEntryWithoutPackageIsRejected(t *testing.T) {
	root := fixture(t)
	if err := os.RemoveAll(filepath.Join(root, "internal/testkit")); err != nil {
		t.Fatal(err)
	}
	err := check(root)
	want := "internal/testkit is in the table and has no package"
	if err == nil || !strings.Contains(err.Error(), want) {
		t.Fatalf("want %q in the error, got %v", want, err)
	}
}

func TestUnreadableTableIsRejected(t *testing.T) {
	for _, text := range []string{
		"",
		"[[go_package]]\ndir = domain\n",
		"[[go_package]]\nimports = []\n",
		"[[go_package]]\ndir = \"a\"\nimports = [\n",
		"[[go_package]]\ndir = \"a\"\nallow = []\n",
		"[[go_package]]\ndir=\"a\"\n",
	} {
		if _, err := readTable(text); err == nil {
			t.Errorf("table %q was accepted", text)
		}
	}
}
