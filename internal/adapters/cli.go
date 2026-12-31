package adapters

import (
	"bytes"
	"context"
	"errors"
	"flag"
	"fmt"
	"io"
	"os"
	"os/signal"
	"slices"
	"strings"
	"syscall"

	"plinth/internal/app"
)

const lockFilePath = ".plinth/lock.toml"

type cliDeps struct {
	selectPacks  func(string) (*FSPackSource, error)
	loadManifest func() (app.Manifest, error)
	encodeLock   func(io.Writer, app.Lock) error
	newFS        func() *OSFileSystem
}

func defaultCLIDeps() cliDeps {
	return cliDeps{
		selectPacks:  selectPackSource,
		loadManifest: LoadEmbeddedManifest,
		encodeLock:   EncodeLock,
		newFS:        NewOSFileSystem,
	}
}

type nonEmptyFlag struct {
	value string
}

func (f *nonEmptyFlag) String() string {
	return f.value
}

func (f *nonEmptyFlag) Set(value string) error {
	if value == "" {
		return &app.ValidationError{Field: "flag", Reason: "value must not be empty"}
	}
	if strings.HasPrefix(value, "-") {
		return &app.ValidationError{Field: "flag", Value: value, Reason: "value must not start with '-'"}
	}
	f.value = value
	return nil
}

type newCommandOptions struct {
	name      string
	api       string
	web       string
	signerKey string
	owner     string
	packsDir  string
}

func Main(args []string, version string, stdout, stderr io.Writer, exit func(int)) {
	if code := Run(args, version, stdout, stderr); code != 0 {
		exit(code)
	}
}

func Run(args []string, version string, stdout, stderr io.Writer) int {
	if len(args) == 0 {
		printRootUsage(stderr)
		return 2
	}
	switch args[0] {
	case "-h", "--help":
		printRootUsage(stdout)
		return 0
	case "new":
		opts, showHelp, err := parseNewArgs(args[1:], stdout)
		if err != nil {
			writeLine(stderr, "plinth: "+err.Error())
			return 2
		}
		if showHelp {
			return 0
		}
		if err := runNewWithDeps(opts, version, defaultCLIDeps()); err != nil {
			writeLine(stderr, "plinth: "+err.Error())
			return 1
		}
		return 0
	default:
		writeLine(stderr, fmt.Sprintf("plinth: unknown command %q", args[0]))
		printRootUsage(stderr)
		return 2
	}
}

func parseNewArgs(args []string, helpOut io.Writer) (newCommandOptions, bool, error) {
	var apiFlag, webFlag, signerFlag, ownerFlag, packsDirFlag nonEmptyFlag
	flagSet := flag.NewFlagSet("new", flag.ContinueOnError)
	flagSet.SetOutput(io.Discard)
	flagSet.Var(&apiFlag, "api", "API pack name")
	flagSet.Var(&webFlag, "web", "web pack name")
	flagSet.Var(&signerFlag, "signer-key", "SSH public key file")
	flagSet.Var(&ownerFlag, "owner", "GitHub login for .github/CODEOWNERS")
	flagSet.Var(&packsDirFlag, "packs-dir", "override packs directory")
	flagSet.Usage = func() {
		printNewUsage(helpOut)
	}

	var positionals []string
	rest := args
	for len(rest) > 0 {
		if err := flagSet.Parse(rest); err != nil {
			if errors.Is(err, flag.ErrHelp) {
				return newCommandOptions{}, true, nil
			}
			return newCommandOptions{}, false, fmt.Errorf("parse flags: %w", err)
		}
		remaining := flagSet.Args()
		consumed := rest[:len(rest)-len(remaining)]
		if slices.Contains(consumed, "--") {
			positionals = append(positionals, remaining...)
			break
		}
		if len(remaining) == 0 {
			break
		}
		positionals = append(positionals, remaining[0])
		rest = remaining[1:]
	}

	if len(positionals) != 1 {
		return newCommandOptions{}, false, &app.ValidationError{
			Field:  "name",
			Reason: "expected exactly one project name",
		}
	}
	return newCommandOptions{
		name:      positionals[0],
		api:       apiFlag.value,
		web:       webFlag.value,
		signerKey: signerFlag.value,
		owner:     ownerFlag.value,
		packsDir:  packsDirFlag.value,
	}, false, nil
}

func runNewWithDeps(opts newCommandOptions, version string, deps cliDeps) error {
	if err := app.ValidateProjectName(opts.name); err != nil {
		return fmt.Errorf("new: %w", err)
	}
	if opts.owner != "" {
		if err := app.ValidateOwnerLogin(opts.owner); err != nil {
			return fmt.Errorf("new: %w", err)
		}
	}
	signer := ""
	if opts.signerKey != "" {
		parsed, err := ReadSignerKey(opts.signerKey)
		if err != nil {
			return err
		}
		signer = parsed
	}
	packSource, err := deps.selectPacks(opts.packsDir)
	if err != nil {
		return err
	}
	manifest, err := deps.loadManifest()
	if err != nil {
		return err
	}
	fileSystem := deps.newFS()
	plan, err := app.New(packSource, fileSystem, app.NewOptions{
		Name:         opts.name,
		API:          opts.api,
		Web:          opts.web,
		Owner:        opts.owner,
		Placeholders: app.BuildPlaceholders(opts.name, signer),
	})
	if err != nil {
		return fmt.Errorf("new: %w", err)
	}
	finalPlan, err := attachLockFile(plan, opts, version, manifest.Version, deps.encodeLock)
	if err != nil {
		return err
	}
	ctx, stop := signal.NotifyContext(context.Background(), os.Interrupt, syscall.SIGTERM)
	defer stop()
	if err := fileSystem.ApplyContext(ctx, opts.name, finalPlan); err != nil {
		return err
	}
	return nil
}

func selectPackSource(packsDir string) (*FSPackSource, error) {
	if packsDir != "" {
		return NewFSPackSource(os.DirFS(packsDir)), nil
	}
	return NewEmbeddedPackSource()
}

func attachLockFile(plan app.Plan, opts newCommandOptions, version, manifestVersion string, encode func(io.Writer, app.Lock) error) (app.Plan, error) {
	packs := []app.LockPack{{ID: app.CorePackID, Version: version}}
	if opts.api != "" {
		packs = append(packs, app.LockPack{ID: opts.api, Version: version})
	}
	if opts.web != "" {
		packs = append(packs, app.LockPack{ID: opts.web, Version: version})
	}
	lock, err := app.BuildLock(app.LockSpec{
		ToolVersion:     version,
		ManifestVersion: manifestVersion,
		Packs:           packs,
	}, plan)
	if err != nil {
		return app.Plan{}, fmt.Errorf("build lock: %w", err)
	}
	var buf bytes.Buffer
	if err := encode(&buf, lock); err != nil {
		return app.Plan{}, err
	}
	updated, err := app.AppendFileOp(plan, app.FileOp{
		Kind:    app.OpWriteFile,
		Path:    lockFilePath,
		Class:   app.ClassManaged,
		Mode:    app.ModeFile,
		Content: buf.Bytes(),
		PackID:  app.CorePackID,
	})
	if err != nil {
		return app.Plan{}, fmt.Errorf("attach lock file: %w", err)
	}
	return updated, nil
}

func printRootUsage(out io.Writer) {
	writeLine(out, "usage: plinth <command> [options]")
	writeLine(out, "commands:")
	writeLine(out, "  new    create a new governed monorepo")
}

func printNewUsage(out io.Writer) {
	writeLine(out, "usage: plinth new <name> [--api <pack>] [--web <pack>] [--signer-key <file>] [--owner <login>] [--packs-dir <dir>]")
	writeLine(out, "options:")
	writeLine(out, "  --api <pack>          select an api pack by name")
	writeLine(out, "  --web <pack>          select a web pack by name")
	writeLine(out, "  --signer-key <file>   read SSH public key for signer placeholder")
	writeLine(out, "  --owner <login>       write .github/CODEOWNERS for protected files")
	writeLine(out, "  --packs-dir <dir>     override embedded packs directory")
}

func writeLine(out io.Writer, line string) {
	if written, err := fmt.Fprintln(out, line); err != nil || written == 0 {
		return
	}
}
