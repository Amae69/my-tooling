# DA Tooling

The `da` directory contains a sourced helper that bootstraps AWS SSO profiles and
(optional) Kubernetes access for local development. Everything is written in
bash so the flow works uniformly in both bash and zsh shells.

## Quick Start

```bash
cd da
source ./da.sh [account-hint] [flags]
source ./da.sh account-env -s      # trigger temporary privileges
eval "$(./da.sh account-env)"        # execute and persist AWS_PROFILE
```

- Sourcing (not executing) ensures the computed `AWS_PROFILE` is exported into
  your current shell.
- If you omit the account hint the script drops into an interactive menu.
- Set `DEBUG=true` in `da/.env` to see additional diagnostics.
- When installed via `scripts/setup.sh`, the helper is mirrored to
  `~/.config/zsh/include/da` and the shell function `da` is registered. Place
  your `.env` file alongside `da.sh` in that directory so configuration is
  discovered automatically.

## Flags

| Flag | Description |
| ---- | ----------- |
| `--skip-k8s`, `-skip-k8s` | Skip Kubernetes context discovery/configuration |
| `-p/--portal <value>` | Override SSO region; the short value `cn` switches to the China partition |
| `-n/--namespace <value>` | Switch kubectl namespace after context configuration |
| `-r/--role <value>` | Prefer matching SSO role (fuzzy match with interactive fallback) |
| `-s[=NAME], --step-function[=NAME]` | Trigger the temporary-privileges Step Function (requires an account hint; optional execution name) |
| `-h, --help` | Show usage information |

## Configuration

1. Copy `da/.env.example` (if present) or create `da/.env` (or
   `~/.config/zsh/include/da/.env` when using the mirrored setup)
2. Provide `USER_ID`, `SSO_START_URL`, `SSO_REGION`
3. Optional overrides
   - `DEBUG=true` to see verbose output
   - `DEFAULT_ROLE` to prefer a specific SSO role
   - `DEFAULT_NAMESPACE` to switch kubectl to a namespace automatically
   - `SSO_START_URL_CN` to use a dedicated SSO portal when selecting `-p cn`
   Defaults supplied here take precedence over CLI hints when present.

The loader also respects `~/.da/config` so you can keep per-user defaults
outside the repository. Command-line `-p/--portal` takes final precedence. When
targeting the China partition (`-p cn`), remember to set your tenant-specific
`SSO_START_URL_CN` in `.env`.

Each SSO profile written to `~/.aws/config` is named `<role>-<accountId>` so the
same role appearing in multiple accounts produces distinct profiles.

Role hints (`-r/--role`) apply a case-insensitive fuzzy match to the available SSO roles and, when multiple results are found, limit the interactive picker to those matches.

Namespace hints (`-n/--namespace`) automatically switch the current Kubernetes context to the requested namespace; if it cannot be accessed the namespace is reset to `default` and a warning is shown.

## Account Matching Cheat Sheet

Input handling prioritises minimal keystrokes while avoiding surprises:

1. **Exact match**: case-insensitive comparison of the whole account name
2. **Account ID**: numeric match
3. **Hyphen-aware fuzzy**: the hint is split on `-`
   - Everything before the first `-` is matched against the left side of account
     names (`plat-dev` → `PLATFORM-…`)
   - Everything after the last `-` is matched against the right side (`…-dev`)
   - If both sides match the same account it is selected automatically
   - If multiple accounts satisfy the hints an interactive menu restricted to
     those candidates appears
4. **Substring fallback**: when no hyphen is present the full name is searched

At any point you can press `Ctrl+C` to abort and rerun with a different hint.

## Module Layout

| File | Purpose |
| ---- | ------- |
| `da.sh` | Thin sourced entrypoint wiring the modules together |
| `lib/args.sh` | Argument parsing, region overrides, fuzzy lookup plumbing |
| `lib/config.sh` | Loads `.env`/`~/.da/config`, applies overrides, validates inputs |
| `lib/sso.sh` | Token cache inspection, SSO login, resilient AWS CLI wrappers |
| `lib/ui.sh` | Interactive menus plus account/role selection helpers |
| `lib/aws.sh` | Profile creation, reuse, and AWS profile validation |
| `lib/k8s.sh` | EKS context discovery and local kubeconfig updates |
| `lib/util.sh` | Misc. helpers (success output, safe exit, dependency checks) |

## Troubleshooting

- **"Please source" error** – run `source ./da.sh`, not `./da.sh`
- **Missing configuration** – confirm `.env` or `~/.da/config` has the required
  keys
- **Expired SSO token** – rerun `aws sso login --profile temp-setup`
- **AWS CLI not returning JSON** – ensure you are on AWS CLI v2; the tool forces
  `--output json` but old caches can still contain unexpected data

For deeper dives read the inline comments in each script—they describe the
matching heuristics and SSO flow in more detail.
