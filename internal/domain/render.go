package domain

import (
	"bytes"
	"cmp"
	"fmt"
	"slices"
	"strings"
	"text/template"
)

const (
	nameMarker = "@@"
	tmplSuffix = ".tmpl"
)

type PrintfDisabledError struct{}

func (e *PrintfDisabledError) Error() string {
	return "printf is disabled in pack templates"
}

type UnknownPlaceholderError struct {
	Name string
	Path string
}

func (e *UnknownPlaceholderError) Error() string {
	return fmt.Sprintf("path %q: unknown placeholder %q", e.Path, e.Name)
}

func RenderContent(name string, content []byte, values map[string]any) ([]byte, error) {
	tmpl, err := template.New(name).
		Delims("<%", "%>").
		Option("missingkey=error").
		Funcs(template.FuncMap{
			"printf": func(_ ...any) (string, error) {
				return "", &PrintfDisabledError{}
			},
		}).
		Parse(string(content))
	if err != nil {
		return nil, fmt.Errorf("parse content %q: %w", name, err)
	}
	data := values
	if data == nil {
		data = map[string]any{}
	}
	var buf bytes.Buffer
	if err := tmpl.Execute(&buf, data); err != nil {
		return nil, fmt.Errorf("render content %q: %w", name, err)
	}
	return buf.Bytes(), nil
}

func RenderFilePath(path string, values map[string]any) (string, error) {
	return renderPath(path, values, true)
}

func RenderDirPath(path string, values map[string]any) (string, error) {
	return renderPath(path, values, false)
}

func RenderPlan(plan Plan, values map[string]any) (Plan, error) {
	entries := make(map[string]string, len(plan.Ops))
	parentDirs := make(map[string]string)
	ops := make([]FileOp, 0, len(plan.Ops))

	for _, op := range plan.Ops {
		renderedPath, err := renderOpPath(op, values)
		if err != nil {
			return Plan{}, err
		}
		if err := recordPath(renderedPath, op.PackID, entries, parentDirs); err != nil {
			return Plan{}, err
		}
		var content []byte
		if op.Kind == OpWriteFile {
			content, err = RenderContent(op.Path, op.Content, values)
			if err != nil {
				return Plan{}, err
			}
		}
		ops = append(ops, FileOp{
			Kind:    op.Kind,
			Path:    renderedPath,
			Class:   op.Class,
			Mode:    op.Mode,
			Content: content,
			PackID:  op.PackID,
		})
	}

	slices.SortFunc(ops, func(a, b FileOp) int {
		return cmp.Compare(a.Path, b.Path)
	})
	return Plan{Ops: ops}, nil
}

func renderOpPath(op FileOp, values map[string]any) (string, error) {
	if op.Kind == OpCreateDir {
		return RenderDirPath(op.Path, values)
	}
	return RenderFilePath(op.Path, values)
}

func renderPath(path string, values map[string]any, stripTmpl bool) (string, error) {
	if !isValidPath(path) {
		return "", &ValidationError{Field: "path", Value: path, Reason: "is not a valid path"}
	}
	segments := strings.Split(path, "/")
	if stripTmpl {
		last := len(segments) - 1
		segments[last] = strings.TrimSuffix(segments[last], tmplSuffix)
		if segments[last] == "" {
			return "", &ValidationError{Field: "path", Value: path, Reason: "is empty after removing .tmpl suffix"}
		}
	}
	rendered := make([]string, len(segments))
	for i, segment := range segments {
		out, err := renderPathSegment(path, segment, values)
		if err != nil {
			return "", err
		}
		rendered[i] = out
	}
	return strings.Join(rendered, "/"), nil
}

func renderPathSegment(fullPath, segment string, values map[string]any) (string, error) {
	var out strings.Builder
	rest := segment
	for {
		start := strings.Index(rest, nameMarker)
		if start < 0 {
			out.WriteString(rest)
			break
		}
		out.WriteString(rest[:start])
		afterOpen := rest[start+len(nameMarker):]
		end := strings.Index(afterOpen, nameMarker)
		if end < 0 {
			return "", &ValidationError{Field: "path", Value: fullPath, Reason: "has unclosed @@ marker"}
		}
		name := afterOpen[:end]
		value, err := lookupPathPlaceholder(fullPath, name, values)
		if err != nil {
			return "", err
		}
		out.WriteString(value)
		rest = afterOpen[end+len(nameMarker):]
	}
	rendered := out.String()
	if err := validateRenderedSegment(fullPath, rendered); err != nil {
		return "", err
	}
	return rendered, nil
}

func lookupPathPlaceholder(fullPath, name string, values map[string]any) (string, error) {
	if name == "" {
		return "", &ValidationError{Field: "path", Value: fullPath, Reason: "has empty placeholder marker"}
	}
	if !placeholderNamePattern.MatchString(name) {
		return "", &ValidationError{Field: "placeholder", Value: name, Reason: "is not a valid placeholder name"}
	}
	raw, ok := values[name]
	if !ok {
		return "", &UnknownPlaceholderError{Name: name, Path: fullPath}
	}
	text, ok := raw.(string)
	if !ok {
		return "", &ValidationError{Field: "placeholder", Value: name, Reason: "must be a string for paths"}
	}
	return text, nil
}

func validateRenderedSegment(fullPath, segment string) error {
	if segment == "" || segment == "." || segment == ".." {
		return &ValidationError{Field: "path", Value: fullPath, Reason: "renders to an invalid path segment"}
	}
	if strings.Contains(segment, "/") || strings.Contains(segment, "\\") ||
		strings.ContainsRune(segment, 0) || strings.Contains(segment, nameMarker) {
		return &ValidationError{Field: "path", Value: fullPath, Reason: "renders to a disallowed path segment"}
	}
	return nil
}
