package adapters

import (
	"context"
	"errors"
	"fmt"
	"io/fs"
	"os"
	"path/filepath"
	"slices"
	"strings"
	"syscall"

	"plinth/internal/app"
)

const stagingDirPattern = ".plinth-tmp-*"

type fsOps struct {
	abs       func(string) (string, error)
	stat      func(string) (fs.FileInfo, error)
	lstat     func(string) (fs.FileInfo, error)
	readDir   func(string) ([]os.DirEntry, error)
	mkdir     func(string, fs.FileMode) error
	mkdirAll  func(string, fs.FileMode) error
	mkdirTemp func(string, string) (string, error)
	writeFile func(string, []byte, fs.FileMode) error
	chmod     func(string, fs.FileMode) error
	// why: os.Rename rejects empty dirs; syscall.Rename replaces them atomically.
	rename    func(string, string) error
	remove    func(string) error
	removeAll func(string) error
}

func defaultFSOps() fsOps {
	return fsOps{
		abs:       filepath.Abs,
		stat:      os.Stat,
		lstat:     os.Lstat,
		readDir:   os.ReadDir,
		mkdir:     os.Mkdir,
		mkdirAll:  os.MkdirAll,
		mkdirTemp: os.MkdirTemp,
		writeFile: os.WriteFile,
		chmod:     os.Chmod,
		rename:    syscall.Rename,
		remove:    os.Remove,
		removeAll: os.RemoveAll,
	}
}

type targetStatus struct {
	empty bool
	mode  fs.FileMode
}

type OSFileSystem struct {
	ops fsOps
}

var _ app.FileSystem = (*OSFileSystem)(nil)

func NewOSFileSystem() *OSFileSystem {
	return newOSFileSystemWithOps(defaultFSOps())
}

func newOSFileSystemWithOps(ops fsOps) *OSFileSystem {
	return &OSFileSystem{ops: ops}
}

func (f *OSFileSystem) IsEmpty(path string) (bool, error) {
	status, err := f.checkEmpty(path)
	return status.empty, err
}

func (f *OSFileSystem) checkEmpty(path string) (targetStatus, error) {
	if strings.TrimSpace(path) == "" {
		return targetStatus{}, &app.ValidationError{Field: "target", Reason: "is required"}
	}
	info, err := f.ops.lstat(path)
	if err != nil {
		if errors.Is(err, fs.ErrNotExist) {
			return targetStatus{empty: true, mode: app.ModeDir}, nil
		}
		return targetStatus{}, fmt.Errorf("stat target %q: %w", path, err)
	}
	if !info.IsDir() {
		return targetStatus{}, nil
	}
	entries, err := f.ops.readDir(path)
	if err != nil {
		return targetStatus{}, fmt.Errorf("read target %q: %w", path, err)
	}
	return targetStatus{empty: len(entries) == 0, mode: info.Mode().Perm()}, nil
}

func (f *OSFileSystem) Apply(target string, plan app.Plan) error {
	return f.ApplyContext(context.Background(), target, plan)
}

func (f *OSFileSystem) ApplyContext(ctx context.Context, target string, plan app.Plan) error {
	status, err := f.checkEmpty(target)
	if err != nil {
		return err
	}
	if !status.empty {
		return &app.TargetNotEmptyError{Target: target}
	}
	absTarget, err := f.ops.abs(target)
	if err != nil {
		return fmt.Errorf("resolve target %q: %w", target, err)
	}
	if err := ctx.Err(); err != nil {
		return fmt.Errorf("cancel before writing %q: %w", target, err)
	}
	createdParents, err := f.ensureParentDirs(filepath.Dir(absTarget))
	if err != nil {
		return f.cleanup(err, "", createdParents)
	}
	stage, err := f.ops.mkdirTemp(filepath.Dir(absTarget), stagingDirPattern)
	if err != nil {
		return f.cleanup(fmt.Errorf("create staging directory for %q: %w", target, err), "", createdParents)
	}
	for _, op := range plan.Ops {
		if err := ctx.Err(); err != nil {
			return f.cleanup(fmt.Errorf("cancel while writing %q: %w", target, err), stage, createdParents)
		}
		if opErr := f.applyOp(stage, op); opErr != nil {
			return f.cleanup(opErr, stage, createdParents)
		}
	}
	if err := ctx.Err(); err != nil {
		return f.cleanup(fmt.Errorf("cancel while writing %q: %w", target, err), stage, createdParents)
	}
	if err := f.ops.chmod(stage, status.mode); err != nil {
		return f.cleanup(fmt.Errorf("set permissions on %q: %w", target, err), stage, createdParents)
	}
	if err := ctx.Err(); err != nil {
		return f.cleanup(fmt.Errorf("cancel before moving %q: %w", target, err), stage, createdParents)
	}
	if err := f.ops.rename(stage, absTarget); err != nil {
		return f.cleanup(fmt.Errorf("move staging directory into %q: %w", target, err), stage, createdParents)
	}
	return nil
}

func (f *OSFileSystem) ensureParentDirs(dir string) ([]string, error) {
	var missing []string
	for cur := dir; cur != filepath.Dir(cur); cur = filepath.Dir(cur) {
		info, err := f.ops.stat(cur)
		if err == nil {
			if !info.IsDir() {
				return nil, fmt.Errorf("parent %q: %w", cur, syscall.ENOTDIR)
			}
			break
		}
		if !errors.Is(err, fs.ErrNotExist) {
			return nil, fmt.Errorf("stat parent %q: %w", cur, err)
		}
		missing = append(missing, cur)
	}
	slices.Reverse(missing)
	created := make([]string, 0, len(missing))
	for _, d := range missing {
		if err := f.ops.mkdir(d, app.ModeDir); err != nil {
			return created, fmt.Errorf("create parent %q: %w", d, err)
		}
		created = append(created, d)
	}
	return created, nil
}

func (f *OSFileSystem) cleanup(cause error, stage string, createdParents []string) error {
	errs := []error{cause}
	if stage != "" {
		if err := f.ops.removeAll(stage); err != nil {
			errs = append(errs, fmt.Errorf("remove staging directory %q: %w", stage, err))
		}
	}
	for i := len(createdParents) - 1; i >= 0; i-- {
		if err := f.ops.remove(createdParents[i]); err != nil {
			errs = append(errs, fmt.Errorf("remove parent %q: %w", createdParents[i], err))
		}
	}
	return errors.Join(errs...)
}

func (f *OSFileSystem) applyOp(stage string, op app.FileOp) error {
	dest, err := resolveStagePath(stage, op.Path)
	if err != nil {
		return err
	}
	switch op.Kind {
	case app.OpCreateDir:
		mode := op.Mode
		if mode == 0 {
			mode = app.ModeDir
		}
		return f.makeStageDirs(stage, dest, mode, fmt.Sprintf("directory %q", op.Path))
	case app.OpWriteFile:
		if err := f.makeStageDirs(stage, filepath.Dir(dest), app.ModeDir, fmt.Sprintf("parent directory for %q", op.Path)); err != nil {
			return err
		}
		mode := op.Mode
		if mode == 0 {
			mode = app.ModeFile
		}
		if err := f.ops.writeFile(dest, op.Content, mode); err != nil {
			return fmt.Errorf("write file %q: %w", op.Path, err)
		}
		if err := f.ops.chmod(dest, mode); err != nil {
			return fmt.Errorf("set permissions on %q: %w", op.Path, err)
		}
		return nil
	default:
		return &app.ValidationError{Field: "op.kind", Value: string(op.Kind), Reason: "is not supported"}
	}
}

func (f *OSFileSystem) makeStageDirs(stage, dir string, leafMode fs.FileMode, label string) error {
	if err := f.ops.mkdirAll(dir, leafMode); err != nil {
		return fmt.Errorf("create %s: %w", label, err)
	}
	for cur := dir; cur != stage && cur != filepath.Dir(cur); cur = filepath.Dir(cur) {
		mode := app.ModeDir
		if cur == dir {
			mode = leafMode
		}
		if err := f.ops.chmod(cur, mode); err != nil {
			return fmt.Errorf("set permissions on %s: %w", label, err)
		}
	}
	return nil
}

func resolveStagePath(stage, rel string) (string, error) {
	if rel == "" ||
		strings.HasPrefix(rel, "/") ||
		strings.HasSuffix(rel, "/") ||
		strings.Contains(rel, "\\") ||
		!filepath.IsLocal(rel) ||
		slices.Contains(strings.Split(rel, "/"), "..") ||
		slices.Contains(strings.Split(rel, "/"), ".") {
		return "", &app.ValidationError{Field: "path", Value: rel, Reason: "is not a valid relative path"}
	}
	return filepath.Join(stage, filepath.FromSlash(rel)), nil
}
