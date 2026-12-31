package main

import (
	"os"
	"testing"
)

func TestMainReturns(t *testing.T) {
	origArgs := os.Args
	t.Cleanup(func() { os.Args = origArgs })
	os.Args = []string{"plinth", "--help"}
	if panicked := didPanic(main); panicked {
		t.Fatal("main panicked")
	}
}

func didPanic(run func()) (panicked bool) {
	defer func() { panicked = recover() != nil }()
	run()
	return false
}
