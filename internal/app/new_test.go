package app_test

import (
	"errors"
	"slices"
	"strings"
	"testing"

	"plinth/internal/app"
)

type fakePackSource struct {
	packs   map[string]app.PackInput
	list    []string
	listErr error
	loadErr map[string]error
	loaded  []string
}

func newFakePackSource(inputs ...app.PackInput) *fakePackSource {
	packs := make(map[string]app.PackInput, len(inputs))
	list := make([]string, 0, len(inputs))
	for _, input := range inputs {
		packs[input.Pack.ID] = input
		list = append(list, input.Pack.ID)
	}
	return &fakePackSource{
		packs:   packs,
		list:    list,
		loadErr: map[string]error{},
	}
}

func (f *fakePackSource) List() ([]string, error) {
	if f.listErr != nil {
		return nil, f.listErr
	}
	return f.list, nil
}

func (f *fakePackSource) Load(id string) (app.PackInput, error) {
	f.loaded = append(f.loaded, id)
	if err, ok := f.loadErr[id]; ok {
		return app.PackInput{}, err
	}
	return f.packs[id], nil
}

type fakeFileSystem struct {
	empty      bool
	isEmptyErr error
	checked    []string
	applied    []string
	applyErr   error
}

func (f *fakeFileSystem) IsEmpty(path string) (bool, error) {
	f.checked = append(f.checked, path)
	if f.isEmptyErr != nil {
		return false, f.isEmptyErr
	}
	return f.empty, nil
}

func (f *fakeFileSystem) Apply(target string, _ app.Plan) error {
	f.applied = append(f.applied, target)
	return f.applyErr
}

func mustPackInput(t *testing.T, id, kind, defaultClass string, requires []string, files ...app.PackFile) app.PackInput {
	t.Helper()
	pack, err := app.NewPack(app.PackSpec{
		ID:           id,
		Kind:         kind,
		Requires:     requires,
		DefaultClass: defaultClass,
	})
	if err != nil {
		t.Fatalf("NewPack(%q) unexpected error: %v", id, err)
	}
	return app.PackInput{Pack: pack, Files: files}
}

func planPaths(plan app.Plan) []string {
	paths := make([]string, len(plan.Ops))
	for i, op := range plan.Ops {
		paths[i] = op.Path
	}
	return paths
}

func TestNewReturnsPlanWithoutWriting(t *testing.T) {
	core := mustPackInput(t, "core", "core", "managed", nil,
		app.PackFile{Path: "AGENTS.md", Content: []byte("rules\n")},
		app.PackFile{Path: "docs/README.md", Content: []byte("docs\n")},
	)
	api := mustPackInput(t, "api-go", "api", "owned", []string{"core"},
		app.PackFile{Path: "apps/api/go.mod", Content: []byte("module demo\n")},
	)
	web := mustPackInput(t, "web-ts", "web", "owned", []string{"core"},
		app.PackFile{Path: "apps/web/package.json", Content: []byte("{}\n")},
	)

	t.Run("core only", func(t *testing.T) {
		sources := newFakePackSource(core, api, web)
		fileSystem := &fakeFileSystem{empty: true}
		plan, err := app.New(sources, fileSystem, app.NewOptions{
			Name: "demo",
		})
		if err != nil {
			t.Fatalf("New() unexpected error: %v", err)
		}
		want := []string{"AGENTS.md", "docs/README.md"}
		if got := planPaths(plan); !slices.Equal(got, want) {
			t.Fatalf("plan paths = %v, want %v", got, want)
		}
		if !slices.Equal(fileSystem.checked, []string{"demo"}) {
			t.Fatalf("checked = %v, want [demo]", fileSystem.checked)
		}
		if len(fileSystem.applied) != 0 {
			t.Fatalf("expected no writes, got %v", fileSystem.applied)
		}
	})

	t.Run("core with api and web", func(t *testing.T) {
		sources := newFakePackSource(web, core, api)
		fileSystem := &fakeFileSystem{empty: true}
		plan, err := app.New(sources, fileSystem, app.NewOptions{
			Name: "demo",
			API:  "api-go",
			Web:  "web-ts",
		})
		if err != nil {
			t.Fatalf("New() unexpected error: %v", err)
		}
		want := []string{"AGENTS.md", "apps/api/go.mod", "apps/web/package.json", "docs/README.md"}
		if got := planPaths(plan); !slices.Equal(got, want) {
			t.Fatalf("plan paths = %v, want %v", got, want)
		}
		if len(fileSystem.applied) != 0 {
			t.Fatalf("expected no writes, got %v", fileSystem.applied)
		}
	})
}

func TestNewFailsWhenTargetIsNotEmpty(t *testing.T) {
	core := mustPackInput(t, "core", "core", "managed", nil,
		app.PackFile{Path: "README.md", Content: []byte("hello\n")},
	)
	sources := newFakePackSource(core)
	fileSystem := &fakeFileSystem{empty: false}

	_, err := app.New(sources, fileSystem, app.NewOptions{Name: "demo"})
	var targetErr *app.TargetNotEmptyError
	if !errors.As(err, &targetErr) {
		t.Fatalf("expected *app.TargetNotEmptyError, got %T: %v", err, err)
	}
	if targetErr.Target != "demo" {
		t.Fatalf("Target = %q, want demo", targetErr.Target)
	}
	msg := targetErr.Error()
	if !strings.Contains(msg, "demo") {
		t.Fatalf("error message %q missing target name", msg)
	}
	if len(fileSystem.applied) != 0 {
		t.Fatalf("expected no writes, got %v", fileSystem.applied)
	}
	if len(sources.loaded) != 0 {
		t.Fatalf("expected no packs loaded before target check, got %v", sources.loaded)
	}
}

func TestNewValidatesTargetAndFilesystemErrors(t *testing.T) {
	sources := newFakePackSource()

	t.Run("blank target name", func(t *testing.T) {
		fileSystem := &fakeFileSystem{empty: true}
		_, err := app.New(sources, fileSystem, app.NewOptions{Name: "  "})
		var got *app.ValidationError
		if !errors.As(err, &got) {
			t.Fatalf("expected *app.ValidationError, got %T: %v", err, err)
		}
		if got.Field != "name" {
			t.Fatalf("Field = %q, want name", got.Field)
		}
		if len(fileSystem.checked) != 0 || len(fileSystem.applied) != 0 {
			t.Fatalf("expected no filesystem calls, got checked=%v applied=%v", fileSystem.checked, fileSystem.applied)
		}
	})

	t.Run("is empty error", func(t *testing.T) {
		sentinel := errors.New("stat failed")
		fileSystem := &fakeFileSystem{isEmptyErr: sentinel}
		_, err := app.New(sources, fileSystem, app.NewOptions{Name: "demo"})
		if !errors.Is(err, sentinel) {
			t.Fatalf("expected wrapped sentinel, got %v", err)
		}
	})
}

func TestNewHandlesPackSourceErrors(t *testing.T) {
	core := mustPackInput(t, "core", "core", "managed", nil,
		app.PackFile{Path: "README.md", Content: []byte("core\n")},
	)
	api := mustPackInput(t, "api-go", "api", "owned", nil,
		app.PackFile{Path: "apps/api/go.mod", Content: []byte("module demo\n")},
	)

	t.Run("list error", func(t *testing.T) {
		sentinel := errors.New("list failed")
		sources := newFakePackSource(core)
		sources.listErr = sentinel
		fileSystem := &fakeFileSystem{empty: true}
		_, err := app.New(sources, fileSystem, app.NewOptions{Name: "demo"})
		if !errors.Is(err, sentinel) {
			t.Fatalf("expected wrapped sentinel, got %v", err)
		}
	})

	t.Run("unknown api pack lists sorted available packs", func(t *testing.T) {
		sources := newFakePackSource(api, core)
		fileSystem := &fakeFileSystem{empty: true}
		_, err := app.New(sources, fileSystem, app.NewOptions{Name: "demo", API: "missing"})
		var got *app.UnknownPackError
		if !errors.As(err, &got) {
			t.Fatalf("expected *app.UnknownPackError, got %T: %v", err, err)
		}
		if got.Kind != "api" || got.Name != "missing" {
			t.Fatalf("got %+v, want kind=api name=missing", got)
		}
		if !slices.Equal(got.Available, []string{"api-go", "core"}) {
			t.Fatalf("Available = %v, want [api-go core]", got.Available)
		}
		msg := got.Error()
		if !strings.Contains(msg, "api-go, core") {
			t.Fatalf("error message %q missing sorted available packs", msg)
		}
	})

	t.Run("unknown pack when no packs exist", func(t *testing.T) {
		sources := newFakePackSource()
		fileSystem := &fakeFileSystem{empty: true}
		_, err := app.New(sources, fileSystem, app.NewOptions{Name: "demo"})
		var got *app.UnknownPackError
		if !errors.As(err, &got) {
			t.Fatalf("expected *app.UnknownPackError, got %T: %v", err, err)
		}
		msg := got.Error()
		if !strings.Contains(msg, "none") {
			t.Fatalf("error message %q missing none", msg)
		}
	})

	t.Run("load error", func(t *testing.T) {
		sentinel := errors.New("load failed")
		sources := newFakePackSource(core)
		sources.loadErr["core"] = sentinel
		fileSystem := &fakeFileSystem{empty: true}
		_, err := app.New(sources, fileSystem, app.NewOptions{Name: "demo"})
		if !errors.Is(err, sentinel) {
			t.Fatalf("expected wrapped sentinel, got %v", err)
		}
	})

	t.Run("wrong pack kind", func(t *testing.T) {
		sources := newFakePackSource(core, api)
		fileSystem := &fakeFileSystem{empty: true}
		_, err := app.New(sources, fileSystem, app.NewOptions{Name: "demo", API: "core"})
		var got *app.PackKindError
		if !errors.As(err, &got) {
			t.Fatalf("expected *app.PackKindError, got %T: %v", err, err)
		}
		if got.Name != "core" || got.Got != "core" || got.Want != "api" {
			t.Fatalf("got %+v, want name=core got=core want=api", got)
		}
		msg := got.Error()
		if !strings.Contains(msg, "core") || !strings.Contains(msg, "api") {
			t.Fatalf("error message %q missing kind details", msg)
		}
	})

	t.Run("loaded pack id mismatch", func(t *testing.T) {
		other := mustPackInput(t, "other-api", "api", "owned", nil,
			app.PackFile{Path: "apps/api/go.mod", Content: []byte("module demo\n")},
		)
		sources := newFakePackSource(core)
		sources.list = append(sources.list, "api-go")
		sources.packs["api-go"] = other
		fileSystem := &fakeFileSystem{empty: true}
		_, err := app.New(sources, fileSystem, app.NewOptions{Name: "demo", API: "api-go"})
		var got *app.PackIDError
		if !errors.As(err, &got) {
			t.Fatalf("expected *app.PackIDError, got %T: %v", err, err)
		}
		if got.Want != "api-go" || got.Got != "other-api" {
			t.Fatalf("got %+v, want want=api-go got=other-api", got)
		}
		msg := got.Error()
		if !strings.Contains(msg, "api-go") || !strings.Contains(msg, "other-api") {
			t.Fatalf("error message %q missing expected ids", msg)
		}
	})

	t.Run("missing required pack is not auto-loaded", func(t *testing.T) {
		apiNeedsWeb := mustPackInput(t, "api-go", "api", "owned", []string{"web-ts"},
			app.PackFile{Path: "apps/api/go.mod", Content: []byte("module demo\n")},
		)
		web := mustPackInput(t, "web-ts", "web", "owned", nil,
			app.PackFile{Path: "apps/web/package.json", Content: []byte("{}\n")},
		)
		sources := newFakePackSource(core, apiNeedsWeb, web)
		fileSystem := &fakeFileSystem{empty: true}
		_, err := app.New(sources, fileSystem, app.NewOptions{Name: "demo", API: "api-go"})
		var got *app.MissingRequirementError
		if !errors.As(err, &got) {
			t.Fatalf("expected *app.MissingRequirementError, got %T: %v", err, err)
		}
		if got.Pack != "api-go" || got.Requires != "web-ts" {
			t.Fatalf("got %+v, want pack=api-go requires=web-ts", got)
		}
		msg := got.Error()
		if !strings.Contains(msg, "api-go") || !strings.Contains(msg, "web-ts") {
			t.Fatalf("error message %q missing pack or requirement", msg)
		}
		if slices.Contains(sources.loaded, "web-ts") {
			t.Fatalf("expected web-ts not to be auto-loaded, loaded=%v", sources.loaded)
		}
	})

	t.Run("plan conflict across packs", func(t *testing.T) {
		conflicting := mustPackInput(t, "api-go", "api", "owned", nil,
			app.PackFile{Path: "README.md", Content: []byte("api\n")},
		)
		sources := newFakePackSource(core, conflicting)
		fileSystem := &fakeFileSystem{empty: true}
		_, err := app.New(sources, fileSystem, app.NewOptions{Name: "demo", API: "api-go"})
		var got *app.PathConflictError
		if !errors.As(err, &got) {
			t.Fatalf("expected *app.PathConflictError, got %T: %v", err, err)
		}
		if got.Path != "README.md" {
			t.Fatalf("Path = %q, want README.md", got.Path)
		}
	})
}

func TestNewRendersPlaceholdersInNamesAndContents(t *testing.T) {
	corePack, err := app.NewPack(app.PackSpec{
		ID:           "core",
		Kind:         "core",
		Placeholders: []string{"project_name", "root_package", "signer"},
		DefaultClass: "managed",
		Files: map[string]string{
			"allowed_signers": "protected",
		},
		Executable: []string{"scripts/run.sh.tmpl"},
	})
	if err != nil {
		t.Fatalf("NewPack() unexpected error: %v", err)
	}
	core := app.PackInput{
		Pack: corePack,
		Files: []app.PackFile{
			{Path: "allowed_signers", Content: []byte("<% .signer %>\n")},
			{Path: "apps/@@project_name@@/go.mod.tmpl", Content: []byte("module <% .root_package %>\n")},
			{Path: "scripts/run.sh.tmpl", Content: []byte("#!/usr/bin/env bash\necho <% .project_name %>\n")},
		},
	}
	sources := newFakePackSource(core)
	fileSystem := &fakeFileSystem{empty: true}
	opts := app.NewOptions{
		Name: "demo",
		Placeholders: map[string]any{
			"project_name": "demo",
			"root_package": "example.com/demo",
			"signer":       "danpamine",
		},
	}

	plan, err := app.New(sources, fileSystem, opts)
	if err != nil {
		t.Fatalf("New() unexpected error: %v", err)
	}
	wantPaths := []string{"allowed_signers", "apps/demo/go.mod", "scripts/run.sh"}
	if got := planPaths(plan); !slices.Equal(got, wantPaths) {
		t.Fatalf("plan paths = %v, want %v", got, wantPaths)
	}
	for _, op := range plan.Ops {
		if strings.Contains(op.Path, "@@") {
			t.Fatalf("path %q contains unrendered @@", op.Path)
		}
		if strings.Contains(string(op.Content), "<%") {
			t.Fatalf("file %q contains unrendered <%%", op.Path)
		}
	}
	if plan.Ops[2].Mode != app.ModeExecutable {
		t.Fatalf("script mode = %o, want %o", plan.Ops[2].Mode, app.ModeExecutable)
	}

	t.Run("fails on unknown placeholder in content", func(t *testing.T) {
		badCore := mustPackInput(t, "core", "core", "managed", nil,
			app.PackFile{Path: "README.md", Content: []byte("hello <% .missing_val %>\n")},
		)
		_, renderErr := app.New(newFakePackSource(badCore), &fakeFileSystem{empty: true}, app.NewOptions{Name: "demo"})
		if renderErr == nil {
			t.Fatal("expected error for unknown placeholder")
		}
		msg := renderErr.Error()
		if !strings.Contains(msg, "missing_val") {
			t.Fatalf("error %q does not name missing_val", msg)
		}
	})

	t.Run("fails on unknown placeholder in path", func(t *testing.T) {
		badCore := mustPackInput(t, "core", "core", "managed", nil,
			app.PackFile{Path: "@@missing_path@@.txt", Content: []byte("ok\n")},
		)
		_, renderErr := app.New(newFakePackSource(badCore), &fakeFileSystem{empty: true}, app.NewOptions{Name: "demo"})
		var unknownErr *app.UnknownPlaceholderError
		if !errors.As(renderErr, &unknownErr) || unknownErr.Name != "missing_path" {
			t.Fatalf("expected UnknownPlaceholderError for missing_path, got %v", renderErr)
		}
	})
}
