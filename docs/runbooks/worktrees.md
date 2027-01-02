# Worktrees for parallel agents

Runbook for running several agents at the same time on `danpamine/plinth`,
each in its own git worktree of the same repository. The main flow uses a
normal clone. An optional section at the end covers a bare clone layout.

## Layout

Keep the clone and its worktrees side by side in one directory:

```text
plinth-workspace/
  plinth/              normal clone (shared .git, refs and config)
  plinth-355/          worktree for agent working on issue #355
  plinth-360/          worktree for agent working on issue #360
```

Each worktree has its own working tree, index and `HEAD`, while sharing the
object database, remote-tracking refs and repository config stored in the
clone's `.git/` directory.

## Set up from a normal clone

1. Clone the repository and enable the hooks once:

   ```bash
   mkdir -p plinth-workspace
   cd plinth-workspace
   git clone git@github.com:danpamine/plinth.git plinth
   cd plinth
   git config core.hooksPath hooks
   ```

   Running `make install` inside the clone or any worktree also sets
   `core.hooksPath` to `hooks` and installs the pinned tools. Because the
   repository config is shared, setting hooks once covers every worktree.

2. Fetch `origin` and create one worktree per agent from `origin/main`:

   ```bash
   git fetch origin
   git worktree add --no-track -b <issue>-<slug> ../<dir> origin/main
   ```

   For example:

   ```bash
   git worktree add --no-track -b 355-worktrees ../plinth-355 origin/main
   ```

3. Enter the worktree and install the pinned tools if you have not already:

   ```bash
   cd ../plinth-355
   make install
   ```

## Daily workflow

- Give each agent its own worktree created from the clone with
  `git worktree add --no-track -b <issue>-<slug> ../<dir> origin/main`.

- Do not switch branches inside a worktree that another agent is using.

- When an agent proposes changes to protected files, they stay uncommitted
  in that branch's worktree (ER-007). The owner reviews and commits them
  signed inside that same worktree.

- After the pull request is merged, remove the worktree from the clone and
  delete the merged local branch if it is no longer needed:

  ```bash
  git worktree remove ../<dir>
  git branch -d <issue>-<slug>
  ```

## Known pitfalls

These apply to both normal and bare clones:

- **Branch switching collisions.** Switching branches in a shared worktree
  disrupts the agent working there. Each agent owns one worktree.

- **Same branch in two worktrees.** Git refuses to check out the same
  branch in two worktrees at once.

- **Tracking `main`.** Always pass `--no-track` when branching from
  `origin/main` so a plain `git push` cannot target `main`.

- **Shared hooks path.** Keep `core.hooksPath` as the relative value
  `hooks`. Never point it at an absolute path inside one worktree, or
  other worktrees would run the wrong worktree's hooks and scripts.

- **Uncommitted protected files.** Protected files proposed by an agent
  exist only in the working tree of that agent's worktree. Commit them
  signed from inside that worktree before pushing.

- **Agent tool sandboxes (unverified).** A tool sandbox may restrict writes
  outside the worktree folder. Because the shared `.git/` directory of the
  clone lives outside the worktree, branching, committing and pushing from
  an agent session inside a worktree are not yet verified in all tools.

## Optional: bare clone layout

If you prefer a bare clone instead of a normal clone, keep `plinth.git/`
next to its worktrees:

```bash
git clone --bare git@github.com:danpamine/plinth.git plinth.git
git -C plinth.git config remote.origin.fetch \
  '+refs/heads/*:refs/remotes/origin/*'
git -C plinth.git fetch origin
git -C plinth.git config core.hooksPath hooks
git -C plinth.git worktree add --no-track \
  -b <issue>-<slug> ../<dir> origin/main
```

After the merge, remove the worktree with
`git -C plinth.git worktree remove ../<dir>`.

**Bare clone pitfall: no fetch refspec.** A bare clone omits
`remote.origin.fetch`, so `git fetch origin` never creates `origin/main`.
Branch creation from `origin/main` fails, and the `guard` step fails
reporting that `origin/main` is missing. Set `remote.origin.fetch` as
shown above (or run `make install` in a worktree, which sets it when
`origin` exists and has no fetch refspec), then run `git fetch origin`.
