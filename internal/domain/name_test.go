package domain_test

import (
	"testing"

	"plinth/internal/domain"
)

func TestProgramName(t *testing.T) {
	if got := domain.ProgramName(); got != "plinth" {
		t.Fatalf("ProgramName() = %q", got)
	}
}
