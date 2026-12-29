# Security policy

## Reporting a vulnerability

Do not open a public issue for a security problem.

Use the private advisory form of this repository: open the **Security** tab and
choose **Report a vulnerability**, or go straight to the
[report form](https://github.com/danpamine/plinth/security/advisories/new).
Include what you found, how to reproduce it and what it could allow.

Examples of what to report:

- a way to change a protected file without a signature that the `guard` step
  accepts;
- plinth writing outside the directory of the project that it generates;
- generated files or pipeline steps that run code nobody reviewed or verified.

## What happens next

The maintainer reads the report, confirms or rejects it and keeps you
informed. Fixes go through the normal pull request flow.

## Supported versions

Only the latest release and the `main` branch receive fixes.

## Secrets

If you find a real secret in the repository or its history, report it
privately as above. Never test with someone else's credentials.
tampered
