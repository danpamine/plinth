package app

import "plinth/internal/domain"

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
	return domain.NewPack(spec)
}
