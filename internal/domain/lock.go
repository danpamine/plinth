package domain

import (
	"cmp"
	"crypto/sha256"
	"encoding/hex"
	"regexp"
	"slices"
	"strings"
)

var sha256HexPattern = regexp.MustCompile(`^[0-9a-f]{64}$`)

type LockPack struct {
	ID      string
	Version string
}

type LockFile struct {
	Path   string
	Class  FileClass
	SHA256 string
}

type Lock struct {
	ToolVersion     string
	ManifestVersion string
	Packs           []LockPack
	Files           []LockFile
}

type LockSpec struct {
	ToolVersion     string
	ManifestVersion string
	Packs           []LockPack
}

func BuildLock(spec LockSpec, plan Plan) (Lock, error) {
	if err := validateLockHeader(spec.ToolVersion, spec.ManifestVersion, spec.Packs); err != nil {
		return Lock{}, err
	}
	seenPacks := packIDSet(spec.Packs)
	seenFiles := make(map[string]bool, len(plan.Ops))
	var files []LockFile
	for _, op := range plan.Ops {
		if op.Kind != OpWriteFile {
			continue
		}
		if err := validateLockFileEntry(op.Path, op.Class, seenFiles); err != nil {
			return Lock{}, err
		}
		if !seenPacks[op.PackID] {
			return Lock{}, &ValidationError{
				Field:  "file.pack_id",
				Value:  op.PackID,
				Reason: "is not listed in packs",
			}
		}
		sum := sha256.Sum256(op.Content)
		files = append(files, LockFile{
			Path:   op.Path,
			Class:  op.Class,
			SHA256: hex.EncodeToString(sum[:]),
		})
	}
	packs := cloneSliceOrNil(spec.Packs)
	slices.SortFunc(packs, func(a, b LockPack) int {
		return cmp.Compare(a.ID, b.ID)
	})
	slices.SortFunc(files, func(a, b LockFile) int {
		return cmp.Compare(a.Path, b.Path)
	})
	return Lock{
		ToolVersion:     spec.ToolVersion,
		ManifestVersion: spec.ManifestVersion,
		Packs:           packs,
		Files:           files,
	}, nil
}

func NewLock(lock Lock) (Lock, error) {
	if err := validateLockHeader(lock.ToolVersion, lock.ManifestVersion, lock.Packs); err != nil {
		return Lock{}, err
	}
	seenFiles := make(map[string]bool, len(lock.Files))
	for _, file := range lock.Files {
		if err := validateLockFileEntry(file.Path, file.Class, seenFiles); err != nil {
			return Lock{}, err
		}
		if !sha256HexPattern.MatchString(file.SHA256) {
			return Lock{}, &ValidationError{
				Field:  "file.sha256",
				Value:  file.SHA256,
				Reason: "is not a valid lowercase sha256 hex digest",
			}
		}
	}
	return Lock{
		ToolVersion:     lock.ToolVersion,
		ManifestVersion: lock.ManifestVersion,
		Packs:           cloneSliceOrNil(lock.Packs),
		Files:           cloneSliceOrNil(lock.Files),
	}, nil
}

func validateLockHeader(toolVersion, manifestVersion string, packs []LockPack) error {
	if strings.TrimSpace(toolVersion) == "" {
		return &ValidationError{Field: "tool_version", Reason: "is required"}
	}
	if strings.TrimSpace(manifestVersion) == "" {
		return &ValidationError{Field: "manifest_version", Reason: "is required"}
	}
	seenPacks := make(map[string]bool, len(packs))
	for _, pack := range packs {
		if err := validateRequiredName("packs.id", pack.ID); err != nil {
			return err
		}
		if strings.TrimSpace(pack.Version) == "" {
			return &ValidationError{Field: "packs.version", Reason: "is required"}
		}
		if seenPacks[pack.ID] {
			return &ValidationError{Field: "packs.id", Value: pack.ID, Reason: "is listed more than once"}
		}
		seenPacks[pack.ID] = true
	}
	return nil
}

func packIDSet(packs []LockPack) map[string]bool {
	ids := make(map[string]bool, len(packs))
	for _, pack := range packs {
		ids[pack.ID] = true
	}
	return ids
}

func validateLockFileEntry(path string, class FileClass, seenFiles map[string]bool) error {
	if !isValidPath(path) {
		return &ValidationError{Field: "file.path", Value: path, Reason: "is not a valid path"}
	}
	if seenFiles[path] {
		return &ValidationError{Field: "file.path", Value: path, Reason: "is listed more than once"}
	}
	seenFiles[path] = true
	if !class.IsValid() {
		return &ValidationError{Field: "file.class", Value: string(class), Reason: "is not a valid file class"}
	}
	return nil
}

func cloneSliceOrNil[T any](items []T) []T {
	if len(items) == 0 {
		return nil
	}
	return slices.Clone(items)
}
