package app_test

import (
	"testing"

	"plinth/internal/app"
)

func TestNewPackDelegatesToDomain(t *testing.T) {
	pack, err := app.NewPack(app.PackSpec{
		ID:           "core",
		Kind:         "core",
		DefaultClass: "managed",
	})
	if err != nil {
		t.Fatalf("NewPack() unexpected error: %v", err)
	}
	if pack.ID != "core" || pack.DefaultClass != app.ClassManaged {
		t.Fatalf("unexpected pack: %+v", pack)
	}
}
