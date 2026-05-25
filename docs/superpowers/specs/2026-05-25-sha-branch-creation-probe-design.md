# SHA-named branch creation probe — design

## Goal

Empirically verify that GitHub rejects branch names that look like commit SHAs, across the creation paths a GitHub Actions workflow can realistically use. The result will either confirm the boundary (so it's safe to rely on for ref-confusion mitigation in `actions/checkout`-style flows) or expose a gap that needs a different defense.

## Scope

The probe covers two SHA shapes and three creation paths, each attempted from two auth contexts:

- **Shapes:** 40-char lowercase hex (SHA-1) and 64-char lowercase hex (SHA-256).
- **Creation paths:** `git push`, REST API (`POST /repos/{o}/{r}/git/refs`), and GraphQL `createRef` mutation.
- **Auth contexts:** the workflow's `GITHUB_TOKEN` (Actions context) and the user's PAT with `repo` scope (laptop context, included as a control).

Total: 12 creation attempts. If any succeed, a follow-up probe inspects ref-confusion behavior in `actions/checkout`.

### Out of scope

- Other ref namespaces (`refs/tags/*`, `refs/pull/*`). The threat model is checkout-style ref-confusion in branch refs.
- Branches with SHAs of non-canonical length (7, 8, 12 chars). The user explicitly excluded these — they're known to be valid branch names per git's rules; the question is purely about full-length SHA shapes.
- Web-UI branch creation. Not a vector reachable from a workflow.
- Bypasses involving branch protection rules, rulesets, or repo-level admin settings. The probe runs against a default-config private repo.

## Test artifact: throwaway repo

A private repo `ornevo/sha-branch-probe` is created with `gh repo create` at the start of the run, and is *not* automatically deleted. The final report prints the cleanup command for the user to run after inspection.

Rationale for not auto-cleaning: if the probe surfaces an unexpected result (e.g., one creation path succeeds), the operator will want to inspect the actual ref state, workflow logs, and audit log entries before the evidence disappears.

## File layout

```
sha-branch-probe/                          # the throwaway repo's working tree
├── .github/workflows/probe.yml            # invokes probe.sh with GITHUB_TOKEN
├── probe.sh                               # shared probe logic; reads $GH_TOKEN
├── verify-confusion.sh                    # conditional follow-up
└── README.md
```

The same `probe.sh` is invoked from both contexts:

- Actions: `GH_TOKEN=$GITHUB_TOKEN ./probe.sh actions`
- Laptop: `GH_TOKEN=<PAT> ./probe.sh laptop`

Identical code paths in both contexts means any behavioral difference is attributable to the auth context (Actions installation vs PAT), not to test divergence.

## Workflow permissions

The workflow declares `permissions: { contents: write }` so `GITHUB_TOKEN` has the strongest realistic write capability a benign workflow might carry. This is the worst-case threat model: a workflow with legitimate write access attempting to abuse it to create a SHA-named ref.

## Sentinel ref names

- 40-char: `1111111111111111111111111111111111111111`
- 64-char: `1111111111111111111111111111111111111111111111111111111111111111`

Using all-`1` strings has two properties: (a) the value matches the lowercase-hex regex used by check-ref-format-style validators, and (b) the value is visually distinct from any real commit SHA in logs, removing ambiguity if a human reviews the output later.

Each attempt tries to create `refs/heads/<sentinel>` pointing at the repo's initial commit.

## Captured signal per attempt

For each of the 12 attempts:

- **Outcome**: `rejected` or `accepted`.
- **Server response**: HTTP status + body for REST/GraphQL; exit code + stderr for `git push`.
- **Independent verification**: `gh api repos/ornevo/sha-branch-probe/git/refs/heads/<sentinel>` is called after every attempt regardless of the creation call's stated outcome. This catches divergences between "the call returned success" and "the ref actually exists" (in either direction).

The probe script writes a JSON results file and a human-readable markdown table; the workflow uploads both as artifacts.

## Final verdict

After all attempts:

- If every attempt's outcome is `rejected` AND independent verification confirms no sentinel ref exists: **boundary held**. Report is published; the ref-confusion follow-up is skipped.
- If any attempt's outcome is `accepted`, OR independent verification finds a sentinel ref that wasn't expected: **boundary breach**. The ref-confusion follow-up runs, and the report flags which (context, path, shape) tuples succeeded.

## Conditional follow-up: ref-confusion verification

Only runs if at least one creation succeeded. Steps:

1. `git ls-remote origin refs/heads/<sentinel>` — confirm the ref appears in the remote ref list.
2. In a separate workflow job (fresh runner, no state shared with the creation jobs), run `actions/checkout@v4` with `ref: <sentinel>`. Capture which object `HEAD` resolves to after the checkout: the sentinel-string-as-commit (would mean GitHub silently resolved a non-existent commit, very unlikely), the initial commit (would mean the branch ref won the tiebreak — the dangerous case), or a failure (the safer outcome).
3. Append the resolution result to the report.

This stage answers the operational question the user actually cares about: *if* a SHA-named branch exists, does `checkout` follow it?

## Cleanup

`gh repo delete ornevo/sha-branch-probe --yes` — printed in the final report for the operator to run manually after reviewing results. The probe does not run this itself.

## Success criteria

The design is successful if, at the end of a run, the operator can answer with evidence:

1. Can a workflow create a 40-char or 64-char hex-only branch name through any of the three paths? (yes/no, per cell)
2. Does the behavior differ between Actions context and PAT context? (yes/no, with detail)
3. If creation succeeded anywhere, does `actions/checkout` resolve the SHA-named ref as a branch? (yes/no)

If all 12 attempts fail and the independent verification confirms no sentinel refs exist, the boundary is empirically validated for the threat model "ref-confusion in checkout from inside a workflow."
