package app_test

import (
	"errors"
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

func TestNewPackWrapsDomainValidationError(t *testing.T) {
	_, err := app.NewPack(app.PackSpec{
		Kind:         "core",
		DefaultClass: "managed",
	})
	var got *app.ValidationError
	if !errors.As(err, &got) {
		t.Fatalf("expected *app.ValidationError, got %T: %v", err, err)
	}
	if got.Field != "id" {
		t.Fatalf("Field = %q, want id", got.Field)
	}
}
