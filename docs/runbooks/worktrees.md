# Worktrees with a bare clone

Runbook for running several agents at the same time on `danpamine/plinth`,
each in its own git worktree backed by one bare clone, with no extra full
clone.

## Layout

Keep the bare repository and its worktrees side by side in one directory:

```text
plinth-workspace/
  plinth.git/          bare clone (shared objects, refs and config)
  plinth-355/          worktree for agent working on issue #355
  plinth-360/          worktree for agent working on issue #360
```

Each worktree has its own working tree, index and `HEAD`, while sharing the
object database, remote-tracking refs and repository config stored under
`plinth.git/`.

## Set up from a bare clone

1. Create the workspace directory and clone the repository bare:

   ```bash
   mkdir -p plinth-workspace
   cd plinth-workspace
   git clone --bare git@github.com:danpamine/plinth.git plinth.git
   ```

2. Configure the fetch refspec so `git fetch origin` creates `origin/main`,
   and fetch once:

   ```bash
   git -C plinth.git config remote.origin.fetch \
     '+refs/heads/*:refs/remotes/origin/*'
   git -C plinth.git fetch origin
   ```

   `make install` also sets `remote.origin.fetch` to this value when
   `origin` exists and has no fetch refspec configured.

3. Enable the repository hooks once per bare repository:

   ```bash
   git -C plinth.git config core.hooksPath hooks
   ```

   `make install` runs this too. Because `plinth.git/config` is shared,
   setting it once covers every worktree.

4. Create the first agent worktree on a new branch from `origin/main`:

   ```bash
   git -C plinth.git worktree add --no-track \
     -b 355-bare-worktrees ../plinth-355 origin/main
   ```

5. Enter the worktree and run `make install` to install the pinned tools
   (and confirm hooks and the fetch refspec are set):

   ```bash
   cd plinth-355
   make install
   ```

## Daily workflow

- Give each agent its own worktree created with:

  ```bash
  git -C plinth.git fetch origin
  git -C plinth.git worktree add --no-track \
    -b <issue>-<slug> ../plinth-<issue> origin/main
  ```

- Do not switch branches inside a worktree that another agent is using.

- When an agent proposes changes to protected files, they stay uncommitted
  in that branch's worktree (ER-007). The owner reviews and commits them
  signed inside that same worktree.

- After the pull request is merged, remove the worktree and delete the
  merged local branch if it is no longer needed:

  ```bash
  git -C plinth.git worktree remove ../plinth-<issue>
  git -C plinth.git branch -d <issue>-<slug>
  ```

## Known pitfalls

- **No fetch refspec after `git clone --bare`.** A bare clone omits
  `remote.origin.fetch`, so `git fetch origin` never creates `origin/main`.
  Branch creation from `origin/main` fails, and the `guard` step fails
  reporting that `origin/main` is missing. Set `remote.origin.fetch` or
  run `make install` in a worktree, then run `git fetch origin`.
- **Shared hooks path.** Keep `core.hooksPath` as the relative value
  `hooks`. Never point it at an absolute path inside one worktree, or
  other worktrees would run the wrong worktree's hooks and scripts.
- **Branch switching collisions.** Switching branches in a shared worktree
  disrupts the agent working there. Git also refuses to check out the same
  branch in two worktrees at once.
- **Uncommitted protected files.** Protected files proposed by an agent
  exist only in the working tree of that agent's worktree. Commit them
  signed from inside that worktree before pushing.
- **Tracking `main`.** Always pass `--no-track` when branching from
  `origin/main` so a plain `git push` cannot target `main`.
- **Agent tool sandboxes.** A tool sandbox may restrict writes outside the
  worktree folder (for example into the sibling `plinth.git/` directory).
  Verify branching, committing and pushing in each agent tool before
  relying on it unattended.
