package app

import (
	"fmt"

	"plinth/internal/domain"
)

type (
	LockPack = domain.LockPack
	LockFile = domain.LockFile
	Lock     = domain.Lock
	LockSpec = domain.LockSpec
	Plan     = domain.Plan
)

func BuildLock(spec LockSpec, plan Plan) (Lock, error) {
	lock, err := domain.BuildLock(spec, plan)
	if err != nil {
		return Lock{}, fmt.Errorf("build lock: %w", err)
	}
	return lock, nil
}

func NewLock(lock Lock) (Lock, error) {
	validated, err := domain.NewLock(lock)
	if err != nil {
		return Lock{}, fmt.Errorf("validate lock: %w", err)
	}
	return validated, nil
}
