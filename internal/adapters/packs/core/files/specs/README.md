# Feature specs

This directory holds one folder per feature (`specs/NNN-name/`) and serves as
the index of every feature specification in the repository.

## Layout

- `specs/_template/` is the template to copy when starting a new feature.
- `specs/NNN-name/spec.md` is the feature specification. Every `spec.md` is a
  protected file and changes only in a signed commit approved by the owner.
- `specs/NNN-name/tasks.md` tracks the implementation tasks for the feature.
- `specs/NNN-name/contracts/` holds the feature contracts.

## Contracts rule

Every feature folder has a `contracts/` folder with at least one file. This
repository prescribes no contract format: each feature chooses the format it
needs in its own specification.

Do not place a shared `contracts/` directory at the repository root.

## Creating a feature

1. Copy `specs/_template/` to `specs/NNN-name/`.
2. Replace `specs/_template/contracts/.gitkeep` with at least one contract
   file in the format chosen by the feature specification.
3. Add the new folder name to the Features section below.
4. Run the `specs-structure` pipeline step to verify the layout.

## Features

No feature specifications yet.
