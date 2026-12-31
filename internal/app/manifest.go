package app

import (
	"fmt"

	"plinth/internal/domain"
)

type (
	Manifest            = domain.Manifest
	ToolEntry           = domain.ToolEntry
	VersionLiteralError = domain.VersionLiteralError
	PackFile            = domain.PackFile
)

const PlatformLinuxX8664 = domain.PlatformLinuxX8664

func SupportedPlatforms() []string {
	return domain.SupportedPlatforms()
}

func NewManifest(manifest Manifest) (Manifest, error) {
	validated, err := domain.NewManifest(manifest)
	if err != nil {
		return Manifest{}, fmt.Errorf("validate manifest: %w", err)
	}
	return validated, nil
}

func CheckPackVersionLiterals(files []PackFile) error {
	if err := domain.CheckPackVersionLiterals(files); err != nil {
		return fmt.Errorf("check pack versions: %w", err)
	}
	return nil
}
