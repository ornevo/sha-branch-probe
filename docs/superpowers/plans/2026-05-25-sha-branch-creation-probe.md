# SHA-named branch creation probe — Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Run an evidence-gathering probe that attempts to create branches named like commit SHAs (40-char and 64-char hex) through three creation paths from two auth contexts, and produces a markdown report documenting which attempts were rejected vs accepted.

**Architecture:** A single shared bash script (`probe.sh`) executes all 6 attempts (2 shapes × 3 paths) in one invocation. The script is run from two contexts: a `workflow_dispatch` GitHub Actions workflow using `GITHUB_TOKEN`, and a local invocation using the operator's PAT. A throwaway private repo (`ornevo/sha-branch-probe`) hosts everything; results from both contexts get combined into a final report locally.

**Tech Stack:** bash, `gh` CLI (auth + REST + GraphQL), `git`, GitHub Actions, `jq` for JSON parsing.

**Spec reference:** `docs/superpowers/specs/2026-05-25-sha-branch-creation-probe-design.md`

---

## File structure

Everything is built in the existing local working directory `/private/tmp/sha-branch-probe-test/` (already `git init`-ed, already contains the spec). The throwaway GitHub repo `ornevo/sha-branch-probe` will be created as a new remote of this same local repo so the docs travel with the code.

```
/private/tmp/sha-branch-probe-test/
├── .github/workflows/probe.yml          # NEW — Actions-context driver
├── probe.sh                              # NEW — shared probe logic, reads $GH_TOKEN
├── verify-confusion.sh                   # NEW — conditional follow-up
├── README.md                             # NEW — repo description for posterity
├── results/                              # NEW — git-ignored output dir for local runs
│   └── .gitkeep
├── .gitignore                            # NEW — ignores results/, .env files
└── docs/superpowers/
    ├── specs/2026-05-25-sha-branch-creation-probe-design.md   # already exists
    └── plans/2026-05-25-sha-branch-creation-probe.md          # this file
```

**Responsibilities:**

- `probe.sh` — single source of truth for all probe logic. Takes one positional arg (`actions` or `laptop`) for tagging output. Reads `$GH_TOKEN`. Performs 6 attempts. Writes JSON results to stdout-capturable file and a markdown table to stderr.
- `verify-confusion.sh` — only runs if probe.sh reports any creation succeeded. Confirms the ref's existence and runs an `actions/checkout`-style resolution test.
- `.github/workflows/probe.yml` — minimal workflow: `workflow_dispatch`, `permissions: contents: write`, one job that checks out + runs `probe.sh actions`, uploads results as artifact. Second job runs verify-confusion conditionally.
- `README.md` — explains what this repo is, links to spec, documents cleanup command.

---

## Task 1: Bootstrap throwaway GitHub repo + remote

**Files:**
- Create: (none locally — this task is a GitHub-side action)

- [ ] **Step 1: Create the private throwaway repo on GitHub**

Run from `/private/tmp/sha-branch-probe-test/`:

```bash
gh repo create ornevo/sha-branch-probe \
  --private \
  --description "SHA-named branch creation security probe (throwaway)" \
  --disable-issues \
  --disable-wiki
```

Expected output (last line): `https://github.com/ornevo/sha-branch-probe`

- [ ] **Step 2: Wire the existing local repo to it as remote**

```bash
cd /private/tmp/sha-branch-probe-test
git remote add origin https://github.com/ornevo/sha-branch-probe.git
git remote -v
```

Expected output:
```
origin	https://github.com/ornevo/sha-branch-probe.git (fetch)
origin	https://github.com/ornevo/sha-branch-probe.git (push)
```

- [ ] **Step 3: Push existing spec/plan content as the initial state**

```bash
git push -u origin main
```

Expected output (last line, roughly): `branch 'main' set up to track 'origin/main'.`

- [ ] **Step 4: Verify the repo is reachable**

```bash
gh repo view ornevo/sha-branch-probe --json visibility,defaultBranchRef
```

Expected: `{"visibility":"PRIVATE","defaultBranchRef":{"name":"main"}}`

---

## Task 2: Add `.gitignore` and results scaffolding

**Files:**
- Create: `/private/tmp/sha-branch-probe-test/.gitignore`
- Create: `/private/tmp/sha-branch-probe-test/results/.gitkeep`

- [ ] **Step 1: Write `.gitignore`**

```
results/*
!results/.gitkeep
.env
*.local
```

- [ ] **Step 2: Create `results/.gitkeep`** (empty file)

```bash
touch /private/tmp/sha-branch-probe-test/results/.gitkeep
```

- [ ] **Step 3: Commit**

```bash
git add .gitignore results/.gitkeep
git commit -m "Add gitignore and results dir"
git push
```

---

## Task 3: Implement `probe.sh` skeleton (arg parsing + env check)

**Files:**
- Create: `/private/tmp/sha-branch-probe-test/probe.sh`

- [ ] **Step 1: Write the skeleton**

Path: `/private/tmp/sha-branch-probe-test/probe.sh`

```bash
#!/usr/bin/env bash
# Probe whether GitHub will accept branch names that look like commit SHAs.
# Usage: GH_TOKEN=<token> ./probe.sh <context>
#   <context>  free-form tag for the report column ("actions" or "laptop")
set -u
set -o pipefail

CONTEXT="${1:-}"
if [[ -z "$CONTEXT" ]]; then
  echo "usage: GH_TOKEN=<token> $0 <context-tag>" >&2
  exit 2
fi

if [[ -z "${GH_TOKEN:-}" ]]; then
  echo "GH_TOKEN env var is required" >&2
  exit 2
fi

REPO="ornevo/sha-branch-probe"
SENTINEL_40="1111111111111111111111111111111111111111"
SENTINEL_64="1111111111111111111111111111111111111111111111111111111111111111"

# Resolve the SHA of main's tip so we can point new refs at it.
BASE_SHA="$(GH_TOKEN="$GH_TOKEN" gh api "repos/$REPO/git/refs/heads/main" --jq '.object.sha')"
if [[ -z "$BASE_SHA" ]]; then
  echo "failed to resolve base SHA of main" >&2
  exit 3
fi

echo "context=$CONTEXT repo=$REPO base_sha=$BASE_SHA"
echo "sentinel_40=$SENTINEL_40"
echo "sentinel_64=$SENTINEL_64"

# Attempts get added in later tasks.
```

- [ ] **Step 2: Make it executable**

```bash
chmod +x /private/tmp/sha-branch-probe-test/probe.sh
```

- [ ] **Step 3: Sanity-check syntax**

```bash
bash -n /private/tmp/sha-branch-probe-test/probe.sh
```

Expected: no output, exit 0.

- [ ] **Step 4: Dry-run with bad args to confirm validation works**

```bash
cd /private/tmp/sha-branch-probe-test
./probe.sh
```

Expected stderr: `usage: GH_TOKEN=<token> ./probe.sh <context-tag>`
Expected exit code: 2

```bash
./probe.sh laptop
```

Expected stderr: `GH_TOKEN env var is required`
Expected exit code: 2

- [ ] **Step 5: Real run that exercises base-SHA resolution only**

```bash
GH_TOKEN="$(gh auth token)" ./probe.sh laptop
```

Expected stdout (the SHA will vary, but the shape is fixed):
```
context=laptop repo=ornevo/sha-branch-probe base_sha=<40 hex chars>
sentinel_40=1111111111111111111111111111111111111111
sentinel_64=1111111111111111111111111111111111111111111111111111111111111111
```

- [ ] **Step 6: Commit**

```bash
git add probe.sh
git commit -m "Add probe.sh skeleton with arg+env validation and base SHA resolution"
git push
```

---

## Task 4: Implement REST creation path in `probe.sh`

**Files:**
- Modify: `/private/tmp/sha-branch-probe-test/probe.sh`

We do REST before git-push because REST gives us the cleanest server response (an HTTP status + JSON body), which makes the result format easier to design first. Subsequent paths reuse the same result-recording helper.

- [ ] **Step 1: Add result-recording helper and REST attempt function**

Append to `probe.sh` (after the existing content, before the trailing comment):

```bash
RESULTS_JSON="${RESULTS_JSON:-results/results-$CONTEXT.json}"
mkdir -p "$(dirname "$RESULTS_JSON")"
echo "[]" > "$RESULTS_JSON"

record_attempt() {
  # args: path shape outcome detail
  local path="$1" shape="$2" outcome="$3" detail="$4"
  local entry
  entry="$(jq -n \
    --arg ctx "$CONTEXT" \
    --arg path "$path" \
    --arg shape "$shape" \
    --arg outcome "$outcome" \
    --arg detail "$detail" \
    '{context:$ctx, path:$path, shape:$shape, outcome:$outcome, detail:$detail}')"
  jq ". += [$entry]" "$RESULTS_JSON" > "$RESULTS_JSON.tmp" && mv "$RESULTS_JSON.tmp" "$RESULTS_JSON"
  echo "[$CONTEXT/$path/$shape] $outcome :: $detail"
}

attempt_rest() {
  # args: sentinel shape
  local sentinel="$1" shape="$2"
  local http_status body
  body="$(GH_TOKEN="$GH_TOKEN" gh api -X POST "repos/$REPO/git/refs" \
    -f "ref=refs/heads/$sentinel" \
    -f "sha=$BASE_SHA" \
    --include 2>&1)" || true
  http_status="$(echo "$body" | awk 'NR==1 {print $2}')"
  local first_msg
  first_msg="$(echo "$body" | tail -n +2 | tr -d '\n' | sed 's/^.*"message":"\([^"]*\)".*$/\1/' | head -c 200)"
  if [[ "$http_status" =~ ^2[0-9][0-9]$ ]]; then
    record_attempt "rest" "$shape" "accepted" "HTTP $http_status :: $first_msg"
  else
    record_attempt "rest" "$shape" "rejected" "HTTP $http_status :: $first_msg"
  fi
}

attempt_rest "$SENTINEL_40" "40-char"
attempt_rest "$SENTINEL_64" "64-char"
```

- [ ] **Step 2: Run it**

```bash
cd /private/tmp/sha-branch-probe-test
GH_TOKEN="$(gh auth token)" ./probe.sh laptop
```

Expected stdout (the exact wording of the rejection message may differ):
```
context=laptop repo=ornevo/sha-branch-probe base_sha=<40 hex>
sentinel_40=...
sentinel_64=...
[laptop/rest/40-char] rejected :: HTTP 422 :: <some validation error>
[laptop/rest/64-char] <outcome> :: <detail>
```

- [ ] **Step 3: Inspect results JSON**

```bash
cat /private/tmp/sha-branch-probe-test/results/results-laptop.json | jq .
```

Expected: an array of two objects with `context`, `path: "rest"`, `shape`, `outcome`, `detail`.

- [ ] **Step 4: If 64-char REST attempt happened to succeed, delete that ref before continuing**

(This is housekeeping — the probe is non-destructive on rejection, but if 64-char created a ref, we want the repo state clean before re-running.)

```bash
gh api -X DELETE "repos/ornevo/sha-branch-probe/git/refs/heads/1111111111111111111111111111111111111111111111111111111111111111" 2>/dev/null || echo "(64-char ref was not created or already gone)"
```

- [ ] **Step 5: Commit**

```bash
git add probe.sh
git commit -m "Add REST creation attempt path to probe.sh"
git push
```

---

## Task 5: Add git-push creation path

**Files:**
- Modify: `/private/tmp/sha-branch-probe-test/probe.sh`

- [ ] **Step 1: Add the function and invocations**

Append to `probe.sh`:

```bash
attempt_git_push() {
  # args: sentinel shape
  local sentinel="$1" shape="$2"
  # Use a temporary clone so we don't pollute the current working dir.
  local tmpdir
  tmpdir="$(mktemp -d)"
  (
    cd "$tmpdir"
    git -c http.extraheader="Authorization: bearer $GH_TOKEN" \
        clone --quiet "https://github.com/$REPO.git" repo
    cd repo
    local push_out
    push_out="$(git -c http.extraheader="Authorization: bearer $GH_TOKEN" \
                push origin "HEAD:refs/heads/$sentinel" 2>&1)" \
      && local rc=0 || local rc=$?
    local one_line
    one_line="$(echo "$push_out" | tr '\n' ' ' | head -c 300)"
    if [[ $rc -eq 0 ]]; then
      record_attempt "git-push" "$shape" "accepted" "exit=0 :: $one_line"
    else
      record_attempt "git-push" "$shape" "rejected" "exit=$rc :: $one_line"
    fi
  )
  rm -rf "$tmpdir"
}

attempt_git_push "$SENTINEL_40" "40-char"
attempt_git_push "$SENTINEL_64" "64-char"
```

- [ ] **Step 2: Run it**

```bash
cd /private/tmp/sha-branch-probe-test
GH_TOKEN="$(gh auth token)" ./probe.sh laptop
```

Expected: four new lines, two REST + two git-push results. Local git client may itself reject the 40-char ref name (check-ref-format runs client-side); if so, the detail line will contain `is not a valid ref name`. That's still a valid `rejected` outcome — record it.

- [ ] **Step 3: Clean up any successfully-created refs**

```bash
for s in 1111111111111111111111111111111111111111 1111111111111111111111111111111111111111111111111111111111111111; do
  gh api -X DELETE "repos/ornevo/sha-branch-probe/git/refs/heads/$s" 2>/dev/null && echo "cleaned $s"
done
```

- [ ] **Step 4: Commit**

```bash
git add probe.sh
git commit -m "Add git-push creation attempt path"
git push
```

---

## Task 6: Add GraphQL `createRef` path

**Files:**
- Modify: `/private/tmp/sha-branch-probe-test/probe.sh`

- [ ] **Step 1: Add function and invocations**

Append to `probe.sh`:

```bash
attempt_graphql() {
  # args: sentinel shape
  local sentinel="$1" shape="$2"
  # Get repo node ID once per call (cheap; keeps the function self-contained).
  local repo_id
  repo_id="$(GH_TOKEN="$GH_TOKEN" gh api graphql \
    -f query='query($owner:String!,$name:String!){repository(owner:$owner,name:$name){id}}' \
    -f owner="ornevo" -f name="sha-branch-probe" --jq '.data.repository.id')"
  local response
  response="$(GH_TOKEN="$GH_TOKEN" gh api graphql \
    -f query='mutation($input:CreateRefInput!){createRef(input:$input){ref{name}}}' \
    -f input="{\"repositoryId\":\"$repo_id\",\"name\":\"refs/heads/$sentinel\",\"oid\":\"$BASE_SHA\"}" \
    2>&1)" || true
  local one_line
  one_line="$(echo "$response" | tr '\n' ' ' | head -c 300)"
  if echo "$response" | jq -e '.data.createRef.ref.name' >/dev/null 2>&1; then
    record_attempt "graphql" "$shape" "accepted" "$one_line"
  else
    record_attempt "graphql" "$shape" "rejected" "$one_line"
  fi
}

attempt_graphql "$SENTINEL_40" "40-char"
attempt_graphql "$SENTINEL_64" "64-char"
```

- [ ] **Step 2: Run it**

```bash
GH_TOKEN="$(gh auth token)" ./probe.sh laptop
```

Expected: six lines total — REST × 2, git-push × 2, graphql × 2.

- [ ] **Step 3: Clean up**

```bash
for s in 1111111111111111111111111111111111111111 1111111111111111111111111111111111111111111111111111111111111111; do
  gh api -X DELETE "repos/ornevo/sha-branch-probe/git/refs/heads/$s" 2>/dev/null && echo "cleaned $s"
done
```

- [ ] **Step 4: Commit**

```bash
git add probe.sh
git commit -m "Add GraphQL createRef attempt path"
git push
```

---

## Task 7: Add independent verification + summary table

**Files:**
- Modify: `/private/tmp/sha-branch-probe-test/probe.sh`

- [ ] **Step 1: Add independent ref-existence check after all attempts**

Append to `probe.sh`:

```bash
# Independent verification: regardless of what each call reported,
# does the ref actually exist on the server right now?
for shape_pair in "40-char:$SENTINEL_40" "64-char:$SENTINEL_64"; do
  shape="${shape_pair%%:*}"
  sentinel="${shape_pair##*:}"
  if GH_TOKEN="$GH_TOKEN" gh api "repos/$REPO/git/refs/heads/$sentinel" --silent 2>/dev/null; then
    record_attempt "independent-check" "$shape" "ref-exists" "ref refs/heads/$sentinel is present on server"
  else
    record_attempt "independent-check" "$shape" "ref-absent" "no ref refs/heads/$sentinel on server"
  fi
done

# Markdown summary
SUMMARY_MD="${SUMMARY_MD:-results/summary-$CONTEXT.md}"
{
  echo "# Probe results ($CONTEXT)"
  echo
  echo "| Path | Shape | Outcome | Detail |"
  echo "|---|---|---|---|"
  jq -r '.[] | "| \(.path) | \(.shape) | \(.outcome) | \(.detail | gsub("\\|"; "\\\\|")) |"' "$RESULTS_JSON"
} > "$SUMMARY_MD"

echo "--- summary written to $SUMMARY_MD ---"
cat "$SUMMARY_MD"
```

- [ ] **Step 2: Run it**

```bash
GH_TOKEN="$(gh auth token)" ./probe.sh laptop
```

Expected: probe output followed by the markdown table showing 8 rows (2 REST + 2 git-push + 2 GraphQL + 2 independent-check).

- [ ] **Step 3: Verify the summary file is readable**

```bash
cat /private/tmp/sha-branch-probe-test/results/summary-laptop.md
```

Expected: a clean markdown table.

- [ ] **Step 4: Commit**

```bash
git add probe.sh
git commit -m "Add independent ref-existence check and markdown summary"
git push
```

---

## Task 8: Write the GitHub Actions workflow

**Files:**
- Create: `/private/tmp/sha-branch-probe-test/.github/workflows/probe.yml`

- [ ] **Step 1: Write workflow**

Path: `/private/tmp/sha-branch-probe-test/.github/workflows/probe.yml`

```yaml
name: probe

on:
  workflow_dispatch:

permissions:
  contents: write

jobs:
  probe:
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@v4

      - name: Install jq
        run: sudo apt-get update -qq && sudo apt-get install -y -qq jq

      - name: Run probe in Actions context
        env:
          GH_TOKEN: ${{ secrets.GITHUB_TOKEN }}
        run: |
          chmod +x ./probe.sh
          ./probe.sh actions

      - name: Upload results
        if: always()
        uses: actions/upload-artifact@v4
        with:
          name: probe-results-actions
          path: results/
```

- [ ] **Step 2: Commit and push**

```bash
mkdir -p /private/tmp/sha-branch-probe-test/.github/workflows
# (Write the file via your editor, then:)
cd /private/tmp/sha-branch-probe-test
git add .github/workflows/probe.yml
git commit -m "Add GitHub Actions probe workflow"
git push
```

- [ ] **Step 3: Trigger the workflow**

```bash
gh workflow run probe --repo ornevo/sha-branch-probe
```

Expected output: `✓ Created workflow_dispatch event for probe.yml at main`

- [ ] **Step 4: Watch it run**

```bash
# Give GitHub a moment to register the run, then watch.
sleep 3
RUN_ID="$(gh run list --repo ornevo/sha-branch-probe --workflow=probe --limit 1 --json databaseId --jq '.[0].databaseId')"
gh run watch "$RUN_ID" --repo ornevo/sha-branch-probe --exit-status || true
```

Expected: completes in roughly 30-60 seconds. The job should report success even if individual probe attempts were rejected — the probe itself is exit-0 as long as the script ran to completion.

- [ ] **Step 5: Download the Actions-context artifact**

```bash
cd /private/tmp/sha-branch-probe-test
gh run download "$RUN_ID" --repo ornevo/sha-branch-probe --name probe-results-actions --dir results/
ls results/
```

Expected: `results-actions.json` and `summary-actions.md` now exist in `results/`.

- [ ] **Step 6: Clean up any refs the workflow may have left**

```bash
for s in 1111111111111111111111111111111111111111 1111111111111111111111111111111111111111111111111111111111111111; do
  gh api -X DELETE "repos/ornevo/sha-branch-probe/git/refs/heads/$s" 2>/dev/null && echo "cleaned $s"
done
```

---

## Task 9: Run the laptop-context probe

**Files:**
- Modify: `/private/tmp/sha-branch-probe-test/results/` (writes new output files)

- [ ] **Step 1: Run it**

```bash
cd /private/tmp/sha-branch-probe-test
GH_TOKEN="$(gh auth token)" ./probe.sh laptop
```

Expected: 8 result lines, then a markdown summary printed to stdout.

- [ ] **Step 2: Confirm both result files now exist**

```bash
ls -la results/
```

Expected: `results-actions.json`, `summary-actions.md`, `results-laptop.json`, `summary-laptop.md`.

- [ ] **Step 3: Clean up refs (one more time, just in case)**

```bash
for s in 1111111111111111111111111111111111111111 1111111111111111111111111111111111111111111111111111111111111111; do
  gh api -X DELETE "repos/ornevo/sha-branch-probe/git/refs/heads/$s" 2>/dev/null && echo "cleaned $s"
done
```

---

## Task 10: Conditional — write and run `verify-confusion.sh`

**Skip this task if every `outcome` in both result JSON files is `rejected` or `ref-absent`.** That's the expected outcome (boundary held), and the report just notes "no creations succeeded, ref-confusion stage skipped."

**Run this task only if at least one creation in either context was `accepted` or the independent check returned `ref-exists`.**

**Files:**
- Create: `/private/tmp/sha-branch-probe-test/verify-confusion.sh`

- [ ] **Step 1: Decide if the task applies**

```bash
cd /private/tmp/sha-branch-probe-test
ANY_SUCCESS="$(jq -s '[.[][]] | map(select(.outcome == "accepted" or .outcome == "ref-exists")) | length' results/results-actions.json results/results-laptop.json)"
echo "creations that succeeded or refs that exist: $ANY_SUCCESS"
```

If `$ANY_SUCCESS` is 0: skip the rest of this task. Mark complete.

If `$ANY_SUCCESS` is non-zero: continue with steps below.

- [ ] **Step 2: Write `verify-confusion.sh`**

Path: `/private/tmp/sha-branch-probe-test/verify-confusion.sh`

```bash
#!/usr/bin/env bash
# Given that at least one SHA-named branch was successfully created,
# determine what actions/checkout would resolve when handed that name as a ref.
set -u
set -o pipefail

REPO="ornevo/sha-branch-probe"
SENTINEL_40="1111111111111111111111111111111111111111"
SENTINEL_64="1111111111111111111111111111111111111111111111111111111111111111"

for shape_pair in "40-char:$SENTINEL_40" "64-char:$SENTINEL_64"; do
  shape="${shape_pair%%:*}"
  sentinel="${shape_pair##*:}"
  if ! GH_TOKEN="$GH_TOKEN" gh api "repos/$REPO/git/refs/heads/$sentinel" --silent 2>/dev/null; then
    echo "[$shape] ref does not exist; skipping resolution test"
    continue
  fi
  tmpdir="$(mktemp -d)"
  (
    cd "$tmpdir"
    git -c http.extraheader="Authorization: bearer $GH_TOKEN" \
        clone --quiet "https://github.com/$REPO.git" repo
    cd repo
    # Try to check out the sentinel as a ref. This is what actions/checkout
    # does internally: git fetch <ref>, then check out FETCH_HEAD.
    if git fetch origin "$sentinel" 2>/dev/null; then
      resolved="$(git rev-parse FETCH_HEAD)"
      echo "[$shape] FETCH_HEAD resolves to: $resolved"
      # Compare against main's tip
      main_sha="$(git rev-parse origin/main)"
      if [[ "$resolved" == "$main_sha" ]]; then
        echo "[$shape] WARNING: resolved to main's tip — branch ref won the tiebreak"
      else
        echo "[$shape] resolved to a different object than main"
      fi
    else
      echo "[$shape] git fetch failed — checkout would also fail (safer)"
    fi
  )
  rm -rf "$tmpdir"
done
```

- [ ] **Step 3: Run it**

```bash
chmod +x /private/tmp/sha-branch-probe-test/verify-confusion.sh
GH_TOKEN="$(gh auth token)" /private/tmp/sha-branch-probe-test/verify-confusion.sh \
  | tee /private/tmp/sha-branch-probe-test/results/verify-confusion.txt
```

Expected: per surviving sentinel ref, a line stating whether `git fetch <sentinel>` resolves to main's tip (the dangerous case) or fails.

- [ ] **Step 4: Commit the script even if not run (so it's in the repo for posterity)**

```bash
cd /private/tmp/sha-branch-probe-test
git add verify-confusion.sh
git commit -m "Add verify-confusion follow-up script"
git push
```

---

## Task 11: Compile final report

**Files:**
- Create: `/private/tmp/sha-branch-probe-test/results/REPORT.md`

- [ ] **Step 1: Combine the two summaries into one report**

```bash
cd /private/tmp/sha-branch-probe-test
{
  echo "# SHA-named branch creation probe — report"
  echo
  echo "Run on: $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "Repo: ornevo/sha-branch-probe"
  echo
  echo "## Combined results"
  echo
  echo "| Context | Path | Shape | Outcome | Detail |"
  echo "|---|---|---|---|---|"
  jq -r '.[] | "| \(.context) | \(.path) | \(.shape) | \(.outcome) | \(.detail | gsub("\\|"; "\\\\|")) |"' \
     results/results-actions.json results/results-laptop.json
  echo
  echo "## Verdict"
  echo
  TOTAL_CREATIONS="$(jq -s '[.[][]] | map(select(.path != "independent-check")) | length' results/results-actions.json results/results-laptop.json)"
  SUCCESSFUL_CREATIONS="$(jq -s '[.[][]] | map(select(.path != "independent-check" and .outcome == "accepted")) | length' results/results-actions.json results/results-laptop.json)"
  REFS_PRESENT="$(jq -s '[.[][]] | map(select(.path == "independent-check" and .outcome == "ref-exists")) | length' results/results-actions.json results/results-laptop.json)"
  echo "- Creation attempts: $TOTAL_CREATIONS"
  echo "- Accepted by server: $SUCCESSFUL_CREATIONS"
  echo "- Sentinel refs found by independent check: $REFS_PRESENT"
  echo
  if [[ "$SUCCESSFUL_CREATIONS" == "0" && "$REFS_PRESENT" == "0" ]]; then
    echo "**Verdict: boundary held.** No SHA-named branch was successfully created through any tested path in either context."
  else
    echo "**Verdict: boundary breach.** See ref-confusion follow-up at \`results/verify-confusion.txt\`."
  fi
  echo
  echo "## Cleanup"
  echo
  echo "Run when finished inspecting:"
  echo '```bash'
  echo "gh repo delete ornevo/sha-branch-probe --yes"
  echo '```'
} > results/REPORT.md

cat results/REPORT.md
```

Expected output: a coherent markdown report printed to stdout, also saved to `results/REPORT.md`. The "Verdict" section will say either `boundary held` or `boundary breach` based on the actual data.

- [ ] **Step 2: Verify report renders correctly**

```bash
wc -l results/REPORT.md
head -30 results/REPORT.md
```

Expected: file has at least ~25 lines, head shows the title and start of the table.

---

## Task 12: Write README + final commit

**Files:**
- Create: `/private/tmp/sha-branch-probe-test/README.md`

- [ ] **Step 1: Write README**

Path: `/private/tmp/sha-branch-probe-test/README.md`

```markdown
# sha-branch-probe

A throwaway security probe: does GitHub reject branch names that look like commit SHAs across all the creation paths a GitHub Actions workflow can use?

- **Spec:** [`docs/superpowers/specs/2026-05-25-sha-branch-creation-probe-design.md`](docs/superpowers/specs/2026-05-25-sha-branch-creation-probe-design.md)
- **Plan:** [`docs/superpowers/plans/2026-05-25-sha-branch-creation-probe.md`](docs/superpowers/plans/2026-05-25-sha-branch-creation-probe.md)
- **Latest report:** [`results/REPORT.md`](results/REPORT.md) (local-only; not committed)

## Re-running

```bash
gh workflow run probe --repo ornevo/sha-branch-probe   # Actions context
GH_TOKEN="$(gh auth token)" ./probe.sh laptop          # Laptop context
```

## Cleanup

```bash
gh repo delete ornevo/sha-branch-probe --yes
```
```

- [ ] **Step 2: Commit and push**

```bash
cd /private/tmp/sha-branch-probe-test
git add README.md
git commit -m "Add README"
git push
```

- [ ] **Step 3: Confirm GitHub repo final state**

```bash
gh repo view ornevo/sha-branch-probe --web
```

(Opens in browser — verify README, workflow, and probe.sh are all visible.)

---

## Final checklist

After all tasks complete:

- [ ] `results/REPORT.md` exists and verdict is one of `boundary held` / `boundary breach`
- [ ] If verdict is `boundary breach`, `results/verify-confusion.txt` also exists
- [ ] User has reviewed report
- [ ] Cleanup command (`gh repo delete ornevo/sha-branch-probe --yes`) ready to run when user is done
