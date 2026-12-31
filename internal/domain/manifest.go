package domain

import (
	"fmt"
	"maps"
	"regexp"
	"slices"
	"strings"
)

const PlatformLinuxX8664 = "x86_64-unknown-linux-gnu"

var versionLiteralPattern = regexp.MustCompile(`\bv?[0-9]+\.[0-9]+\.[0-9]+(?:[-+][0-9A-Za-z.-]+)?\b`)

type ToolEntry struct {
	Version string
	Archive map[string]string
	SHA256  map[string]string
}

type Manifest struct {
	Version   string
	Languages map[string]string
	Tools     map[string]ToolEntry
}

type VersionLiteralError struct {
	Path    string
	Line    int
	Literal string
}

func (e *VersionLiteralError) Error() string {
	return fmt.Sprintf("pack file %q line %d: version literal %q is not allowed", e.Path, e.Line, e.Literal)
}

func SupportedPlatforms() []string {
	return []string{PlatformLinuxX8664}
}

func NewManifest(manifest Manifest) (Manifest, error) {
	if strings.TrimSpace(manifest.Version) == "" {
		return Manifest{}, &ValidationError{Field: "version", Reason: "is required"}
	}
	languages, err := validateLanguages(manifest.Languages)
	if err != nil {
		return Manifest{}, err
	}
	tools, err := validateTools(manifest.Tools)
	if err != nil {
		return Manifest{}, err
	}
	return Manifest{
		Version:   manifest.Version,
		Languages: languages,
		Tools:     tools,
	}, nil
}

func (m Manifest) LanguageVersion(name string) (string, bool) {
	version, ok := m.Languages[name]
	return version, ok
}

func (m Manifest) ToolVersion(name string) (string, bool) {
	entry, ok := m.Tools[name]
	if !ok {
		return "", false
	}
	return entry.Version, true
}

func (m Manifest) ToolSHA256(name, platform string) (string, bool) {
	entry, ok := m.Tools[name]
	if !ok {
		return "", false
	}
	sum, ok := entry.SHA256[platform]
	return sum, ok
}

func (m Manifest) ToolArchiveSHA256(name, platform string) (string, bool) {
	entry, ok := m.Tools[name]
	if !ok {
		return "", false
	}
	sum, ok := entry.Archive[platform]
	return sum, ok
}

func CheckPackVersionLiterals(files []PackFile) error {
	for _, file := range files {
		for index, line := range strings.Split(string(file.Content), "\n") {
			if match := versionLiteralPattern.FindString(line); match != "" {
				return &VersionLiteralError{
					Path:    file.Path,
					Line:    index + 1,
					Literal: match,
				}
			}
		}
	}
	return nil
}

func validateLanguages(raw map[string]string) (map[string]string, error) {
	if len(raw) == 0 {
		return nil, nil
	}
	languages := make(map[string]string, len(raw))
	for _, name := range slices.Sorted(maps.Keys(raw)) {
		if !isValidName(name) {
			return nil, &ValidationError{Field: "languages", Value: name, Reason: "is not a valid name"}
		}
		version := raw[name]
		if strings.TrimSpace(version) == "" {
			return nil, &ValidationError{Field: "languages." + name, Reason: "is required"}
		}
		languages[name] = version
	}
	return languages, nil
}

func validateTools(raw map[string]ToolEntry) (map[string]ToolEntry, error) {
	if len(raw) == 0 {
		return nil, nil
	}
	tools := make(map[string]ToolEntry, len(raw))
	for _, name := range slices.Sorted(maps.Keys(raw)) {
		if !isValidName(name) {
			return nil, &ValidationError{Field: "tools", Value: name, Reason: "is not a valid name"}
		}
		entry, err := validateToolEntry(name, raw[name])
		if err != nil {
			return nil, err
		}
		tools[name] = entry
	}
	return tools, nil
}

func validateToolEntry(name string, entry ToolEntry) (ToolEntry, error) {
	if strings.TrimSpace(entry.Version) == "" {
		return ToolEntry{}, &ValidationError{Field: "tools." + name + ".version", Reason: "is required"}
	}
	supported := SupportedPlatforms()
	archive, err := validatePlatformHashes("tools."+name+".archive", entry.Archive, supported, false)
	if err != nil {
		return ToolEntry{}, err
	}
	hashes, err := validatePlatformHashes("tools."+name+".sha256", entry.SHA256, supported, true)
	if err != nil {
		return ToolEntry{}, err
	}
	return ToolEntry{
		Version: entry.Version,
		Archive: archive,
		SHA256:  hashes,
	}, nil
}

func validatePlatformHashes(field string, raw map[string]string, supported []string, required bool) (map[string]string, error) {
	if len(raw) == 0 && !required {
		return nil, nil
	}
	if required {
		for _, platform := range supported {
			if _, ok := raw[platform]; !ok {
				return nil, &ValidationError{
					Field:  field + "." + platform,
					Reason: "is required",
				}
			}
		}
	}
	hashes := make(map[string]string, len(raw))
	for _, platform := range slices.Sorted(maps.Keys(raw)) {
		if !slices.Contains(supported, platform) {
			return nil, &ValidationError{
				Field:  field,
				Value:  platform,
				Reason: "is not a supported platform",
			}
		}
		digest := raw[platform]
		if !sha256HexPattern.MatchString(digest) {
			return nil, &ValidationError{
				Field:  field + "." + platform,
				Value:  digest,
				Reason: "is not a valid lowercase sha256 hex digest",
			}
		}
		hashes[platform] = digest
	}
	return hashes, nil
}
