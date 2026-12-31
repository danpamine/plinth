package domain

import (
	"cmp"
	"regexp"
	"slices"
	"strings"
)

const (
	CorePackID     = "core"
	CodeOwnersPath = ".github/CODEOWNERS"
)

var ownerLoginPattern = regexp.MustCompile(`^[A-Za-z0-9][A-Za-z0-9-]{0,38}$`)

func ValidateProjectName(name string) error {
	if strings.TrimSpace(name) == "" {
		return &ValidationError{Field: "name", Reason: "is required"}
	}
	if name == "." || name == ".." || strings.ContainsRune(name, '/') || strings.ContainsRune(name, 0) {
		return &ValidationError{Field: "name", Value: name, Reason: "must be a single directory name"}
	}
	return nil
}

func DeriveRootPackage(name string) (string, bool) {
	var out strings.Builder
	for _, r := range strings.ToLower(name) {
		if (r >= 'a' && r <= 'z') || (r >= '0' && r <= '9') {
			out.WriteRune(r)
		}
	}
	result := out.String()
	if result == "" || (result[0] >= '0' && result[0] <= '9') {
		return "", false
	}
	return result, true
}

func BuildPlaceholders(projectName, signer string) map[string]any {
	values := map[string]any{
		"project_name": projectName,
		"signer":       signer,
	}
	if rootPkg, ok := DeriveRootPackage(projectName); ok {
		values["root_package"] = rootPkg
	}
	return values
}

func ValidateOwnerLogin(login string) error {
	if !ownerLoginPattern.MatchString(login) {
		return &ValidationError{Field: "owner", Value: login, Reason: "is not a valid GitHub login"}
	}
	return nil
}

func FormatCodeOwners(plan Plan, owner string) FileOp {
	protected := []string{CodeOwnersPath}
	for _, op := range plan.Ops {
		if op.Kind == OpWriteFile && op.Class == ClassProtected {
			protected = append(protected, op.Path)
		}
	}
	slices.Sort(protected)
	var content strings.Builder
	for _, path := range protected {
		content.WriteByte('/')
		content.WriteString(path)
		content.WriteString(" @")
		content.WriteString(owner)
		content.WriteByte('\n')
	}
	return FileOp{
		Kind:    OpWriteFile,
		Path:    CodeOwnersPath,
		Class:   ClassProtected,
		Mode:    ModeFile,
		Content: []byte(content.String()),
		PackID:  CorePackID,
	}
}

func BuildCodeOwners(plan Plan, owner string) (FileOp, error) {
	if err := ValidateOwnerLogin(owner); err != nil {
		return FileOp{}, err
	}
	return FormatCodeOwners(plan, owner), nil
}

func AppendFileOp(plan Plan, extra FileOp) (Plan, error) {
	entries := make(map[string]string, len(plan.Ops)+1)
	parentDirs := make(map[string]string)
	for _, op := range plan.Ops {
		if err := recordPath(op.Path, op.PackID, entries, parentDirs); err != nil {
			return Plan{}, err
		}
	}
	if err := recordPath(extra.Path, extra.PackID, entries, parentDirs); err != nil {
		return Plan{}, err
	}
	ops := make([]FileOp, len(plan.Ops)+1)
	copy(ops, plan.Ops)
	ops[len(plan.Ops)] = extra
	slices.SortFunc(ops, func(a, b FileOp) int {
		return cmp.Compare(a.Path, b.Path)
	})
	return Plan{Ops: ops}, nil
}
