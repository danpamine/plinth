# plinth

A Go CLI that creates governed, spec-driven monorepos from composable packs:
Java, TypeScript, Go and Kotlin, with a DevSecOps pipeline, specs and
agent-ready governance built in.

plinth runs on Linux only (x86_64). Windows users run it inside WSL (Windows
Subsystem for Linux). Native Windows and macOS are not supported.

## Set up

Run `make install` once after cloning to configure the git hooks and install
the pinned tools. Run `make` to list the other targets.

## License

plinth is licensed under [Apache-2.0](LICENSE). The files it writes into a
generated project are covered by [OUTPUT-LICENSE.md](OUTPUT-LICENSE.md).

