package domain_test

import (
	"bytes"
	"errors"
	"fmt"
	"slices"
	"strings"
	"testing"

	"plinth/internal/domain"
)

func TestRenderContent(t *testing.T) {
	t.Run("renders placeholders and preserves non-plinth syntax", func(t *testing.T) {
		raw := []byte(strings.Join([]string{
			"name=<% .project_name %>",
			"pkg=<% .root_package %>",
			"signer=<% .signer %>",
			"actions=${{ matrix.os }}",
			"mustache={{ title }}",
			"bash_len=${#array[@]}",
			"bash_test=[[ -f demo ]]",
			"literal=<% \"<%\" %>",
			"<% if .enabled %>flag=on<% end %>",
			"",
		}, "\n"))
		values := map[string]any{
			"project_name": "demo",
			"root_package": "example.com/demo",
			"signer":       "danpamine example-signer-key",
			"enabled":      true,
		}
		got, err := domain.RenderContent("sample.txt", raw, values)
		if err != nil {
			t.Fatalf("RenderContent() unexpected error: %v", err)
		}
		want := strings.Join([]string{
			"name=demo",
			"pkg=example.com/demo",
			"signer=danpamine example-signer-key",
			"actions=${{ matrix.os }}",
			"mustache={{ title }}",
			"bash_len=${#array[@]}",
			"bash_test=[[ -f demo ]]",
			"literal=<%",
			"flag=on",
			"",
		}, "\n")
		if string(got) != want {
			t.Fatalf("rendered content mismatch:\ngot:\n%s\nwant:\n%s", got, want)
		}
	})

	t.Run("handles false flag, nil map, and empty content", func(t *testing.T) {
		got, err := domain.RenderContent("cond.txt", []byte("<% if .enabled %>on<% else %>off<% end %>"), map[string]any{"enabled": false})
		if err != nil {
			t.Fatalf("RenderContent() unexpected error: %v", err)
		}
		if string(got) != "off" {
			t.Fatalf("got %q, want off", got)
		}

		plain, err := domain.RenderContent("plain.txt", []byte("hello\n"), nil)
		if err != nil {
			t.Fatalf("RenderContent() with nil map unexpected error: %v", err)
		}
		if string(plain) != "hello\n" {
			t.Fatalf("got %q, want hello\\n", plain)
		}

		empty, err := domain.RenderContent("empty.txt", nil, nil)
		if err != nil {
			t.Fatalf("RenderContent() empty unexpected error: %v", err)
		}
		if len(empty) != 0 {
			t.Fatalf("expected empty output, got %q", empty)
		}
	})

	t.Run("is deterministic across repeated calls", func(t *testing.T) {
		raw := []byte("p=<% .project_name %> s=<% .signer %>\n")
		values := map[string]any{
			"project_name": "demo",
			"signer":       "danpamine",
		}
		first, err := domain.RenderContent("det.txt", raw, values)
		if err != nil {
			t.Fatalf("first RenderContent() unexpected error: %v", err)
		}
		second, err := domain.RenderContent("det.txt", raw, values)
		if err != nil {
			t.Fatalf("second RenderContent() unexpected error: %v", err)
		}
		if !bytes.Equal(first, second) {
			t.Fatalf("outputs differ: %q vs %q", first, second)
		}
	})

	t.Run("fails on unknown placeholder naming it", func(t *testing.T) {
		cases := []struct {
			name    string
			content string
			missing string
		}{
			{
				name:    "value placeholder",
				content: "hello <% .missing_value %>",
				missing: "missing_value",
			},
			{
				name:    "conditional flag",
				content: "<% if .missing_flag %>yes<% end %>",
				missing: "missing_flag",
			},
		}
		for _, tc := range cases {
			t.Run(tc.name, func(t *testing.T) {
				_, err := domain.RenderContent("test.txt", []byte(tc.content), map[string]any{"project_name": "demo"})
				if err == nil {
					t.Fatalf("expected error for missing %q", tc.missing)
				}
				msg := err.Error()
				if !strings.Contains(msg, tc.missing) {
					t.Fatalf("error %q does not name %q", msg, tc.missing)
				}
			})
		}
	})

	t.Run("fails on parse error", func(t *testing.T) {
		_, err := domain.RenderContent("broken.txt", []byte("<% .project_name"), map[string]any{"project_name": "demo"})
		if err == nil {
			t.Fatal("expected parse error for unclosed action")
		}
	})

	t.Run("disables printf for determinism", func(t *testing.T) {
		cases := []string{
			`<% printf "%s" .project_name %>`,
			`<% printf %>`,
		}
		for _, content := range cases {
			_, err := domain.RenderContent("printf.txt", []byte(content), map[string]any{"project_name": "demo"})
			var printfErr *domain.PrintfDisabledError
			if !errors.As(err, &printfErr) {
				t.Fatalf("expected *domain.PrintfDisabledError for %q, got %v", content, err)
			}
			msg := printfErr.Error()
			if !strings.Contains(msg, "printf") {
				t.Fatalf("error %q does not mention printf", msg)
			}
		}
	})
}

func TestRenderFilePath(t *testing.T) {
	values := map[string]any{
		"project_name": "demo",
		"pkg_dir":      "com_example",
		"empty":        "",
		"dot":          ".",
		"dotdot":       "..",
		"slash":        "a/b",
		"backslash":    `a\b`,
		"nul":          "a\x00b",
		"markers":      "a@@b",
		"flag":         true,
	}

	t.Run("renders markers and strips trailing tmpl", func(t *testing.T) {
		cases := []struct {
			input string
			want  string
		}{
			{input: "README.md", want: "README.md"},
			{input: "go.mod.tmpl", want: "go.mod"},
			{input: "dir.tmpl/main.go.tmpl", want: "dir.tmpl/main.go"},
			{input: "apps/@@project_name@@/main.go.tmpl", want: "apps/demo/main.go"},
			{input: "src/@@pkg_dir@@/@@project_name@@-app.txt", want: "src/com_example/demo-app.txt"},
			{input: "apps/@@project_name@@.tmpl", want: "apps/demo"},
		}
		for _, tc := range cases {
			got, err := domain.RenderFilePath(tc.input, values)
			if err != nil {
				t.Fatalf("RenderFilePath(%q) unexpected error: %v", tc.input, err)
			}
			if got != tc.want {
				t.Fatalf("RenderFilePath(%q) = %q, want %q", tc.input, got, tc.want)
			}
		}
	})

	t.Run("handles nil values map when no marker is present", func(t *testing.T) {
		got, err := domain.RenderFilePath("docs/guide.md.tmpl", nil)
		if err != nil {
			t.Fatalf("RenderFilePath() unexpected error: %v", err)
		}
		if got != "docs/guide.md" {
			t.Fatalf("got %q, want docs/guide.md", got)
		}
	})

	t.Run("fails on unknown placeholder naming it", func(t *testing.T) {
		_, err := domain.RenderFilePath("apps/@@missing_name@@/file.txt", values)
		var unknownErr *domain.UnknownPlaceholderError
		if !errors.As(err, &unknownErr) {
			t.Fatalf("expected *domain.UnknownPlaceholderError, got %T: %v", err, err)
		}
		if unknownErr.Name != "missing_name" || unknownErr.Path != "apps/@@missing_name@@/file.txt" {
			t.Fatalf("unexpected error fields: %+v", unknownErr)
		}
		msg := unknownErr.Error()
		if !strings.Contains(msg, "missing_name") {
			t.Fatalf("error message %q does not name missing_name", msg)
		}
	})

	t.Run("rejects invalid inputs, markers, and rendered segments", func(t *testing.T) {
		cases := []struct {
			name  string
			input string
			field string
		}{
			{name: "empty path", input: "", field: "path"},
			{name: "absolute path", input: "/abs/file", field: "path"},
			{name: "trailing slash", input: "dir/", field: "path"},
			{name: "dotdot segment", input: "a/../b", field: "path"},
			{name: "backslash in input", input: `a\b`, field: "path"},
			{name: "nul in input", input: "a\x00b", field: "path"},
			{name: "only tmpl extension", input: ".tmpl", field: "path"},
			{name: "dir ending with only tmpl", input: "a/.tmpl", field: "path"},
			{name: "unclosed marker", input: "apps/@@project_name", field: "path"},
			{name: "stray closing marker", input: "apps/project@@", field: "path"},
			{name: "leftover marker after valid token", input: "apps/@@project_name@@x@@", field: "path"},
			{name: "empty marker", input: "apps/@@@@/file.txt", field: "path"},
			{name: "invalid token name uppercase", input: "apps/@@Project@@/file.txt", field: "placeholder"},
			{name: "invalid token name digit start", input: "apps/@@1name@@/file.txt", field: "placeholder"},
			{name: "non-string value", input: "apps/@@flag@@/file.txt", field: "placeholder"},
			{name: "empty rendered segment", input: "apps/@@empty@@/file.txt", field: "path"},
			{name: "empty after tmpl strip", input: "apps/@@empty@@.tmpl", field: "path"},
			{name: "dot rendered segment", input: "apps/@@dot@@/file.txt", field: "path"},
			{name: "dotdot rendered segment", input: "apps/@@dotdot@@/file.txt", field: "path"},
			{name: "slash in rendered value", input: "apps/@@slash@@/file.txt", field: "path"},
			{name: "backslash in rendered value", input: "apps/@@backslash@@/file.txt", field: "path"},
			{name: "nul in rendered value", input: "apps/@@nul@@/file.txt", field: "path"},
			{name: "leftover markers in rendered value", input: "apps/@@markers@@/file.txt", field: "path"},
		}
		for _, tc := range cases {
			t.Run(tc.name, func(t *testing.T) {
				_, err := domain.RenderFilePath(tc.input, values)
				var valErr *domain.ValidationError
				if !errors.As(err, &valErr) {
					t.Fatalf("input %q: expected *domain.ValidationError, got %T: %v", tc.input, err, err)
				}
				if valErr.Field != tc.field {
					t.Fatalf("input %q: Field = %q, want %q", tc.input, valErr.Field, tc.field)
				}
			})
		}
	})
}

func TestRenderDirPath(t *testing.T) {
	values := map[string]any{"project_name": "demo"}

	got, err := domain.RenderDirPath("apps/@@project_name@@.tmpl", values)
	if err != nil {
		t.Fatalf("RenderDirPath() unexpected error: %v", err)
	}
	if got != "apps/demo.tmpl" {
		t.Fatalf("got %q, want apps/demo.tmpl", got)
	}

	_, err = domain.RenderDirPath("apps/@@unknown@@", values)
	var unknownErr *domain.UnknownPlaceholderError
	if !errors.As(err, &unknownErr) {
		t.Fatalf("expected *domain.UnknownPlaceholderError, got %T: %v", err, err)
	}
	if unknownErr.Name != "unknown" {
		t.Fatalf("Name = %q, want unknown", unknownErr.Name)
	}
}

func formatPlanSnapshot(plan domain.Plan) string {
	var b strings.Builder
	for _, op := range plan.Ops {
		kind := "file"
		if op.Kind == domain.OpCreateDir {
			kind = "dir"
		}
		fmt.Fprintf(&b, "%s|%04o|%s|%s|%s\n", kind, op.Mode, op.Path, op.PackID, string(op.Content))
	}
	return b.String()
}

func TestRenderPlan(t *testing.T) {
	core, err := domain.NewPack(domain.PackSpec{
		ID:           "core",
		Kind:         "core",
		Placeholders: []string{"project_name", "root_package", "signer"},
		DefaultClass: "managed",
		Files: map[string]string{
			"allowed_signers": "protected",
		},
		Executable: []string{"scripts/check.sh.tmpl"},
		EmptyDirs:  []string{"dir.tmpl"},
	})
	if err != nil {
		t.Fatalf("NewPack() unexpected error: %v", err)
	}

	values := map[string]any{
		"project_name": "demo",
		"root_package": "example.com/demo",
		"signer":       "danpamine",
	}

	t.Run("matches golden snapshot and leaves no markers", func(t *testing.T) {
		plan, buildErr := domain.BuildPlan([]domain.PackInput{{
			Pack: core,
			Files: []domain.PackFile{
				{
					Path:    "allowed_signers",
					Content: []byte(`<% .signer %> namespaces="git" example-signer-key`),
				},
				{
					Path:    "apps/@@project_name@@/go.mod.tmpl",
					Content: []byte("module <% .root_package %>"),
				},
				{
					Path: "scripts/check.sh.tmpl",
					Content: []byte(strings.Join([]string{
						"#!/usr/bin/env bash",
						`echo "${{ matrix.os }} {{ title }} ${#items[@]}"`,
						`if [[ -n "<% .project_name %>" ]]; then`,
						`  echo "ok"`,
						`fi`,
					}, "\n")),
				},
			},
		}})
		if buildErr != nil {
			t.Fatalf("BuildPlan() unexpected error: %v", buildErr)
		}

		rendered, renderErr := domain.RenderPlan(plan, values)
		if renderErr != nil {
			t.Fatalf("RenderPlan() unexpected error: %v", renderErr)
		}

		for _, op := range rendered.Ops {
			if strings.Contains(op.Path, "@@") {
				t.Fatalf("rendered path %q still contains @@", op.Path)
			}
			if op.Kind == domain.OpWriteFile && bytes.Contains(op.Content, []byte("<%")) {
				t.Fatalf("rendered file %q still contains <%%", op.Path)
			}
		}

		want := `file|0644|allowed_signers|core|danpamine namespaces="git" example-signer-key
file|0644|apps/demo/go.mod|core|module example.com/demo
dir|0755|dir.tmpl|core|
file|0755|scripts/check.sh|core|#!/usr/bin/env bash
echo "${{ matrix.os }} {{ title }} ${#items[@]}"
if [[ -n "demo" ]]; then
  echo "ok"
fi
`
		got := formatPlanSnapshot(rendered)
		if got != want {
			t.Fatalf("snapshot mismatch:\ngot:\n%s\nwant:\n%s", got, want)
		}

		repeated, repeatErr := domain.RenderPlan(plan, values)
		if repeatErr != nil {
			t.Fatalf("second RenderPlan() unexpected error: %v", repeatErr)
		}
		if formatPlanSnapshot(repeated) != got {
			t.Fatal("RenderPlan() produced different output on repeat")
		}
		if !slices.EqualFunc(rendered.Ops, repeated.Ops, func(a, b domain.FileOp) bool {
			return a.Kind == b.Kind && a.Path == b.Path && a.Class == b.Class &&
				a.Mode == b.Mode && a.PackID == b.PackID && bytes.Equal(a.Content, b.Content)
		}) {
			t.Fatal("RenderPlan() ops differ on repeat")
		}
	})

	t.Run("detects path conflict after rendering", func(t *testing.T) {
		pack, packErr := domain.NewPack(domain.PackSpec{
			ID:           "core",
			Kind:         "core",
			DefaultClass: "managed",
		})
		if packErr != nil {
			t.Fatalf("NewPack() unexpected error: %v", packErr)
		}
		plan, buildErr := domain.BuildPlan([]domain.PackInput{{
			Pack: pack,
			Files: []domain.PackFile{
				{Path: "foo.go", Content: []byte("a")},
				{Path: "foo.go.tmpl", Content: []byte("b")},
			},
		}})
		if buildErr != nil {
			t.Fatalf("BuildPlan() unexpected error: %v", buildErr)
		}
		_, renderErr := domain.RenderPlan(plan, values)
		var conflictErr *domain.PathConflictError
		if !errors.As(renderErr, &conflictErr) {
			t.Fatalf("expected *domain.PathConflictError, got %T: %v", renderErr, renderErr)
		}
		if conflictErr.Path != "foo.go" {
			t.Fatalf("Path = %q, want foo.go", conflictErr.Path)
		}
	})

	t.Run("detects file and dir conflict after rendering", func(t *testing.T) {
		pack, packErr := domain.NewPack(domain.PackSpec{
			ID:           "core",
			Kind:         "core",
			DefaultClass: "managed",
			EmptyDirs:    []string{"a/@@project_name@@"},
		})
		if packErr != nil {
			t.Fatalf("NewPack() unexpected error: %v", packErr)
		}
		plan, buildErr := domain.BuildPlan([]domain.PackInput{{
			Pack: pack,
			Files: []domain.PackFile{
				{Path: "a/demo/child.txt", Content: []byte("child")},
			},
		}})
		if buildErr != nil {
			t.Fatalf("BuildPlan() unexpected error: %v", buildErr)
		}
		_, renderErr := domain.RenderPlan(plan, values)
		var conflictErr *domain.PathConflictError
		if !errors.As(renderErr, &conflictErr) {
			t.Fatalf("expected *domain.PathConflictError, got %T: %v", renderErr, renderErr)
		}
	})

	t.Run("propagates path, dir, and content render errors", func(t *testing.T) {
		pack, packErr := domain.NewPack(domain.PackSpec{
			ID:           "core",
			Kind:         "core",
			DefaultClass: "managed",
		})
		if packErr != nil {
			t.Fatalf("NewPack() unexpected error: %v", packErr)
		}

		badFilePath, buildErr := domain.BuildPlan([]domain.PackInput{{
			Pack:  pack,
			Files: []domain.PackFile{{Path: "@@missing@@.txt", Content: []byte("ok")}},
		}})
		if buildErr != nil {
			t.Fatalf("BuildPlan() unexpected error: %v", buildErr)
		}
		_, renderErr := domain.RenderPlan(badFilePath, values)
		var unknownErr *domain.UnknownPlaceholderError
		if !errors.As(renderErr, &unknownErr) || unknownErr.Name != "missing" {
			t.Fatalf("expected UnknownPlaceholderError for missing, got %v", renderErr)
		}

		badContent, buildErr := domain.BuildPlan([]domain.PackInput{{
			Pack:  pack,
			Files: []domain.PackFile{{Path: "ok.txt", Content: []byte("<% .missing_body %>")}},
		}})
		if buildErr != nil {
			t.Fatalf("BuildPlan() unexpected error: %v", buildErr)
		}
		_, renderErr = domain.RenderPlan(badContent, values)
		if renderErr == nil {
			t.Fatal("expected content render error")
		}
		msg := renderErr.Error()
		if !strings.Contains(msg, "missing_body") {
			t.Fatalf("error %q does not name missing_body", msg)
		}

		dirPack, packErr := domain.NewPack(domain.PackSpec{
			ID:           "core",
			Kind:         "core",
			DefaultClass: "managed",
			EmptyDirs:    []string{"@@missing_dir@@"},
		})
		if packErr != nil {
			t.Fatalf("NewPack() unexpected error: %v", packErr)
		}
		badDirPath, buildErr := domain.BuildPlan([]domain.PackInput{{Pack: dirPack}})
		if buildErr != nil {
			t.Fatalf("BuildPlan() unexpected error: %v", buildErr)
		}
		_, renderErr = domain.RenderPlan(badDirPath, values)
		if !errors.As(renderErr, &unknownErr) || unknownErr.Name != "missing_dir" {
			t.Fatalf("expected UnknownPlaceholderError for missing_dir, got %v", renderErr)
		}
	})
}
