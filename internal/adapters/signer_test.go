package adapters

import (
	"errors"
	"io"
	"os"
	"path/filepath"
	"strings"
	"testing"
	"testing/iotest"
)

type errAfterNewlineReader struct {
	sent bool
	err  error
}

func (r *errAfterNewlineReader) Read(p []byte) (int, error) {
	if !r.sent {
		r.sent = true
		return copy(p, "ssh-ed25519 AAA1 a\n"), nil
	}
	return 0, r.err
}

type errCloser struct {
	io.Reader
	err error
}

func (c errCloser) Close() error {
	return c.err
}

func TestReadSignerKey(t *testing.T) {
	t.Run("reads valid single-line SSH public key with trailing newline", func(t *testing.T) {
		path := filepath.Join(t.TempDir(), "owner.pub")
		raw := "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAITestKeyData owner@example.test\n"
		if err := os.WriteFile(path, []byte(raw), 0o600); err != nil {
			t.Fatal(err)
		}
		got, err := ReadSignerKey(path)
		if err != nil {
			t.Fatalf("ReadSignerKey() unexpected error: %v", err)
		}
		want := "owner@example.test ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAITestKeyData"
		if got != want {
			t.Fatalf("ReadSignerKey() = %q, want %q", got, want)
		}
	})

	t.Run("reads valid public key without trailing newline", func(t *testing.T) {
		path := filepath.Join(t.TempDir(), "owner.pub")
		raw := "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAITestKeyData principal"
		if err := os.WriteFile(path, []byte(raw), 0o600); err != nil {
			t.Fatal(err)
		}
		got, err := ReadSignerKey(path)
		if err != nil {
			t.Fatalf("ReadSignerKey() unexpected error: %v", err)
		}
		want := "principal ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAITestKeyData"
		if got != want {
			t.Fatalf("ReadSignerKey() = %q, want %q", got, want)
		}
	})

	t.Run("rejects invalid public key files without leaking contents", func(t *testing.T) {
		cases := []struct {
			name    string
			content string
		}{
			{name: "empty", content: ""},
			{name: "private key header", content: "-----BEGIN OPENSSH PRIVATE KEY-----\n"},
			{name: "private key marker", content: "not a key PRIVATE KEY secret\n"},
			{name: "multiple lines", content: "ssh-ed25519 AAA1 a\nssh-ed25519 AAA2 b\n"},
			{name: "trailing blank line", content: "ssh-ed25519 AAA1 a\n\n"},
			{name: "missing comment", content: "ssh-ed25519 AAA1\n"},
			{name: "unsupported key type", content: "ssh-dss AAA1 a\n"},
			{name: "oversized line", content: "ssh-ed25519 " + strings.Repeat("A", 20000) + " a\n"},
		}
		for _, tc := range cases {
			t.Run(tc.name, func(t *testing.T) {
				path := filepath.Join(t.TempDir(), "key")
				if err := os.WriteFile(path, []byte(tc.content), 0o600); err != nil {
					t.Fatal(err)
				}
				_, err := ReadSignerKey(path)
				if err == nil {
					t.Fatalf("expected error for %s", tc.name)
				}
				msg := err.Error()
				if strings.Contains(msg, "PRIVATE KEY") || strings.Contains(msg, "secret") {
					t.Fatalf("error leaked key material: %v", err)
				}
			})
		}
	})

	t.Run("propagates read, peek, and close errors", func(t *testing.T) {
		sentinel := errors.New("io boom")
		if _, err := readSinglePublicKeyLine(iotest.ErrReader(sentinel)); !errors.Is(err, sentinel) {
			t.Fatalf("expected wrapped sentinel from read, got %v", err)
		}
		if _, err := readSinglePublicKeyLine(&errAfterNewlineReader{err: sentinel}); !errors.Is(err, sentinel) {
			t.Fatalf("expected wrapped sentinel from peek, got %v", err)
		}
		_, err := readSignerKeyWith(func(string) (io.ReadCloser, error) {
			return errCloser{Reader: strings.NewReader("ssh-ed25519 AAA1 a\n"), err: sentinel}, nil
		}, "key.pub")
		if !errors.Is(err, sentinel) {
			t.Fatalf("expected wrapped sentinel from close, got %v", err)
		}
		if _, err := openSignerKey(func(string) (string, error) { return "", sentinel }, "key.pub"); !errors.Is(err, sentinel) {
			t.Fatalf("expected wrapped sentinel from abs, got %v", err)
		}
	})

	t.Run("rejects missing file and directory", func(t *testing.T) {
		dir := t.TempDir()
		if _, err := ReadSignerKey(filepath.Join(dir, "missing.pub")); err == nil {
			t.Fatal("expected error for missing file")
		}
		if _, err := ReadSignerKey(dir); err == nil {
			t.Fatal("expected error for directory")
		}
	})
}
