package main

import "testing"

func TestMainReturns(t *testing.T) {
	if panicked := didPanic(main); panicked {
		t.Fatal("main panicked")
	}
}

func didPanic(run func()) (panicked bool) {
	defer func() { panicked = recover() != nil }()
	run()
	return false
}
