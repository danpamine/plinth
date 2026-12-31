package app

import (
	"fmt"

	"plinth/internal/domain"
)

type (
	UnknownPlaceholderError = domain.UnknownPlaceholderError
	PrintfDisabledError     = domain.PrintfDisabledError
)

func RenderContent(name string, content []byte, values map[string]any) ([]byte, error) {
	rendered, err := domain.RenderContent(name, content, values)
	if err != nil {
		return nil, fmt.Errorf("render content: %w", err)
	}
	return rendered, nil
}

func RenderFilePath(path string, values map[string]any) (string, error) {
	rendered, err := domain.RenderFilePath(path, values)
	if err != nil {
		return "", fmt.Errorf("render file path: %w", err)
	}
	return rendered, nil
}

func RenderDirPath(path string, values map[string]any) (string, error) {
	rendered, err := domain.RenderDirPath(path, values)
	if err != nil {
		return "", fmt.Errorf("render dir path: %w", err)
	}
	return rendered, nil
}

func RenderPlan(plan Plan, values map[string]any) (Plan, error) {
	rendered, err := domain.RenderPlan(plan, values)
	if err != nil {
		return Plan{}, fmt.Errorf("render plan: %w", err)
	}
	return rendered, nil
}
