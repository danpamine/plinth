package testkit_test

import (
	"os"
	"path/filepath"
	"testing"

	"github.com/danpamine/plinth/internal/testkit"
)

func TestWriteFileCreatesTheParentFolders(t *testing.T) {
	root := t.TempDir()
	if err := testkit.WriteFile(root, "a/b.txt", "content"); err != nil {
		t.Fatal(err)
	}
	got, err := os.ReadFile(filepath.Join(root, "a", "b.txt"))
	if err != nil || string(got) != "content" {
		t.Fatalf("read %q, %v", got, err)
	}
}

func TestWriteFileFailsWhenAParentIsAFile(t *testing.T) {
	root := t.TempDir()
	if err := testkit.WriteFile(root, "a", "content"); err != nil {
		t.Fatal(err)
	}
	if err := testkit.WriteFile(root, "a/b.txt", "content"); err == nil {
		t.Fatal("want an error")
	}
}
