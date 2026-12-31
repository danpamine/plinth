package app

import "plinth/internal/domain"

type (
	PackInput         = domain.PackInput
	FileOp            = domain.FileOp
	OpKind            = domain.OpKind
	PathConflictError = domain.PathConflictError
)

const (
	OpWriteFile    = domain.OpWriteFile
	OpCreateDir    = domain.OpCreateDir
	ModeFile       = domain.ModeFile
	ModeExecutable = domain.ModeExecutable
	ModeDir        = domain.ModeDir
)

type PackSource interface {
	List() ([]string, error)
	Load(id string) (PackInput, error)
}

type FileSystem interface {
	IsEmpty(path string) (bool, error)
	Apply(target string, plan Plan) error
}
