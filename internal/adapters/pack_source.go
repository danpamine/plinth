package adapters

import (
	"embed"
	"errors"
	"fmt"
	"io/fs"
	"path"

	"plinth/internal/app"
)

//go:embed all:packs
var embeddedPacks embed.FS

type FSPackSource struct {
	fsys fs.FS
}

var _ app.PackSource = (*FSPackSource)(nil)

func NewEmbeddedPackSource() (*FSPackSource, error) {
	return newSubPackSource(embeddedPacks, "packs")
}

func newSubPackSource(fsys fs.FS, dir string) (*FSPackSource, error) {
	sub, err := fs.Sub(fsys, dir)
	if err != nil {
		return nil, fmt.Errorf("open packs %q: %w", dir, err)
	}
	return NewFSPackSource(sub), nil
}

func NewFSPackSource(fsys fs.FS) *FSPackSource {
	return &FSPackSource{fsys: fsys}
}

func (s *FSPackSource) List() ([]string, error) {
	entries, err := fs.ReadDir(s.fsys, ".")
	if err != nil {
		return nil, fmt.Errorf("read packs directory: %w", err)
	}
	ids := make([]string, 0, len(entries))
	for _, entry := range entries {
		if !entry.IsDir() {
			return nil, &app.ValidationError{
				Field:  "packs",
				Value:  entry.Name(),
				Reason: "must be a pack directory",
			}
		}
		ids = append(ids, entry.Name())
	}
	return ids, nil
}

func (s *FSPackSource) Load(id string) (app.PackInput, error) {
	manifestPath := path.Join(id, "pack.toml")
	manifestBytes, err := fs.ReadFile(s.fsys, manifestPath)
	if err != nil {
		return app.PackInput{}, fmt.Errorf("read %q: %w", manifestPath, err)
	}
	pack, err := DecodePack(manifestBytes)
	if err != nil {
		return app.PackInput{}, fmt.Errorf("decode %q: %w", manifestPath, err)
	}
	files, err := s.readPackFiles(path.Join(id, "files"))
	if err != nil {
		return app.PackInput{}, err
	}
	return app.PackInput{
		Pack:  pack,
		Files: files,
	}, nil
}

func (s *FSPackSource) readPackFiles(filesRoot string) ([]app.PackFile, error) {
	info, err := fs.Stat(s.fsys, filesRoot)
	if err != nil {
		if errors.Is(err, fs.ErrNotExist) {
			return nil, nil
		}
		return nil, fmt.Errorf("stat %q: %w", filesRoot, err)
	}
	if !info.IsDir() {
		return nil, &app.ValidationError{
			Field:  "files",
			Value:  filesRoot,
			Reason: "must be a directory",
		}
	}
	var files []app.PackFile
	walkErr := fs.WalkDir(s.fsys, filesRoot, func(entryPath string, entry fs.DirEntry, err error) error {
		if err != nil {
			return err
		}
		if entryPath == filesRoot {
			return nil
		}
		entryType := entry.Type()
		if entryType&fs.ModeSymlink != 0 || (!entry.IsDir() && !entryType.IsRegular()) {
			return &app.ValidationError{
				Field:  "files",
				Value:  entryPath,
				Reason: "must be a regular file or directory",
			}
		}
		if entry.IsDir() {
			return nil
		}
		data, readErr := fs.ReadFile(s.fsys, entryPath)
		if readErr != nil {
			return fmt.Errorf("read %q: %w", entryPath, readErr)
		}
		rel := entryPath[len(filesRoot)+1:]
		files = append(files, app.PackFile{
			Path:    rel,
			Content: data,
		})
		return nil
	})
	if walkErr != nil {
		return nil, fmt.Errorf("walk %q: %w", filesRoot, walkErr)
	}
	return files, nil
}
