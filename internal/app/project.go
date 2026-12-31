package app

import (
	"fmt"

	"plinth/internal/domain"
)

const CorePackID = domain.CorePackID

func ValidateProjectName(name string) error {
	if err := domain.ValidateProjectName(name); err != nil {
		return fmt.Errorf("validate project name: %w", err)
	}
	return nil
}

func ValidateOwnerLogin(login string) error {
	if err := domain.ValidateOwnerLogin(login); err != nil {
		return fmt.Errorf("validate owner login: %w", err)
	}
	return nil
}

func BuildPlaceholders(projectName, signer string) map[string]any {
	return domain.BuildPlaceholders(projectName, signer)
}

func AppendFileOp(plan Plan, extra FileOp) (Plan, error) {
	updated, err := domain.AppendFileOp(plan, extra)
	if err != nil {
		return Plan{}, fmt.Errorf("append file %q: %w", extra.Path, err)
	}
	return updated, nil
}
