package app

import (
	"fmt"

	"plinth/internal/domain"
)

type (
	FileClass       = domain.FileClass
	PackSpec        = domain.PackSpec
	Pack            = domain.Pack
	ValidationError = domain.ValidationError
)

const (
	ClassProtected = domain.ClassProtected
	ClassManaged   = domain.ClassManaged
	ClassOwned     = domain.ClassOwned
)

func NewPack(spec PackSpec) (Pack, error) {
	pack, err := domain.NewPack(spec)
	if err != nil {
		return Pack{}, fmt.Errorf("build pack: %w", err)
	}
	return pack, nil
}
