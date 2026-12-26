package adapters_test

import (
	"testing"

	"plinth/internal/adapters"
)

func TestRunReturnsTheProgramName(t *testing.T) {
	if got := adapters.Run(); got != "plinth" {
		t.Fatalf("Run() = %q", got)
	}
}
