package testkit_test

import (
	"io/fs"
	"os"
	"testing"

	"plinth/internal/testkit"
)

func TestWriteFileCreatesTheParentFolders(t *testing.T) {
	root := t.TempDir()
	if err := testkit.WriteFile(root, "a/b.txt", "content"); err != nil {
		t.Fatal(err)
	}
	got, err := fs.ReadFile(os.DirFS(root), "a/b.txt")
	if err != nil || string(got) != "content" {
		t.Fatalf("read %q, %v", got, err)
	}
}

func TestWriteFileFailsWhenTheTargetIsAFolder(t *testing.T) {
	root := t.TempDir()
	if err := testkit.WriteFile(root, "a/b.txt", "content"); err != nil {
		t.Fatal(err)
	}
	if err := testkit.WriteFile(root, "a", "content"); err == nil {
		t.Fatal("want an error")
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
