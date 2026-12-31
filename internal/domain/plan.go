package domain

import (
	"cmp"
	"fmt"
	"io/fs"
	"maps"
	"slices"
	"strings"
)

type OpKind string

const (
	OpWriteFile OpKind = "write_file"
	OpCreateDir OpKind = "create_dir"
)

const (
	ModeFile       fs.FileMode = 0o644
	ModeExecutable fs.FileMode = 0o755
	ModeDir        fs.FileMode = 0o755
)

type PackFile struct {
	Path    string
	Content []byte
}

type PackInput struct {
	Pack  Pack
	Files []PackFile
}

type FileOp struct {
	Kind    OpKind
	Path    string
	Class   FileClass
	Mode    fs.FileMode
	Content []byte
	PackID  string
}

type Plan struct {
	Ops []FileOp
}

type PathConflictError struct {
	Path         string
	FirstPackID  string
	SecondPackID string
}

func (e *PathConflictError) Error() string {
	if e.FirstPackID == e.SecondPackID {
		return fmt.Sprintf("path %q conflicts within pack %q", e.Path, e.FirstPackID)
	}
	return fmt.Sprintf("path %q conflicts between packs %q and %q", e.Path, e.FirstPackID, e.SecondPackID)
}

func (c FileClass) IsValid() bool {
	switch c {
	case ClassProtected, ClassManaged, ClassOwned:
		return true
	default:
		return false
	}
}

func (p Pack) ClassFor(path string) FileClass {
	if class, ok := p.Files[path]; ok {
		return class
	}
	return p.DefaultClass
}

func (p Plan) ClassFor(path string) (FileClass, bool) {
	for _, op := range p.Ops {
		if op.Path == path && op.Kind == OpWriteFile {
			return op.Class, true
		}
	}
	return "", false
}

func BuildPlan(inputs []PackInput) (Plan, error) {
	seenPacks := make(map[string]bool, len(inputs))
	entries := make(map[string]string)
	parentDirs := make(map[string]string)
	var ops []FileOp

	for _, input := range inputs {
		if err := validatePackForPlan(input.Pack, seenPacks); err != nil {
			return Plan{}, err
		}
		packOps, err := buildPackOps(input, entries, parentDirs)
		if err != nil {
			return Plan{}, err
		}
		ops = append(ops, packOps...)
	}

	slices.SortFunc(ops, func(a, b FileOp) int {
		return cmp.Compare(a.Path, b.Path)
	})
	return Plan{Ops: ops}, nil
}

func validatePackForPlan(pack Pack, seenPacks map[string]bool) error {
	if err := validateRequiredName("id", pack.ID); err != nil {
		return err
	}
	if seenPacks[pack.ID] {
		return &ValidationError{Field: "id", Value: pack.ID, Reason: "is listed more than once"}
	}
	seenPacks[pack.ID] = true
	if pack.DefaultClass == "" {
		return &ValidationError{Field: "default_class", Reason: "is required"}
	}
	if !pack.DefaultClass.IsValid() {
		return &ValidationError{Field: "default_class", Value: string(pack.DefaultClass), Reason: "is not a valid file class"}
	}
	for _, path := range slices.Sorted(maps.Keys(pack.Files)) {
		if !isValidPath(path) {
			return &ValidationError{Field: "files", Value: path, Reason: "is not a valid path"}
		}
		if !pack.Files[path].IsValid() {
			return &ValidationError{Field: "files", Value: string(pack.Files[path]), Reason: "is not a valid file class"}
		}
	}
	return nil
}

func buildPackOps(input PackInput, entries, parentDirs map[string]string) ([]FileOp, error) {
	packFiles := make(map[string]bool, len(input.Files))
	ops := make([]FileOp, 0, len(input.Files)+len(input.Pack.EmptyDirs))
	for _, file := range input.Files {
		if !isValidPath(file.Path) {
			return nil, &ValidationError{Field: "path", Value: file.Path, Reason: "is not a valid path"}
		}
		if err := recordPath(file.Path, input.Pack.ID, entries, parentDirs); err != nil {
			return nil, err
		}
		packFiles[file.Path] = true
		mode := ModeFile
		if slices.Contains(input.Pack.Executable, file.Path) {
			mode = ModeExecutable
		}
		ops = append(ops, FileOp{
			Kind:    OpWriteFile,
			Path:    file.Path,
			Class:   input.Pack.ClassFor(file.Path),
			Mode:    mode,
			Content: slices.Clone(file.Content),
			PackID:  input.Pack.ID,
		})
	}
	if err := validatePackFileRefs(input.Pack, packFiles); err != nil {
		return nil, err
	}
	for _, dir := range input.Pack.EmptyDirs {
		if !isValidPath(dir) {
			return nil, &ValidationError{Field: "empty_dirs", Value: dir, Reason: "is not a valid path"}
		}
		if err := recordPath(dir, input.Pack.ID, entries, parentDirs); err != nil {
			return nil, err
		}
		ops = append(ops, FileOp{
			Kind:   OpCreateDir,
			Path:   dir,
			Mode:   ModeDir,
			PackID: input.Pack.ID,
		})
	}
	return ops, nil
}

func validatePackFileRefs(pack Pack, packFiles map[string]bool) error {
	for _, path := range slices.Sorted(maps.Keys(pack.Files)) {
		if !packFiles[path] {
			return &ValidationError{Field: "files", Value: path, Reason: "is not among the pack files"}
		}
	}
	for _, path := range pack.Executable {
		if !packFiles[path] {
			return &ValidationError{Field: "executable", Value: path, Reason: "is not among the pack files"}
		}
	}
	return nil
}

func recordPath(path, packID string, entries, parentDirs map[string]string) error {
	if existingPack, ok := entries[path]; ok {
		return &PathConflictError{Path: path, FirstPackID: existingPack, SecondPackID: packID}
	}
	if existingPack, ok := parentDirs[path]; ok {
		return &PathConflictError{Path: path, FirstPackID: existingPack, SecondPackID: packID}
	}
	ancestors := parentPaths(path)
	for _, ancestor := range ancestors {
		if existingPack, ok := entries[ancestor]; ok {
			return &PathConflictError{Path: path, FirstPackID: existingPack, SecondPackID: packID}
		}
	}
	entries[path] = packID
	for _, ancestor := range ancestors {
		if _, ok := parentDirs[ancestor]; !ok {
			parentDirs[ancestor] = packID
		}
	}
	return nil
}

func parentPaths(path string) []string {
	var parents []string
	for i := strings.IndexByte(path, '/'); i >= 0; {
		parents = append(parents, path[:i])
		next := strings.IndexByte(path[i+1:], '/')
		if next < 0 {
			break
		}
		i += next + 1
	}
	return parents
}
