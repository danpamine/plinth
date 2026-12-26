package domain_test

import (
	"testing"

	"github.com/danpamine/plinth/internal/domain"
)

func TestProgramName(t *testing.T) {
	if got := domain.ProgramName(); got != "plinth" {
		t.Fatalf("ProgramName() = %q", got)
	}
}
