package main

import (
	"os"

	"plinth/internal/adapters"
)

var version = "dev"

func main() {
	adapters.Main(os.Args[1:], version, os.Stdout, os.Stderr, os.Exit)
}
