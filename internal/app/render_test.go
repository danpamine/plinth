package app_test

import (
	"bytes"
	"errors"
	"strings"
	"testing"

	"plinth/internal/app"
)

func TestAppRenderHelpers(t *testing.T) {
	values := map[string]any{
		"project_name": "demo",
		"root_package": "example.com/demo",
		"signer":       "danpamine",
	}

	t.Run("renders content and rejects printf and missing key", func(t *testing.T) {
		got, err := app.RenderContent("README.md.tmpl", []byte("# <% .project_name %>\n"), values)
		if err != nil {
			t.Fatalf("RenderContent() unexpected error: %v", err)
		}
		if string(got) != "# demo\n" {
			t.Fatalf("got %q, want # demo\\n", got)
		}

		_, err = app.RenderContent("printf.txt", []byte(`<% printf "%s" .project_name %>`), values)
		var printfErr *app.PrintfDisabledError
		if !errors.As(err, &printfErr) {
			t.Fatalf("expected *app.PrintfDisabledError, got %T: %v", err, err)
		}

		_, err = app.RenderContent("missing.txt", []byte("<% .missing_key %>"), values)
		if err == nil {
			t.Fatal("expected error for missing key")
		}
		msg := err.Error()
		if !strings.Contains(msg, "missing_key") {
			t.Fatalf("error %q does not name missing_key", msg)
		}
	})

	t.Run("renders file and dir paths and fails on unknown marker", func(t *testing.T) {
		filePath, err := app.RenderFilePath("apps/@@project_name@@/go.mod.tmpl", values)
		if err != nil {
			t.Fatalf("RenderFilePath() unexpected error: %v", err)
		}
		if filePath != "apps/demo/go.mod" {
			t.Fatalf("got %q, want apps/demo/go.mod", filePath)
		}

		dirPath, err := app.RenderDirPath("apps/@@project_name@@.tmpl", values)
		if err != nil {
			t.Fatalf("RenderDirPath() unexpected error: %v", err)
		}
		if dirPath != "apps/demo.tmpl" {
			t.Fatalf("got %q, want apps/demo.tmpl", dirPath)
		}

		_, err = app.RenderFilePath("apps/@@unknown_file@@.txt", values)
		var unknownErr *app.UnknownPlaceholderError
		if !errors.As(err, &unknownErr) || unknownErr.Name != "unknown_file" {
			t.Fatalf("expected UnknownPlaceholderError for unknown_file, got %v", err)
		}

		_, err = app.RenderDirPath("apps/@@unknown_dir@@", values)
		if !errors.As(err, &unknownErr) || unknownErr.Name != "unknown_dir" {
			t.Fatalf("expected UnknownPlaceholderError for unknown_dir, got %v", err)
		}
	})

	t.Run("renders plan deterministically and propagates errors", func(t *testing.T) {
		plan := app.Plan{
			Ops: []app.FileOp{
				{
					Kind:    app.OpWriteFile,
					Path:    "apps/@@project_name@@/main.go.tmpl",
					Class:   app.ClassOwned,
					Mode:    app.ModeFile,
					Content: []byte("package <% .project_name %>\n"),
					PackID:  "core",
				},
			},
		}
		first, err := app.RenderPlan(plan, values)
		if err != nil {
			t.Fatalf("RenderPlan() unexpected error: %v", err)
		}
		second, err := app.RenderPlan(plan, values)
		if err != nil {
			t.Fatalf("second RenderPlan() unexpected error: %v", err)
		}
		if len(first.Ops) != 1 || first.Ops[0].Path != "apps/demo/main.go" {
			t.Fatalf("unexpected rendered ops: %+v", first.Ops)
		}
		if !bytes.Equal(first.Ops[0].Content, second.Ops[0].Content) {
			t.Fatalf("non-deterministic output: %q vs %q", first.Ops[0].Content, second.Ops[0].Content)
		}

		_, err = app.RenderPlan(plan, map[string]any{})
		var unknownErr *app.UnknownPlaceholderError
		if !errors.As(err, &unknownErr) {
			t.Fatalf("expected *app.UnknownPlaceholderError, got %T: %v", err, err)
		}
	})
}
