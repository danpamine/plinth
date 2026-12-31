package app

import (
	"fmt"
	"slices"
	"strings"

	"plinth/internal/domain"
)

const (
	corePackID = "core"
	kindCore   = "core"
	kindAPI    = "api"
	kindWeb    = "web"
)

type NewOptions struct {
	Name         string
	API          string
	Web          string
	Owner        string
	Placeholders map[string]any
}

type TargetNotEmptyError struct {
	Target string
}

func (e *TargetNotEmptyError) Error() string {
	return fmt.Sprintf("target %q is not empty", e.Target)
}

type UnknownPackError struct {
	Kind      string
	Name      string
	Available []string
}

func (e *UnknownPackError) Error() string {
	if len(e.Available) == 0 {
		return fmt.Sprintf("unknown %s pack %q; available packs: none", e.Kind, e.Name)
	}
	return fmt.Sprintf("unknown %s pack %q; available packs: %s", e.Kind, e.Name, strings.Join(e.Available, ", "))
}

type PackIDError struct {
	Want string
	Got  string
}

func (e *PackIDError) Error() string {
	return fmt.Sprintf("loaded pack has id %q, want %q", e.Got, e.Want)
}

type MissingRequirementError struct {
	Pack     string
	Requires string
}

func (e *MissingRequirementError) Error() string {
	return fmt.Sprintf("pack %q requires %q, which is not selected", e.Pack, e.Requires)
}

type PackKindError struct {
	Name string
	Want string
	Got  string
}

func (e *PackKindError) Error() string {
	return fmt.Sprintf("pack %q has kind %q, want %q", e.Name, e.Got, e.Want)
}

type packRequest struct {
	kind string
	id   string
}

func New(packs PackSource, fileSystem FileSystem, opts NewOptions) (Plan, error) {
	if err := domain.ValidateProjectName(opts.Name); err != nil {
		return Plan{}, fmt.Errorf("validate project name: %w", err)
	}
	if opts.Owner != "" {
		if err := domain.ValidateOwnerLogin(opts.Owner); err != nil {
			return Plan{}, fmt.Errorf("validate owner login: %w", err)
		}
	}
	empty, err := fileSystem.IsEmpty(opts.Name)
	if err != nil {
		return Plan{}, fmt.Errorf("check target %q: %w", opts.Name, err)
	}
	if !empty {
		return Plan{}, &TargetNotEmptyError{Target: opts.Name}
	}
	available, err := packs.List()
	if err != nil {
		return Plan{}, fmt.Errorf("list packs: %w", err)
	}
	sortedAvailable := slices.Clone(available)
	slices.Sort(sortedAvailable)
	requests := requestedPacks(opts)
	inputs := make([]PackInput, 0, len(requests))
	for _, req := range requests {
		input, loadErr := loadRequestedPack(packs, req, sortedAvailable)
		if loadErr != nil {
			return Plan{}, loadErr
		}
		inputs = append(inputs, input)
	}
	if err := validateSelectedRequirements(inputs); err != nil {
		return Plan{}, err
	}
	plan, err := domain.BuildPlan(inputs)
	if err != nil {
		return Plan{}, fmt.Errorf("build plan: %w", err)
	}
	rendered, err := domain.RenderPlan(plan, opts.Placeholders)
	if err != nil {
		return Plan{}, fmt.Errorf("render plan: %w", err)
	}
	if opts.Owner != "" {
		rendered, err = domain.AppendFileOp(rendered, domain.FormatCodeOwners(rendered, opts.Owner))
		if err != nil {
			return Plan{}, fmt.Errorf("add codeowners: %w", err)
		}
	}
	return rendered, nil
}

func requestedPacks(opts NewOptions) []packRequest {
	requests := []packRequest{{kind: kindCore, id: corePackID}}
	if opts.API != "" {
		requests = append(requests, packRequest{kind: kindAPI, id: opts.API})
	}
	if opts.Web != "" {
		requests = append(requests, packRequest{kind: kindWeb, id: opts.Web})
	}
	return requests
}

func loadRequestedPack(packs PackSource, req packRequest, available []string) (PackInput, error) {
	if !slices.Contains(available, req.id) {
		return PackInput{}, &UnknownPackError{
			Kind:      req.kind,
			Name:      req.id,
			Available: slices.Clone(available),
		}
	}
	input, err := packs.Load(req.id)
	if err != nil {
		return PackInput{}, fmt.Errorf("load %s pack %q: %w", req.kind, req.id, err)
	}
	if input.Pack.ID != req.id {
		return PackInput{}, &PackIDError{
			Want: req.id,
			Got:  input.Pack.ID,
		}
	}
	if input.Pack.Kind != req.kind {
		return PackInput{}, &PackKindError{
			Name: req.id,
			Want: req.kind,
			Got:  input.Pack.Kind,
		}
	}
	return input, nil
}

func validateSelectedRequirements(inputs []PackInput) error {
	selected := make(map[string]bool, len(inputs))
	for _, input := range inputs {
		selected[input.Pack.ID] = true
	}
	for _, input := range inputs {
		for _, req := range input.Pack.Requires {
			if !selected[req] {
				return &MissingRequirementError{Pack: input.Pack.ID, Requires: req}
			}
		}
	}
	return nil
}
