package app_test

import (
	"testing"

	"github.com/danpamine/plinth/internal/app"
)

func TestProgramName(t *testing.T) {
	if got := app.ProgramName(); got != "plinth" {
		t.Fatalf("ProgramName() = %q", got)
	}
}
