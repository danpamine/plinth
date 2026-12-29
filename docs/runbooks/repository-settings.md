# Repository settings

Runbook for the settings that protect `main` and the rest of the
`danpamine/plinth` repository (R-032 in `docs/SPEC.md`). Use it to audit
them and to rebuild them. Changing a setting needs the admin permission of
the owner.

The expected values are the live values read on 2026-12-26.

## Before you start

Use the GitHub CLI (`gh`), authenticated with an account that has admin
access: GitHub hides some of these fields from other accounts. Run the
commands from the root of the repository, in `bash` or `zsh`. Comparing the
ruleset also needs `jq`.

```bash
repo=danpamine/plinth
id=$(gh api "repos/$repo/rulesets" \
  --jq '.[] | select(.name == "main") | .id')
```

## Ruleset of `main`

The ruleset is a branch ruleset named `main`.

### Active on the default branch, with no bypass

```bash
gh api "repos/$repo/rulesets/$id" \
  --jq '[.enforcement, .conditions.ref_name.include, .bypass_actors]'
```

Expected: `["active",["~DEFAULT_BRANCH"],[]]`

### Deletions are restricted

```bash
gh api "repos/$repo/rulesets/$id" \
  --jq 'any(.rules[]; .type == "deletion")'
```

Expected: `true`

### Force pushes are blocked

```bash
gh api "repos/$repo/rulesets/$id" \
  --jq 'any(.rules[]; .type == "non_fast_forward")'
```

Expected: `true`

### A pull request is required

```bash
gh api "repos/$repo/rulesets/$id" \
  --jq 'any(.rules[]; .type == "pull_request")'
```

Expected: `true`

The number of required approvals is 0.

### Merge commits only

```bash
gh api "repos/$repo/rulesets/$id" \
  --jq '.rules[] | select(.type == "pull_request")
    | .parameters.allowed_merge_methods'
```

Expected: `["merge"]`

### Required status checks

```bash
gh api "repos/$repo/rulesets/$id" \
  --jq '.rules[] | select(.type == "required_status_checks")
    | .parameters | [.strict_required_status_checks_policy,
    [.required_status_checks[].context]]'
```

Expected: `[false,["ci-linux","commit messages","guard"]]`

The first value means that a branch does not have to be up to date with
`main` before it merges. The owner turned that requirement off on purpose:
when several developers work, each merge would block every other open pull
request, and agents never rebase or merge.

Each check can also be verified on its own:

```bash
gh api "repos/$repo/rulesets/$id" \
  --jq '.rules[] | select(.type == "required_status_checks")
    | any(.parameters.required_status_checks[];
      .context == "ci-linux" and .integration_id == 15368)'
```

Expected: `true`

```bash
gh api "repos/$repo/rulesets/$id" \
  --jq '.rules[] | select(.type == "required_status_checks")
    | any(.parameters.required_status_checks[];
      .context == "commit messages" and .integration_id == 15368)'
```

Expected: `true`

```bash
gh api "repos/$repo/rulesets/$id" \
  --jq '.rules[] | select(.type == "required_status_checks")
    | any(.parameters.required_status_checks[];
      .context == "guard" and .integration_id == 15368)'
```

Expected: `true`

The checks `ci-linux` and `commit messages` are jobs in
`.github/workflows/ci.yml`. The check `guard` is a job in
`.github/workflows/guard.yml`, which runs on `pull_request_target` for pull
requests and on `push` to `main`. A `pull_request_target` workflow executes
the version of its file on the base branch, so a pull request cannot edit
the guard workflow to skip or bypass the check. It runs no code from the
pull request: it only reads Git objects of the pull request head with the
guard script of the base commit.

A pull request that renames a job in either workflow must change the
required checks of the ruleset in the same pull request: it updates
`protect-main.ruleset.json` and this section, and the owner changes the live
ruleset. A required check that no job reports blocks every merge.

## The ruleset file

`protect-main.ruleset.json`, next to this runbook, is the live ruleset
exported with `gh api`, without its ids and its read-only fields. The
`integration_id` of each check stays: it is the app that must report the
check.

Compare the file with the live ruleset:

```bash
diff \
  <(gh api "repos/$repo/rulesets/$id" \
    | jq -S 'del(.id, .node_id, .source, .source_type, .created_at,
        .updated_at, ._links, .current_user_can_bypass)') \
  <(jq -S . docs/runbooks/protect-main.ruleset.json)
```

Expected: no output and exit status 0.

To rebuild a ruleset that no longer exists, the owner creates it from the
file:

```bash
gh api -X POST "repos/$repo/rulesets" \
  --input docs/runbooks/protect-main.ruleset.json
```

## Actions event policy

GitHub blocks `pull_request_target` on public repositories by default. The
repository therefore has an Actions event policy that allows exactly `push`,
`pull_request` and `pull_request_target`. Without it the guard workflow fails
at startup and the required check `guard` never appears (seen on 2026-12-28).

The owner sets it in Settings, Actions, Policies, under "Restrict events".
These values were read on 2026-12-28.

```bash
gh api "repos/$repo/actions/policies" \
  --jq '[.policies[] | select(.enforcement == "active")] | length'
```

Expected: `1`

```bash
policy=$(gh api "repos/$repo/actions/policies" --jq '.policies[0].id')
gh api "repos/$repo/actions/policies/$policy" \
  --jq '[.enforcement, .conditions.workflow_path.include,
    (.rules[] | select(.type == "restrict_action_events")
    | .parameters.allowed_events)]'
```

Expected:
`["active",["~ALL"],["pull_request","pull_request_target","push"]]`

## Repository

### Secret scanning

```bash
gh api "repos/$repo" \
  --jq '.security_and_analysis.secret_scanning.status'
```

Expected: `enabled`

### Push protection

```bash
gh api "repos/$repo" \
  --jq '.security_and_analysis.secret_scanning_push_protection.status'
```

Expected: `enabled`

### Dependabot security updates

```bash
gh api "repos/$repo" \
  --jq '.security_and_analysis.dependabot_security_updates.status'
```

Expected: `disabled`

### Private vulnerability reporting

`SECURITY.md` sends reporters to this form.

```bash
gh api "repos/$repo/private-vulnerability-reporting" --jq '.enabled'
```

Expected: `true`

### Wiki

```bash
gh api "repos/$repo" --jq '.has_wiki'
```

Expected: `true`

### Default branch

```bash
gh api "repos/$repo" --jq '.default_branch'
```

Expected: `main`

## No code of conduct

The repository has no `CODE_OF_CONDUCT.md` on purpose. A code of conduct
needs a report channel, a report channel needs a contact address, and the
owner will not publish one. The community profile therefore stays below
100%.

```bash
gh api "repos/$repo/community/profile" \
  --jq '[.files.code_of_conduct == null, .health_percentage < 100]'
```

Expected: `[true,true]`

GitHub's profile also reports no issue template, although the repository has
three issue forms under `.github/ISSUE_TEMPLATE/`. The code of conduct is the
only community file that is missing.
