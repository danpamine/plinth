package adapters

import (
	"bufio"
	"errors"
	"fmt"
	"io"
	"os"
	"path/filepath"
	"strings"

	"plinth/internal/app"
)

const maxSignerKeyBytes = 16 * 1024

func ReadSignerKey(path string) (string, error) {
	return readSignerKeyWith(func(name string) (io.ReadCloser, error) {
		return openSignerKey(filepath.Abs, name)
	}, path)
}

func openSignerKey(absFn func(string) (string, error), name string) (io.ReadCloser, error) {
	abs, err := absFn(name)
	if err != nil {
		return nil, fmt.Errorf("resolve signer key %q: %w", name, err)
	}
	file, err := os.OpenInRoot(filepath.Dir(abs), filepath.Base(abs))
	if err != nil {
		return nil, fmt.Errorf("open signer key %q: %w", name, err)
	}
	return file, nil
}

func readSignerKeyWith(open func(string) (io.ReadCloser, error), path string) (string, error) {
	file, err := open(path)
	if err != nil {
		return "", fmt.Errorf("open signer key %q: %w", path, err)
	}
	line, readErr := readSinglePublicKeyLine(file)
	closeErr := file.Close()
	if readErr != nil {
		return "", readErr
	}
	if closeErr != nil {
		return "", fmt.Errorf("close signer key %q: %w", path, closeErr)
	}
	return parsePublicKeyLine(line)
}

func readSinglePublicKeyLine(r io.Reader) (string, error) {
	reader := bufio.NewReaderSize(r, maxSignerKeyBytes)
	raw, err := reader.ReadSlice('\n')
	if errors.Is(err, bufio.ErrBufferFull) {
		return "", &app.ValidationError{Field: "signer-key", Reason: "exceeds maximum public key size"}
	}
	if err != nil && !errors.Is(err, io.EOF) {
		return "", fmt.Errorf("read signer key: %w", err)
	}
	if err == nil {
		peeked, peekErr := reader.Peek(1)
		if peekErr == nil && len(peeked) > 0 {
			return "", &app.ValidationError{Field: "signer-key", Reason: "must contain a single line public key"}
		}
		if peekErr != nil && !errors.Is(peekErr, io.EOF) {
			return "", fmt.Errorf("read signer key: %w", peekErr)
		}
	}
	line := strings.TrimSuffix(string(raw), "\n")
	line = strings.TrimSuffix(line, "\r")
	return line, nil
}

func parsePublicKeyLine(line string) (string, error) {
	if strings.TrimSpace(line) == "" {
		return "", &app.ValidationError{Field: "signer-key", Reason: "public key file is empty"}
	}
	if strings.Contains(line, "PRIVATE KEY") || strings.Contains(line, "-----BEGIN") {
		return "", &app.ValidationError{Field: "signer-key", Reason: "expected an SSH public key, not a private key"}
	}
	fields := strings.Fields(line)
	if len(fields) < 3 {
		return "", &app.ValidationError{Field: "signer-key", Reason: "public key needs type, data and comment"}
	}
	keyType, keyData, principal := fields[0], fields[1], fields[2]
	if !isSupportedPublicKeyType(keyType) {
		return "", &app.ValidationError{Field: "signer-key", Value: keyType, Reason: "is not a supported public key type"}
	}
	return principal + " " + keyType + " " + keyData, nil
}

func isSupportedPublicKeyType(keyType string) bool {
	switch keyType {
	case "ssh-ed25519", "ssh-rsa", "sk-ssh-ed25519@openssh.com", "sk-ecdsa-sha2-nistp256@openssh.com":
		return true
	default:
		return strings.HasPrefix(keyType, "ecdsa-sha2-")
	}
}
