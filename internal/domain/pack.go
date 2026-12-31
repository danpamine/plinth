package domain

import (
	"fmt"
	"maps"
	"regexp"
	"slices"
	"strings"
)

type FileClass string

const (
	ClassProtected FileClass = "protected"
	ClassManaged   FileClass = "managed"
	ClassOwned     FileClass = "owned"
)

const maxPackNameLen = 64

var (
	packNamePattern        = regexp.MustCompile(`^[a-z][a-z0-9]*(?:-[a-z0-9]+)*$`)
	placeholderNamePattern = regexp.MustCompile(`^[a-z][a-z0-9_]*$`)
)

type PackSpec struct {
	ID           string
	Kind         string
	Requires     []string
	Placeholders []string
	DefaultClass string
	Files        map[string]string
	Executable   []string
	EmptyDirs    []string
}

type Pack struct {
	ID           string
	Kind         string
	Requires     []string
	Placeholders []string
	DefaultClass FileClass
	Files        map[string]FileClass
	Executable   []string
	EmptyDirs    []string
}

type ValidationError struct {
	Field  string
	Value  string
	Reason string
}

func (e *ValidationError) Error() string {
	if e.Value == "" {
		return fmt.Sprintf("%s: %s", e.Field, e.Reason)
	}
	return fmt.Sprintf("%s %q: %s", e.Field, e.Value, e.Reason)
}

func NewPack(spec PackSpec) (Pack, error) {
	if err := validateRequiredName("id", spec.ID); err != nil {
		return Pack{}, err
	}
	if err := validateRequiredName("kind", spec.Kind); err != nil {
		return Pack{}, err
	}
	defaultClass, err := parseRequiredClass("default_class", spec.DefaultClass)
	if err != nil {
		return Pack{}, err
	}
	if err := validateRequires(spec.ID, spec.Requires); err != nil {
		return Pack{}, err
	}
	if err := validatePlaceholders(spec.Placeholders); err != nil {
		return Pack{}, err
	}
	files, err := validateFiles(spec.Files)
	if err != nil {
		return Pack{}, err
	}
	if err := validateUniquePaths("executable", spec.Executable); err != nil {
		return Pack{}, err
	}
	if err := validateUniquePaths("empty_dirs", spec.EmptyDirs); err != nil {
		return Pack{}, err
	}
	if err := validatePathConflicts(files, spec.Executable, spec.EmptyDirs); err != nil {
		return Pack{}, err
	}
	return Pack{
		ID:           spec.ID,
		Kind:         spec.Kind,
		Requires:     slices.Clone(spec.Requires),
		Placeholders: slices.Clone(spec.Placeholders),
		DefaultClass: defaultClass,
		Files:        files,
		Executable:   slices.Clone(spec.Executable),
		EmptyDirs:    slices.Clone(spec.EmptyDirs),
	}, nil
}

func validateRequiredName(field, value string) error {
	if value == "" {
		return &ValidationError{Field: field, Reason: "is required"}
	}
	if !isValidName(value) {
		return &ValidationError{Field: field, Value: value, Reason: "is not a valid name"}
	}
	return nil
}

func isValidName(value string) bool {
	return len(value) <= maxPackNameLen && packNamePattern.MatchString(value)
}

func parseRequiredClass(field, value string) (FileClass, error) {
	if value == "" {
		return "", &ValidationError{Field: field, Reason: "is required"}
	}
	return parseFileClass(field, value)
}

func parseFileClass(field, value string) (FileClass, error) {
	switch FileClass(value) {
	case ClassProtected, ClassManaged, ClassOwned:
		return FileClass(value), nil
	default:
		return "", &ValidationError{Field: field, Value: value, Reason: "is not a valid file class"}
	}
}

func validateRequires(packID string, requires []string) error {
	seen := make(map[string]bool, len(requires))
	for _, req := range requires {
		if !isValidName(req) {
			return &ValidationError{Field: "requires", Value: req, Reason: "is not a valid name"}
		}
		if req == packID {
			return &ValidationError{Field: "requires", Value: req, Reason: "cannot require itself"}
		}
		if seen[req] {
			return &ValidationError{Field: "requires", Value: req, Reason: "is listed more than once"}
		}
		seen[req] = true
	}
	return nil
}

func validatePlaceholders(placeholders []string) error {
	seen := make(map[string]bool, len(placeholders))
	for _, name := range placeholders {
		if !placeholderNamePattern.MatchString(name) {
			return &ValidationError{
				Field:  "placeholders",
				Value:  name,
				Reason: "is not a valid placeholder name",
			}
		}
		if seen[name] {
			return &ValidationError{
				Field:  "placeholders",
				Value:  name,
				Reason: "is listed more than once",
			}
		}
		seen[name] = true
	}
	return nil
}

func validateFiles(raw map[string]string) (map[string]FileClass, error) {
	files := make(map[string]FileClass, len(raw))
	for _, path := range slices.Sorted(maps.Keys(raw)) {
		if !isValidPath(path) {
			return nil, &ValidationError{Field: "files", Value: path, Reason: "is not a valid path"}
		}
		class, err := parseFileClass("files", raw[path])
		if err != nil {
			return nil, err
		}
		files[path] = class
	}
	return files, nil
}

func validateUniquePaths(field string, paths []string) error {
	seen := make(map[string]bool, len(paths))
	for _, path := range paths {
		if !isValidPath(path) {
			return &ValidationError{Field: field, Value: path, Reason: "is not a valid path"}
		}
		if seen[path] {
			return &ValidationError{Field: field, Value: path, Reason: "is listed more than once"}
		}
		seen[path] = true
	}
	return nil
}

func isValidPath(path string) bool {
	if path == "" || strings.HasPrefix(path, "/") || strings.HasSuffix(path, "/") ||
		strings.Contains(path, "\\") || strings.ContainsRune(path, 0) {
		return false
	}
	for _, segment := range strings.Split(path, "/") {
		if segment == "" || segment == "." || segment == ".." {
			return false
		}
	}
	return true
}

func validatePathConflicts(files map[string]FileClass, executable, emptyDirs []string) error {
	filePaths := slices.Sorted(maps.Keys(files))
	for _, execPath := range executable {
		if hasChildPath(execPath, filePaths) {
			return &ValidationError{
				Field:  "executable",
				Value:  execPath,
				Reason: "is used as a directory in files",
			}
		}
	}
	for _, dirPath := range emptyDirs {
		if _, exists := files[dirPath]; exists || hasChildPath(dirPath, filePaths) {
			return &ValidationError{
				Field:  "empty_dirs",
				Value:  dirPath,
				Reason: "conflicts with files",
			}
		}
		if slices.Contains(executable, dirPath) || hasChildPath(dirPath, executable) {
			return &ValidationError{
				Field:  "empty_dirs",
				Value:  dirPath,
				Reason: "conflicts with executable",
			}
		}
	}
	return nil
}

func hasChildPath(dir string, paths []string) bool {
	prefix := dir + "/"
	for _, path := range paths {
		if strings.HasPrefix(path, prefix) {
			return true
		}
	}
	return false
}
