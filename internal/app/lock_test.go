package app_test

import (
	"crypto/sha256"
	"encoding/hex"
	"errors"
	"testing"

	"plinth/internal/app"
)

func TestBuildLockDelegatesToDomain(t *testing.T) {
	lock, err := app.BuildLock(app.LockSpec{
		ToolVersion:     "0.1.0",
		ManifestVersion: "0.2.0",
		Packs:           []app.LockPack{{ID: "core", Version: "0.1.0"}},
	}, app.Plan{})
	if err != nil {
		t.Fatalf("BuildLock() unexpected error: %v", err)
	}
	if lock.ToolVersion != "0.1.0" || lock.ManifestVersion != "0.2.0" {
		t.Fatalf("unexpected lock: %+v", lock)
	}
}

func TestBuildLockWrapsDomainValidationError(t *testing.T) {
	_, err := app.BuildLock(app.LockSpec{ManifestVersion: "0.1.0"}, app.Plan{})
	var got *app.ValidationError
	if !errors.As(err, &got) {
		t.Fatalf("expected *app.ValidationError, got %T: %v", err, err)
	}
	if got.Field != "tool_version" {
		t.Fatalf("Field = %q, want tool_version", got.Field)
	}
}

func TestNewLockDelegatesToDomain(t *testing.T) {
	sum := sha256.Sum256([]byte("hello\n"))
	lock, err := app.NewLock(app.Lock{
		ToolVersion:     "0.1.0",
		ManifestVersion: "0.1.0",
		Packs:           []app.LockPack{{ID: "core", Version: "0.1.0"}},
		Files: []app.LockFile{
			{Path: "README.md", Class: app.ClassOwned, SHA256: hex.EncodeToString(sum[:])},
		},
	})
	if err != nil {
		t.Fatalf("NewLock() unexpected error: %v", err)
	}
	if len(lock.Files) != 1 || lock.Files[0].Path != "README.md" {
		t.Fatalf("unexpected lock: %+v", lock)
	}
}

func TestNewLockWrapsDomainValidationError(t *testing.T) {
	_, err := app.NewLock(app.Lock{ManifestVersion: "0.1.0"})
	var got *app.ValidationError
	if !errors.As(err, &got) {
		t.Fatalf("expected *app.ValidationError, got %T: %v", err, err)
	}
	if got.Field != "tool_version" {
		t.Fatalf("Field = %q, want tool_version", got.Field)
	}
}
