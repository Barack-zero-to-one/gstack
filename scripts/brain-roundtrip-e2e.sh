#!/usr/bin/env bash
# brain-roundtrip-e2e.sh: end-to-end measurement of gstack cross-session memory
# on the recommended gstack + gbrain setup (local PGLite brain), in a fully
# isolated sandbox. Runs on Linux, macOS and Windows (Git Bash).
#
# One session writes six memory kinds, each tagged with a unique sentinel word:
#   zorblaxput  CEO plan saved through the Save Results block (gbrain put)
#   quillfrond  CEO plan file in the gstack projects dir (plan-ceo-review 0H)
#   marmotrix   learning (bin/gstack-learnings-log)
#   veltranox   decision (bin/gstack-decision-log)
#   crumhollow  retro JSON snapshot (/retro Step 13)
#   tasselwyrm  /context-save checkpoint
# The next session then reads them back with every documented reader, from the
# repo root, from a second (Conductor style) worktree and from outside the repo.
#
# Usage: bash scripts/brain-roundtrip-e2e.sh
#   gstack: the checkout this script lives in (bun install already run)
#   gbrain: the `gbrain` binary on PATH
#   sandbox: $RUNNER_TEMP/brain-roundtrip-e2e when RUNNER_TEMP is set, else a
#            fresh mktemp -d. Output there: logs/, RESULT.md, result.json.
# Exit codes: 0 measured (even when memory is missing: this is a measurement),
#             2 harness error, 3 isolation guard violation.
#
# gstack-artifacts-init is NOT run (it creates a GitHub repo); its local effects
# are reproduced with a local bare repo and file bodies extracted verbatim from
# the script. Agent-written content (Save Results page, CEO plan, retro JSON,
# checkpoint body, CLAUDE.md blocks) is written from the skill templates; no
# model, MCP server, paid API or network call is made.
set -u

die() { echo "HARNESS ERROR: $*" >&2; exit 2; }

# ---------------------------------------------------------------------------
# Platform and inputs
# ---------------------------------------------------------------------------
IS_WIN=0
case "$(uname -s 2>/dev/null)" in MINGW*|MSYS*|CYGWIN*) IS_WIN=1 ;; esac
# Same detection as bin/gstack-skill-start line 7.
GSTACK_BUN_CONFIG=/dev/null; case "${OSTYPE:-}" in msys*|cygwin*) if command -v cygpath >/dev/null 2>&1; then GSTACK_BUN_CONFIG=NUL; fi ;; esac
export GSTACK_BUN_CONFIG

native() { # path as native programs (bun, node) see it
  if [ "$IS_WIN" = 1 ]; then cygpath -m "$1"; else printf '%s' "$1"; fi
}

GSTACK_SRC=$(cd "$(dirname "$0")/.." && pwd -P) || die "cannot resolve gstack checkout"
B="$GSTACK_SRC/bin"
[ -x "$B/gstack-gbrain-source-wireup" ] && [ -f "$GSTACK_SRC/lib/state-root.ts" ] || die "$GSTACK_SRC is not a gstack checkout"
command -v bun >/dev/null 2>&1 || die "bun not on PATH"
command -v git >/dev/null 2>&1 || die "git not on PATH"
GBRAIN_BIN=$(command -v gbrain 2>/dev/null) || die "gbrain not on PATH (build it from source first)"

ORIG_HOME=${HOME:-}
if [ -n "${RUNNER_TEMP:-}" ]; then
  base=$RUNNER_TEMP; [ "$IS_WIN" = 1 ] && base=$(cygpath -u "$base")
  SB="$base/brain-roundtrip-e2e"
  if [ -d "$SB" ] && [ -n "$(ls -A "$SB" 2>/dev/null)" ]; then die "sandbox $SB already exists and is not empty"; fi
  mkdir -p "$SB" || die "cannot create $SB"
else
  SB=$(mktemp -d) || die "mktemp -d failed"
fi
SB=$(cd "$SB" && pwd -P)
SB_NATIVE=$(native "$SB")

LOGS="$SB/logs"; WORK="$SB/work"; HARNESS="$SB/harness"
REPO="$WORK/acme-app"; WT2="$WORK/conductor-acme-app-wt2"; OUTSIDE="$WORK/outside-dir"
BARE_ARTIFACTS="$SB/remotes/gstack-artifacts-e2euser.git"
FINDINGS="$SB/findings.tsv"
mkdir -p "$LOGS" "$WORK" "$HARNESS" "$SB/bin" "$SB/home" "$SB/tmp" "$SB/remotes"
: > "$FINDINGS"
finding() { printf '%s\t%s\n' "$1" "$2" >> "$FINDINGS"; echo "FINDING $1: $2"; }

# ---------------------------------------------------------------------------
# Isolation: every home and state dir inside the sandbox, egress blocked
# ---------------------------------------------------------------------------
export HOME="$SB/home"
if [ "$IS_WIN" = 1 ]; then
  HOME_W=$(cygpath -w "$HOME"); TMP_W=$(cygpath -w "$SB/tmp")
  export USERPROFILE="$HOME_W" HOMEDRIVE="${HOME_W%%\\*}" HOMEPATH="\\${HOME_W#*\\}"
  export TMP="$TMP_W" TEMP="$TMP_W"
else
  export USERPROFILE="$HOME"
fi
export USER=e2euser USERNAME=e2euser LOGNAME=e2euser
export GSTACK_HOME="$HOME/.gstack"
export GSTACK_STATE_ROOT="$HOME/.gstack"
export GSTACK_STATE_DIR="$HOME/.gstack"
export CLAUDE_CONFIG_DIR="$HOME/.claude"
export GBRAIN_HOME="$HOME"            # gbrain appends .gbrain itself
export CODEX_HOME="$HOME/.codex" GEMINI_CONFIG_DIR="$HOME/.gemini" GH_CONFIG_DIR="$HOME/.config/gh"
export XDG_CONFIG_HOME="$HOME/.config" XDG_CACHE_HOME="$HOME/.cache" XDG_DATA_HOME="$HOME/.local/share"
export TMPDIR="$SB/tmp"
export GIT_CONFIG_GLOBAL="$HOME/.gitconfig" GIT_CONFIG_NOSYSTEM=1
# a real user has a global git identity; the sandbox gets a neutral one
printf '[user]\n\tname = E2E User\n\temail = e2euser@example.test\n[init]\n\tdefaultBranch = main\n' > "$GIT_CONFIG_GLOBAL"

unset GBRAIN_SOURCE DATABASE_URL GBRAIN_DATABASE_URL GSTACK_BRAIN_SOURCE_ID GSTACK_BRAIN_WORKTREE
unset CLAUDE_PLUGIN_DATA CLAUDE_PLUGIN_ROOT CLAUDE_PROJECT_DIR GSTACK_PROJECT_SLUG
unset OPENAI_API_KEY ANTHROPIC_API_KEY VOYAGE_API_KEY ZEROENTROPY_API_KEY GEMINI_API_KEY GOOGLE_API_KEY
unset GH_TOKEN GITHUB_TOKEN GH_ENTERPRISE_TOKEN GITLAB_TOKEN
unset GSTACK_SESSION_KIND GSTACK_RESPECT_ENV_DATABASE_URL GSTACK_BRAIN_TIMEOUT_MS

export HTTP_PROXY=http://127.0.0.1:9 HTTPS_PROXY=http://127.0.0.1:9 ALL_PROXY=http://127.0.0.1:9
export http_proxy=http://127.0.0.1:9 https_proxy=http://127.0.0.1:9 all_proxy=http://127.0.0.1:9
unset NO_PROXY no_proxy
export GIT_ALLOW_PROTOCOL=file          # git may only talk to local paths
export GIT_TERMINAL_PROMPT=0
export BUN_CONFIG_REGISTRY=http://127.0.0.1:9/
export GBRAIN_TELEMETRY=off GBRAIN_TELEMETRY_URL=
export PYTHONDONTWRITEBYTECODE=1        # never write __pycache__ into the gstack checkout

# tripwires: network and agent CLIs are logged and refused (bash callers)
for t in gh glab curl wget claude codex; do
  printf '#!/usr/bin/env bash\necho "$(date -u +%%FT%%TZ) BLOCKED %s $* (cwd=$(pwd))" >> "%s/NETWORK-ATTEMPTS.log"\nexit 1\n' "$t" "$LOGS" > "$SB/bin/$t"
  chmod +x "$SB/bin/$t"
done
export PATH="$SB/bin:$PATH"
hash -r

S_PUT=zorblaxput; S_CEOFILE=quillfrond; S_LEARN=marmotrix
S_DECIDE=veltranox; S_RETRO=crumhollow; S_CKPT=tasselwyrm
SENTINELS="$S_PUT $S_CEOFILE $S_LEARN $S_DECIDE $S_RETRO $S_CKPT"
TODAY=$(date +%Y-%m-%d)
ARTIFACTS_ID="gstack-artifacts-$USER"
PHASE=init

# rec <logname> <cmd...> : run a command, keep cwd + argv + output + exit code.
rec() {
  local name=$1; shift
  local log="$LOGS/$name.log"
  { printf '# phase: %s\n# cwd: %s\n# cmd:' "$PHASE" "$(pwd)"; printf ' %q' "$@"; printf '\n'; } > "$log"
  "$@" >> "$log" 2>&1
  local rc=$?
  echo "# exit=$rc ended=$(date -u +%T)" >> "$log"
  echo "---- $name (exit=$rc)"
  tail -n 12 "$log" | sed 's/^/    /'
  return $rc
}
# recsh <logname> <bash-snippet> : same, for a shell snippet (pipes, redirects).
recsh() {
  local name=$1 snippet=$2
  local log="$LOGS/$name.log"
  { printf '# phase: %s\n# cwd: %s\n# sh:\n' "$PHASE" "$(pwd)"; printf '%s\n' "$snippet" | sed 's/^/#   /'; } > "$log"
  bash -c "$snippet" >> "$log" 2>&1
  local rc=$?
  echo "# exit=$rc ended=$(date -u +%T)" >> "$log"
  echo "---- $name (exit=$rc)"
  tail -n 12 "$log" | sed 's/^/    /'
  return $rc
}
export LOGS SB B GSTACK_SRC REPO WT2 OUTSIDE BARE_ARTIFACTS ARTIFACTS_ID

gitstatus() { # H: git status of the user repo (and second worktree) after each phase
  [ -d "$REPO/.git" ] || return 0
  ( cd "$REPO" && rec "H-after-$1-repo" git status --short --untracked-files=all --ignored ) || true
  if [ -e "$WT2/.git" ]; then ( cd "$WT2" && rec "H-after-$1-wt2" git status --short --untracked-files=all --ignored ) || true; fi
}

norm() { # comparable form of a path: forward slashes, drive letter, lower case on Windows
  local p=$1
  if [ "$IS_WIN" = 1 ]; then p=$(cygpath -m "$p" 2>/dev/null || printf '%s' "$p"); p=$(printf '%s' "$p" | tr 'A-Z' 'a-z'); fi
  case "$p" in /private/*) p=${p#/private} ;; esac
  printf '%s' "$p"
}

cat > "$HARNESS/guard.ts" <<'TS'
// Isolation guard: gstack's own resolvers must point inside the sandbox.
const src = process.env.E2E_GSTACK_NATIVE!;
const sb = process.env.E2E_SB_NATIVE!;
const { resolveStateRoot } = await import(src + "/lib/state-root.ts");
const { gbrainConfigDir } = await import(src + "/lib/gbrain-exec.ts");
const os = await import("node:os");
const norm = (p: unknown) => {
  let s = String(p).replace(/\\/g, "/").replace(/^\/([a-z])\//i, "$1:/").replace(/^\/private\//, "/");
  return process.platform === "win32" ? s.toLowerCase() : s;
};
const root = norm(sb).replace(/\/+$/, "");
const vals: Record<string, unknown> = {
  "resolveStateRoot()": resolveStateRoot(),
  "gbrainConfigDir()": gbrainConfigDir(),
  "os.homedir()": os.homedir(),
  "os.tmpdir()": os.tmpdir(),
  "env.HOME": process.env.HOME, "env.USERPROFILE": process.env.USERPROFILE,
  "env.GBRAIN_HOME": process.env.GBRAIN_HOME, "env.CLAUDE_CONFIG_DIR": process.env.CLAUDE_CONFIG_DIR,
  "env.GSTACK_STATE_ROOT": process.env.GSTACK_STATE_ROOT,
  "brain worktree default": (process.env.HOME || "") + "/.gstack-brain-worktree",
};
let ok = true;
for (const [k, v] of Object.entries(vals)) {
  const n = norm(v);
  const inside = n === root || n.startsWith(root + "/");
  console.log(`${inside ? "ok  " : "BAD "} ${k} = ${v}`);
  if (!inside) ok = false;
}
console.log(ok ? "GUARD: PASS" : "GUARD: FAIL");
process.exit(ok ? 0 : 3);
TS

# Safety gate, run before every phase. Any value outside the sandbox stops the run.
guard() {
  local out="$LOGS/guard-$PHASE.log" rc
  ( cd "$TMPDIR" && E2E_GSTACK_NATIVE=$(native "$GSTACK_SRC") E2E_SB_NATIVE="$SB_NATIVE" \
      bun --no-env-file --config="$GSTACK_BUN_CONFIG" "$(native "$HARNESS/guard.ts")" ) > "$out" 2>&1
  rc=$?
  local sr gp
  sr=$("$B/gstack-paths" --get GSTACK_STATE_ROOT 2>&1)
  gp=$( . "$B/gstack-gbrain-home.sh" && gstack_gbrain_config_path 2>&1 )
  {
    echo "bash gstack-paths GSTACK_STATE_ROOT = $sr"
    echo "bash gstack_gbrain_config_path = $gp"
    echo "which gbrain = $(command -v gbrain)"
  } >> "$out"
  local root; root=$(norm "$SB")
  for v in "$sr" "$gp"; do
    case "$(norm "$v")" in "$root"/*) ;; *) echo "BAD  bash value outside sandbox: $v" >> "$out"; rc=4 ;; esac
  done
  if [ -n "$ORIG_HOME" ]; then
    for real in "$ORIG_HOME/.gstack" "$ORIG_HOME/.gbrain" "$ORIG_HOME/.claude"; do
      case "$(norm "$sr")/" in "$(norm "$real")"/*) echo "BAD  state root resolves to the real $real" >> "$out"; rc=5 ;; esac
      case "$(norm "$gp")" in "$(norm "$real")"/*) echo "BAD  gbrain config resolves to the real $real" >> "$out"; rc=5 ;; esac
    done
  fi
  sed 's/^/    /' "$out"
  if [ "$rc" -ne 0 ]; then echo "ISOLATION GUARD FAILED in phase $PHASE (rc=$rc), see $out"; exit 3; fi
}

# extract_heredoc <file> <fixed start line> <terminator> : print a heredoc body verbatim
extract_heredoc() {
  awk -v start="$2" -v term="$3" 'f && $0==term {exit} f {print} index($0,start)==1 {f=1}' "$1"
}

python3_works() { command -v python3 >/dev/null 2>&1 && python3 -c 'import sys; sys.exit(0)' >/dev/null 2>&1; }

# ---------------------------------------------------------------------------
phase_preflight() {
  PHASE=preflight
  date -u +%FT%TZ > "$LOGS/START-MARKER"
  guard
  rec 00-gbrain-version gbrain --version
  rec 00-git-version git --version
  rec 00-bun-version bun --version
  rec 00-gstack-sha git -C "$GSTACK_SRC" rev-parse HEAD
  echo "gbrain binary: $GBRAIN_BIN" > "$LOGS/00-gbrain-path.log"
  command -v jq >/dev/null 2>&1 || finding jq_missing "jq is not on PATH: gstack-gbrain-repo-policy exits 2, so the setup-gbrain Step 6 policy is never stored and the skill-start probe falls back to deny"
  if ! python3_works; then
    finding python3_not_runnable "python3 resolves to '$(command -v python3 2>/dev/null || echo none)' and does not run: the artifacts pre-commit secret scan will refuse the initial commit"
  fi
}

# ---------------------------------------------------------------------------
phase_A() {
  PHASE=A; guard
  # A1. user repo acme-app with a couple of source files and one commit
  mkdir -p "$REPO/src"
  cd "$REPO" || die "cd $REPO"
  git init -q -b main . && git config user.name "Acme Dev" && git config user.email dev@acme.test || die "git init failed"
  cat > README.md <<'EOF'
# acme-app
Tiny billing service used as the gstack/gbrain memory e2e fixture.
EOF
  cat > src/billing.ts <<'EOF'
export interface Charge { id: string; amountCents: number; attempts: number }

/** Retry a failed charge with exponential backoff. */
export function nextRetryDelayMs(charge: Charge): number {
  return Math.min(60_000, 1000 * 2 ** charge.attempts);
}

export function shouldRetry(charge: Charge, maxAttempts = 3): boolean {
  return charge.attempts < maxAttempts;
}
EOF
  cat > src/invoice.ts <<'EOF'
import { Charge } from "./billing";

export function invoiceTotalCents(charges: Charge[]): number {
  return charges.reduce((sum, c) => sum + c.amountCents, 0);
}
EOF
  git add README.md src/billing.ts src/invoice.ts
  rec A1-commit git commit -q -m "initial acme-app" || die "fixture commit failed"
  # origin URL is a plausible GitHub remote; GIT_ALLOW_PROTOCOL=file makes any fetch/push to it fail.
  git remote add origin https://github.com/acme/acme-app.git
  rec A1-log git log --oneline --all
  # A2. setup-gbrain Path 3 (PGLite local), brain-init.md: "gbrain init --pglite --json", embeddings off
  rec A2-gbrain-init gbrain init --pglite --json --no-embedding || die "gbrain init failed (see logs/A2-gbrain-init.log)"
  recsh A2-config 'cat "$HOME/.gbrain/config.json"; echo; ls -la "$HOME/.gbrain"'
  rec A2-sources-list gbrain sources list --json
  gitstatus A
}

# ---------------------------------------------------------------------------
phase_B() {
  PHASE=B; guard
  cd "$REPO" || die "cd $REPO"
  # setup-gbrain Step 6: repo policy (user answers read-write), then the code-only orchestrator run
  rec B1-policy-get "$B/gstack-gbrain-repo-policy" get
  rec B1-policy-set "$B/gstack-gbrain-repo-policy" set https://github.com/acme/acme-app.git read-write
  # setup-gbrain Step 6: `bun --no-env-file --config=/dev/null run ~/.claude/skills/gstack/bin/gstack-gbrain-sync.ts --code-only`
  rec B2-sync-code-only bun --no-env-file --config=/dev/null run "$B/gstack-gbrain-sync.ts" --code-only
  rec B3-sources-list gbrain sources list --json
  recsh B3-pin 'cat .gbrain-source; echo; cat .git/info/exclude'
  gitstatus B
}

# ---------------------------------------------------------------------------
phase_C() {
  PHASE=C; guard
  # ===== setup-gbrain Step 7: artifacts sync. gstack-artifacts-init is NOT run (it probes gh/glab and
  # creates a GitHub repo). Its LOCAL effects are reproduced line by line below, with a local bare
  # repo standing in for `gh repo create gstack-artifacts-$USER --private`.
  local INIT="$B/gstack-artifacts-init"
  rec C01-bare-remote git init -q --bare "$BARE_ARTIFACTS"
  local REMOTE_URL="$BARE_ARTIFACTS"                # as if passed with --remote (REMOTE_SOURCE=explicit)
  local CANONICAL_HTTPS
  CANONICAL_HTTPS=$("$B/gstack-artifacts-url" --to https "$REMOTE_URL" 2>/dev/null || echo "")
  [ -z "$CANONICAL_HTTPS" ] && CANONICAL_HTTPS="$REMOTE_URL"
  local PUSH_URL="$REMOTE_URL"                      # RESOLVED_PUSH_PROTOCOL=preserve for local paths
  echo "CANONICAL_HTTPS=$CANONICAL_HTTPS PUSH_URL=$PUSH_URL" > "$LOGS/C02-urls.log"
  rec C03-ls-remote git ls-remote "$PUSH_URL"       # "verify push URL is reachable"
  mkdir -p "$GSTACK_HOME"
  # "git init" block
  git -C "$GSTACK_HOME" init -q -b main
  git -C "$GSTACK_HOME" remote add origin "$PUSH_URL"
  # canonical files, bodies extracted verbatim from gstack-artifacts-init
  extract_heredoc "$INIT" "cat > \"\$GSTACK_HOME/.gitignore\" <<'EOF'" EOF > "$GSTACK_HOME/.gitignore"
  extract_heredoc "$INIT" "cat > \"\$ALLOWLIST_TMP\" <<'EOF'" EOF > "$GSTACK_HOME/.brain-allowlist"
  extract_heredoc "$INIT" "cat > \"\$GSTACK_HOME/.brain-privacy-map.json\" <<'EOF'" EOF > "$GSTACK_HOME/.brain-privacy-map.json"
  extract_heredoc "$INIT" "cat > \"\$GSTACK_HOME/.gitattributes\" <<'EOF'" EOF > "$GSTACK_HOME/.gitattributes"
  git -C "$GSTACK_HOME" config merge.jsonl-append.driver "$B/gstack-jsonl-merge %O %A %B"
  git -C "$GSTACK_HOME" config merge.jsonl-append.name "gstack JSONL append-only merger"
  git -C "$GSTACK_HOME" config merge.union.driver "cat %A %B > %A.merged && mv %A.merged %A"
  git -C "$GSTACK_HOME" config merge.union.name "union concat"
  local HOOK="$GSTACK_HOME/.git/hooks/pre-commit"
  mkdir -p "$(dirname "$HOOK")"
  cp "$B/gstack-brain-secret-scan.py" "$(dirname "$HOOK")/gstack-brain-secret-scan.py"
  extract_heredoc "$INIT" "cat > \"\$HOOK\" <<'HOOK_EOF'" HOOK_EOF > "$HOOK"
  chmod +x "$HOOK"
  local f
  for f in .gitignore .brain-allowlist .brain-privacy-map.json .gitattributes .git/hooks/pre-commit; do
    [ -s "$GSTACK_HOME/$f" ] || die "could not extract $f from gstack-artifacts-init (heredoc marker changed?)"
  done
  recsh C04-files 'wc -l "$GSTACK_HOME"/.gitignore "$GSTACK_HOME"/.brain-allowlist "$GSTACK_HOME"/.brain-privacy-map.json "$GSTACK_HOME"/.gitattributes "$GSTACK_HOME"/.git/hooks/pre-commit; cat "$GSTACK_HOME/.brain-allowlist"'
  # "initial commit", with whatever python3 this machine has (the pre-commit hook needs it)
  cd "$GSTACK_HOME" || die "cd $GSTACK_HOME"
  git add -f .gitignore .brain-allowlist .brain-privacy-map.json .gitattributes
  recsh C05-python3-on-path 'command -v python3; python3 --version; echo "rc=$?"'
  rec C06-initial-commit git -c user.email=gstack@localhost -c user.name=gstack-artifacts-init commit -q -m "chore: gstack-artifacts-init"
  if ! git rev-parse -q --verify HEAD >/dev/null; then
    finding artifacts_initial_commit_refused "the gstack-artifacts-init initial commit failed (logs/C06-initial-commit.log); later artifact pushes start from an empty repo"
  fi
  rec C09-initial-push git push -q -u origin main            # local bare repo only
  echo "$CANONICAL_HTTPS" > "$HOME/.gstack-artifacts-remote.txt"; chmod 600 "$HOME/.gstack-artifacts-remote.txt"
  # setup-gbrain Step 7: `gstack-config set artifacts_sync_mode full` (user picked "Yes, full sync")
  rec C10-sync-mode "$B/gstack-config" set artifacts_sync_mode full
  # setup-gbrain Step 7 (local stdio): `GBRAIN_DATABASE_URL= DATABASE_URL= ~/.claude/skills/gstack/bin/gstack-gbrain-source-wireup --strict`
  cd "$REPO" || die "cd $REPO"
  rec C11-wireup env GBRAIN_DATABASE_URL= DATABASE_URL= "$B/gstack-gbrain-source-wireup" --strict
  rec C12-sources-list gbrain sources list --json
  # ===== setup-gbrain Step 8: "## GBrain Configuration" block in the repo root CLAUDE.md (file did not exist)
  cat > "$REPO/CLAUDE.md" <<EOF
## GBrain Configuration (configured by /setup-gbrain)
- Mode: local-stdio
- Engine: pglite
- Config file: ~/.gbrain/config.json (mode 0600)
- Setup date: $TODAY
- MCP registered: none
- Artifacts sync: full
- Current repo policy: read-write
EOF
  # ===== setup-gbrain Step 9: smoke test, run from the repo root as the skill does
  #   SMOKE_PAGE=$(mktemp "${TMPDIR:-/tmp}/gstack-gbrain-smoke.XXXXXX")
  recsh C13-smoke-test 'SLUG="setup-gbrain-smoke-test-$(date +%s)"
SMOKE_PAGE=$(mktemp "${TMPDIR:-/tmp}/gstack-gbrain-smoke.XXXXXX")
echo "Set up on $(date). Smoke test for /setup-gbrain." > "$SMOKE_PAGE"
gbrain put "$SLUG" < "$SMOKE_PAGE"; PUT_RC=$?
rm "$SMOKE_PAGE"
echo "PUT_RC=$PUT_RC SLUG=$SLUG"
[ "$PUT_RC" -eq 0 ] && gbrain search "smoke test" | grep -i "$SLUG"'
  # ===== setup-gbrain Step 9.5: trust policy (local -> personal)
  #   _POLICY=$(~/.claude/skills/gstack/bin/gstack-config get brain_trust_policy@$_HASH 2>/dev/null || echo unset)
  #   ~/.claude/skills/gstack/bin/gstack-config set brain_trust_policy@$_HASH personal
  recsh C14-trust-policy '_HASH=$("$B/gstack-config" endpoint-hash 2>/dev/null); echo "ENDPOINT_HASH: $_HASH"
_POLICY=$("$B/gstack-config" get "brain_trust_policy@$_HASH" 2>/dev/null || echo unset); echo "BRAIN_TRUST_POLICY: $_POLICY"
[ "$_HASH" = local ] && "$B/gstack-config" set "brain_trust_policy@$_HASH" personal && echo "set personal"'
  gitstatus C-setup
  # ===== setup-gbrain Step 10 -> user picks "Run /sync-gbrain now"
  # sync-gbrain Step 1 state probe: `~/.claude/skills/gstack/bin/gstack-gbrain-detect 2>/dev/null`
  rec C15-detect "$B/gstack-gbrain-detect"
  # sync-gbrain Step 2: `bun --no-env-file --config=/dev/null run ~/.claude/skills/gstack/bin/gstack-gbrain-sync.ts <user-args>`
  rec C16-sync-gbrain bun --no-env-file --config=/dev/null run "$B/gstack-gbrain-sync.ts"
  # sync-gbrain Step 4: capability check, then write the guidance block when status=ready
  rec C17-read-capability bun --no-env-file --config=/dev/null run "$B/gstack-gbrain-read-capability.ts"
  if grep -q '"status": *"ready"' "$LOGS/C17-read-capability.log"; then
    { echo; awk '/^## GBrain Search Guidance \(configured by \/sync-gbrain\)$/{f=1} f&&/^```$/{exit} f{print}' "$GSTACK_SRC/sync-gbrain/SKILL.md"; } >> "$REPO/CLAUDE.md"
    echo "guidance block appended to CLAUDE.md" > "$LOGS/C18-guidance.log"
  else
    echo "status not ready; guidance block NOT written" > "$LOGS/C18-guidance.log"
  fi
  rec C19-sources-list gbrain sources list --json
  gitstatus C
}

# ---------------------------------------------------------------------------
phase_D() {
  PHASE=D; guard
  cd "$REPO" || die "cd $REPO"
  # D1. plan-ceo-review Save Results block (scripts/resolvers/gbrain.ts generateGBrainSaveResults):
  #   "run `mkdir -p .gstack/tmp && mktemp .gstack/tmp/page.XXXXXX` at the repo root, write the page ...
  #    gbrain put "ceo-plans/<feature-slug>" < "<page-file>" && rm "<page-file>""
  local PAGE
  PAGE=$(mkdir -p .gstack/tmp && mktemp .gstack/tmp/page.XXXXXX) || die "mktemp for the Save Results page failed"
  cat > "$PAGE" <<EOF
---
title: "CEO Plan: $S_PUT billing retries"
tags: [ceo-plan, $S_PUT-billing-retries]
---
# CEO Plan: $S_PUT billing retries

Scope decision: $S_PUT retries move from the request path to a durable queue.
Accepted: idempotency keys persisted before every charge attempt.
EOF
  rec D1a-mid-save-git-status git status --short --untracked-files=all
  recsh D1b-gbrain-put "gbrain put \"ceo-plans/$S_PUT-billing-retries\" < \"$PAGE\" && rm \"$PAGE\""
  # "Read the saved page back from the same working directory"
  rec D1c-gbrain-get gbrain get "ceo-plans/$S_PUT-billing-retries"
  # D2. plan-ceo-review 0H: CEO plan file in $GSTACK_STATE_ROOT/projects/$SLUG/ceo-plans/{date}-{feature-slug}.md
  recsh D2a-ceo-plans-dir 'SLUG=$("$B/gstack-slug" --get SLUG 2>/dev/null)
GSTACK_STATE_ROOT=$("$B/gstack-paths" --get GSTACK_STATE_ROOT); : "${GSTACK_STATE_ROOT:?gstack-paths failed}"
CEO_PLANS="$GSTACK_STATE_ROOT/projects/$SLUG/ceo-plans"
mkdir -p "$CEO_PLANS"
echo "CEO_PLANS=$CEO_PLANS"'
  local CEO_PLANS
  CEO_PLANS=$(sed -n 's/^CEO_PLANS=//p' "$LOGS/D2a-ceo-plans-dir.log")
  if [ -n "$CEO_PLANS" ] && [ -d "$CEO_PLANS" ]; then
    cat > "$CEO_PLANS/$TODAY-$S_CEOFILE-refund-flow.md" <<EOF
---
status: ACTIVE
---
# CEO Plan: $S_CEOFILE refund flow
Generated by /plan-ceo-review on $TODAY
Branch: main | Mode: SELECTIVE EXPANSION
Repo: acme/acme-app

## Plan under review
Working plan -- complete text in chat; not persisted

## Vision

### 10x Check
$S_CEOFILE refunds settle in one click instead of a support ticket.

## Scope Decisions

| # | Proposal | Effort | Decision | Rationale |
|---|----------|--------|----------|-----------|
| 1 | $S_CEOFILE partial refunds | M | ACCEPTED | most requested |

## Accepted Scope (added to this plan)
- $S_CEOFILE partial refunds

## Deferred to TODOS.md
- None

## Reviewer Concerns
- None
EOF
    recsh D2b-ceo-plan-file "ls -la \"$CEO_PLANS\""
  else
    finding ceo_plans_dir_unresolved "gstack-slug/gstack-paths gave no CEO plans dir; the CEO plan file was not written"
  fi
  # D3. learning, scripts/resolvers/learnings.ts:
  #   gstack-learnings-log '{"skill":"...","type":"TYPE","key":"SHORT_KEY","insight":"DESCRIPTION","confidence":N,"source":"SOURCE","files":[...]}'
  rec D3-learning "$B/gstack-learnings-log" "{\"skill\":\"review\",\"type\":\"pitfall\",\"key\":\"$S_LEARN-webhook-retry\",\"insight\":\"$S_LEARN: webhook retries double charge unless the idempotency key is stored before the charge call\",\"confidence\":8,\"source\":\"observed\",\"files\":[\"src/billing.ts\"]}"
  # D4. decision, CLAUDE.md "Capture a DURABLE decision":
  #   bin/gstack-decision-log '{"decision":"...","rationale":"...","scope":"repo|branch|issue","source":"user|skill|agent","confidence":1-10}'
  rec D4-decision "$B/gstack-decision-log" "{\"decision\":\"$S_DECIDE: cap charge retries at 3 attempts with exponential backoff\",\"rationale\":\"$S_DECIDE keeps duplicate charges bounded and matches the processor limits\",\"scope\":\"repo\",\"source\":\"user\",\"confidence\":9}"
  # D5. /retro Step 12 reserves RETRO_FILE, Step 13: "Read Step 12's reserved `RETRO_FILE`, then Write it"
  rec D5a-retro-history "$B/gstack-retro-metrics" --history --next "$TODAY"
  local RETRO_FILE
  RETRO_FILE=$(sed -n 's/^RETRO_FILE: //p' "$LOGS/D5a-retro-history.log" | head -1)
  if [ -n "$RETRO_FILE" ]; then
    cat > "$RETRO_FILE" <<EOF
{
  "date": "$TODAY",
  "window": "7d",
  "metrics": { "commits": 1, "contributors": 1, "prs_merged": 0, "insertions": 20, "deletions": 0, "net_loc": 20, "test_loc": 0, "test_ratio": 0, "active_days": 1, "sessions": 1, "deep_sessions": 0, "avg_session_minutes": 30, "loc_per_session_hour": 40, "feat_pct": 1, "fix_pct": 0, "peak_hour": 18, "ai_assisted_commits": 1 },
  "authors": { "Acme Dev": { "commits": 1, "insertions": 20, "deletions": 0, "test_ratio": 0, "top_area": "src/" } },
  "streak_days": 1,
  "user_streak_days": 1,
  "tweetable": "Week of $TODAY: 1 commit, 20 LOC, $S_RETRO retro baseline",
  "recommendations": [ { "category": "testing", "text": "$S_RETRO: add tests for the charge retry backoff in src/billing.ts" } ]
}
EOF
    recsh D5b-retro-file "cat \"$RETRO_FILE\""
  else
    finding retro_file_not_reserved "gstack-retro-metrics --history --next printed no RETRO_FILE; the retro snapshot was not written"
  fi
  # D6. /context-save Step 2: body in a private temp file, then
  #   ~/.claude/skills/gstack/bin/gstack-context-checkpoint save --body-file "<the FILE path printed above>"
  local BODY
  BODY=$(mktemp "$TMPDIR/ckpt-body.XXXXXX") || die "mktemp for the checkpoint body failed"
  cat > "$BODY" <<EOF
## Working on: $S_CKPT refund export

### Active Decisions
- $S_CKPT export writes CSV per merchant, nightly.

### Reversals / Do-Not-Repeat
- None.

### Open Promises / Next Step
1. Open. Add $S_CKPT exporter in src/invoice.ts (path read)

### Workspace
- Branch: \`main\`
- Key files: \`src/invoice.ts\`
EOF
  rec D6-checkpoint-save "$B/gstack-context-checkpoint" save --body-file "$BODY"
  rm -f "$BODY"
  recsh D7-state-tree 'cd "$GSTACK_HOME" && find . -path ./.git -prune -o -type f -print | sort'
  gitstatus D
}

# ---------------------------------------------------------------------------
phase_E() {
  PHASE=E; guard
  cd "$REPO" || die "cd $REPO"
  # /sync-gbrain again after the working session (code + memory + brain-sync stages)
  rec E1-sync-gbrain bun --no-env-file --config=/dev/null run "$B/gstack-gbrain-sync.ts"
  rec E2-read-capability bun --no-env-file --config=/dev/null run "$B/gstack-gbrain-read-capability.ts"
  rec E3-sources-list gbrain sources list --json
  recsh E4-artifacts-repo 'echo "== GSTACK_HOME HEAD"; git -C "$GSTACK_HOME" log --oneline -5; echo "== tracked"; git -C "$GSTACK_HOME" ls-files; echo "== bare remote"; git -C "$BARE_ARTIFACTS" log --oneline -5 main; echo "== brain worktree HEAD"; git -C "$HOME/.gstack-brain-worktree" log --oneline -1; ls -R "$HOME/.gstack-brain-worktree" | head -40; echo "== status file"; cat "$GSTACK_HOME/.brain-sync-status.json" 2>/dev/null; echo; echo "== queue"; ls "$GSTACK_HOME/.brain-queue.d" 2>/dev/null'
  rec E5-brain-sync-status "$B/gstack-brain-sync" --status
  # Where does each item live in gbrain? Search every registered source, scoped, from a neutral cwd.
  local ids s id
  ids=$(gbrain sources list --json 2>/dev/null | bun --no-env-file --config="$GSTACK_BUN_CONFIG" -e 'const j=JSON.parse(await Bun.stdin.text());console.log((j.sources||j).map(s=>s.id).join(" "))' 2>/dev/null)
  echo "source ids: $ids" > "$LOGS/E6-source-ids.log"
  cd "$TMPDIR" || die "cd $TMPDIR"
  for s in $SENTINELS; do for id in $ids; do rec "E7-locate-$s-in-$id" gbrain search "$s" --source "$id"; done; done
  gitstatus E
}

# ---------------------------------------------------------------------------
# F (repo root) and G (second worktree, outside dir): the next session reads memory back.
phase_read() {
  PHASE=$1; guard
  local LOCS loc L DIR SLUG s slug sk
  if [ "$PHASE" = G ]; then
    ( cd "$REPO" && rec G0-worktree-add git worktree add "$WT2" -b conductor/wt2 )
    mkdir -p "$OUTSIDE"
    LOCS="wt2:$WT2 outside:$OUTSIDE"
  else
    LOCS="root:$REPO"
  fi
  for loc in $LOCS; do
    L=${loc%%:*}; DIR=${loc#*:}
    cd "$DIR" || die "cd $DIR"
    SLUG=$("$B/gstack-slug" --get SLUG 2>/dev/null)
    echo "SLUG=$SLUG pin=$(cat .gbrain-source 2>/dev/null || echo none)" > "$LOGS/$PHASE-$L-00-context.log"
    for s in $SENTINELS; do
      # R1 Brain Context Load block (scripts/resolvers/gbrain.ts): `gbrain search "<keywords>"`,
      #    "Read the top 3 results with" gbrain get
      rec "$PHASE-$L-R1-search-$s" gbrain search "$s"
      # result lines: "[score] [source-id] slug -- snippet"
      for slug in $(sed -nE 's/^\[[0-9.]+\] (\[[^]]*\] )?([^ ]+).*/\2/p' "$LOGS/$PHASE-$L-R1-search-$s.log" | head -3); do
        rec "$PHASE-$L-R1-get-$s-$(echo "$slug" | tr '/' '_')" gbrain get "$slug"
      done
      # R3 CLAUDE.md "Resurface active decisions": bin/gstack-decision-search --semantic --query
      rec "$PHASE-$L-R3-decision-search-$s" "$B/gstack-decision-search" --semantic --query "$s"
      # R4 sync-gbrain guidance: `gbrain search "<terms>" --source gstack-artifacts-<user>`
      rec "$PHASE-$L-R4-artifacts-search-$s" gbrain search "$s" --source "$ARTIFACTS_ID"
      # R5 context-restore Step T3 brain tier: gbrain search "<topic>" (same command as R1)
      rec "$PHASE-$L-R5-restore-brain-$s" gbrain search "$s"
    done
    # R2 gate, bin/gstack-skill-start line 476:
    #   _GBRAIN_REPO_TIER=$(printf '%s\n' "$(git config --get remote.origin.url 2>/dev/null)" | "$_BIN/gstack-gbrain-repo-policy" get --batch 2>/dev/null) || _GBRAIN_REPO_TIER=deny
    recsh "$PHASE-$L-R2gate-skill-start-tier" 'T=$(printf "%s\n" "$(git config --get remote.origin.url 2>/dev/null)" | "$B/gstack-gbrain-repo-policy" get --batch); rc=$?; echo "policy get --batch rc=$rc out=[$T]"; [ $rc -eq 0 ] || T=deny; case "$T" in none) T=unset;; read-write|read-only|deny) ;; *) T=deny;; esac; echo "_GBRAIN_REPO_TIER=$T"; [ "$T" != deny ] && echo "skill-start WOULD call gstack-brain-context-load" || echo "skill-start SKIPS gstack-brain-context-load (deny)"'
    # R2 bin/gstack-skill-start line 505, stdout only, default 500 ms budget:
    #   bun --no-env-file --config="${GSTACK_BUN_CONFIG:-/dev/null}" "$_BIN/gstack-brain-context-load.ts" \
    #     --skill-file "$_CTX_SKILL_FILE" --skill "$SKILL_NAME" --repo "${SLUG:-unknown}" 2>/dev/null
    for sk in plan-ceo-review office-hours retro design-consultation design-shotgun; do
      recsh "$PHASE-$L-R2-context-load-$sk" "bun --no-env-file --config=\"$GSTACK_BUN_CONFIG\" \"$B/gstack-brain-context-load.ts\" --skill-file \"$B/../$sk/SKILL.md\" --skill $sk --repo \"${SLUG:-unknown}\" 2>/dev/null"
      # diagnostic only: same call with --explain on stderr
      recsh "$PHASE-$L-R2diag-context-load-$sk" "bun --no-env-file --config=\"$GSTACK_BUN_CONFIG\" \"$B/gstack-brain-context-load.ts\" --skill-file \"$B/../$sk/SKILL.md\" --skill $sk --repo \"${SLUG:-unknown}\" --explain"
    done
    # R6 context-restore Step 1 (file tier): `~/.claude/skills/gstack/bin/gstack-context-checkpoint restore`
    rec "$PHASE-$L-R6-checkpoint-restore" "$B/gstack-context-checkpoint" restore
  done
  gitstatus "$PHASE"
}

# ---------------------------------------------------------------------------
# X: DIAGNOSTICS ONLY, run after F and G were recorded. Not part of the
# recommended path; explains why readers missed items and tests the remedy the
# brain-sync error message prints.
phase_X() {
  PHASE=X; guard
  cd "$REPO" || die "cd $REPO"
  local SLUG s lslug
  SLUG=$("$B/gstack-slug" --get SLUG 2>/dev/null)
  # X1 context-load with a 30 s gbrain budget instead of the 500 ms default
  recsh X1-context-load-plan-ceo-review-30s "GSTACK_BRAIN_TIMEOUT_MS=30000 bun --no-env-file --config=\"$GSTACK_BUN_CONFIG\" \"$B/gstack-brain-context-load.ts\" --skill-file \"$B/../plan-ceo-review/SKILL.md\" --skill plan-ceo-review --repo \"${SLUG:-unknown}\" --explain"
  # X2 how the learning page was attributed by memory ingest (slug taken from the E7 searches)
  lslug=$(cat "$LOGS"/E7-locate-"$S_LEARN"-in-*.log 2>/dev/null | sed -nE 's/^\[[0-9.]+\] (\[[^]]*\] )?(learnings\/[^ ]+).*/\2/p' | head -1)
  if [ -n "$lslug" ]; then rec X2-learning-page gbrain get "$lslug"; else echo "no learnings/ page found by E7" > "$LOGS/X2-learning-page.log"; fi
  # X3 the advance-only managed-marker comparison, raw inputs (read-only)
  recsh X3-advance-only-path-forms 'echo "brain worktree gitdir (git rev-parse --absolute-git-dir): $(git -C "$HOME/.gstack-brain-worktree" rev-parse --absolute-git-dir 2>&1)"; echo "GSTACK_HOME/.git (pwd -P): $(cd "$GSTACK_HOME/.git" 2>/dev/null && pwd -P)"; echo "user repo toplevel (git rev-parse --show-toplevel): $(git -C "$REPO" rev-parse --show-toplevel)"; echo "user repo (pwd -P): $(cd "$REPO" && pwd -P)"'
  # X4 the remedy printed by the brain-sync stage: gbrain sync --source <artifacts>
  cd "$TMPDIR" || die "cd $TMPDIR"
  rec X4a-remedy-gbrain-sync-artifacts gbrain sync --source "$ARTIFACTS_ID"
  rec X4b-sources-list gbrain sources list --json
  rec X4c-artifacts-search-quillfrond gbrain search "$S_CEOFILE" --source "$ARTIFACTS_ID"
  # X5 full wireup again (setup-gbrain Step 7 command), then search the artifacts source
  rec X5a-wireup-full-again env GBRAIN_DATABASE_URL= DATABASE_URL= "$B/gstack-gbrain-source-wireup" --strict
  rec X5b-sources-list gbrain sources list --json
  for s in $SENTINELS; do rec "X5c-artifacts-search-$s" gbrain search "$s" --source "$ARTIFACTS_ID"; done
  cd "$REPO" || die "cd $REPO"
  for s in $SENTINELS; do rec "X5d-root-search-$s" gbrain search "$s"; done
  gitstatus X
}

# ---------------------------------------------------------------------------
phase_final() {
  PHASE=final; guard
  gitstatus final
  if [ -n "$ORIG_HOME" ]; then
    # read-only: files under the real ~/.gstack or ~/.gbrain newer than the run start.
    # Other sessions on a developer machine can write there too, so this is recorded, not enforced.
    recsh Z1-real-dirs-newer "find \"$ORIG_HOME/.gstack\" \"$ORIG_HOME/.gbrain\" -maxdepth 3 -newer \"$LOGS/START-MARKER\" 2>/dev/null | head -40"
  fi
  recsh Z2-network-attempts 'cat "$LOGS/NETWORK-ATTEMPTS.log" 2>/dev/null || echo "no tripwire hits"'
  recsh Z3-gstack-checkout-clean 'git -C "$GSTACK_SRC" status --short | head -40'
}

# ---------------------------------------------------------------------------
# Report: RESULT.md + result.json from the logs
# ---------------------------------------------------------------------------
cat > "$HARNESS/report.ts" <<'TS'
import { readFileSync, readdirSync, existsSync, writeFileSync } from "node:fs";
import { join } from "node:path";
const env = process.env;
const LOGS = env.E2E_LOGS!, OUT = env.E2E_OUT!;
const ARTIFACTS_ID = env.E2E_ARTIFACTS_ID!;
const files = readdirSync(LOGS);
const HEADER = /^# (phase:|cwd:|cmd:|sh:|  |exit=)/;
const body = (f: string) => existsSync(join(LOGS, f))
  ? readFileSync(join(LOGS, f), "utf8").replace(/\r/g, "").split("\n").filter((l) => !HEADER.test(l))
  : [];
const KINDS = [
  { key: "ceo_plan_put", label: "CEO plan via gbrain put", s: "zorblaxput", list: /zorblaxput/ },
  { key: "ceo_plan_file", label: "CEO plan file", s: "quillfrond", list: /quillfrond/ },
  { key: "learning", label: "Learning", s: "marmotrix", list: /learnings\.jsonl/ },
  { key: "decision", label: "Decision", s: "veltranox", list: /decisions/ },
  { key: "retro", label: "Retro snapshot", s: "crumhollow", list: /\d{4}-\d{2}-\d{2}-\d+\.json/ },
  { key: "checkpoint", label: "Context-save checkpoint", s: "tasselwyrm", list: /tasselwyrm|checkpoints\// },
];
const LOCS = [
  { key: "root", label: "Repo root (pinned)", phase: "F" },
  { key: "wt2", label: "Second worktree (Conductor style, unpinned)", phase: "G" },
  { key: "outside", label: "Outside the repo", phase: "G" },
];
const READERS = ["R1", "R2", "R3", "R4", "R5", "R6"];
const GBRAIN_READERS = ["R1", "R2", "R4", "R5"];
const LISTING = /^- \S+ — \S+$/; // "- 2026-12-19 — <file name>" lines of gstack-brain-context-load
function cell(reader: string, p: string, kind: (typeof KINDS)[number]): "FOUND" | "LISTED" | "MISSING" {
  const s = kind.s;
  let lines: string[] = [];
  if (reader === "R1") {
    lines = body(`${p}-R1-search-${s}.log`);
    for (const f of files) if (f.startsWith(`${p}-R1-get-${s}-`)) lines = lines.concat(body(f));
  } else if (reader === "R2") {
    for (const f of files) if (f.startsWith(`${p}-R2-context-load-`)) lines = lines.concat(body(f));
    const content = lines.filter((l) => !LISTING.test(l.trim()));
    if (content.some((l) => l.includes(s))) return "FOUND";
    return lines.some((l) => LISTING.test(l.trim()) && kind.list.test(l)) ? "LISTED" : "MISSING";
  } else if (reader === "R3") lines = body(`${p}-R3-decision-search-${s}.log`);
  else if (reader === "R4") lines = body(`${p}-R4-artifacts-search-${s}.log`);
  else if (reader === "R5") lines = body(`${p}-R5-restore-brain-${s}.log`);
  else if (reader === "R6") lines = body(`${p}-R6-checkpoint-restore.log`).filter((l) => !/^  - /.test(l));
  return lines.some((l) => l.includes(s)) ? "FOUND" : "MISSING";
}
const matrix: Record<string, Record<string, Record<string, string>>> = {};
for (const loc of LOCS) {
  matrix[loc.key] = {};
  const p = `${loc.phase}-${loc.key}`;
  for (const k of KINDS) {
    matrix[loc.key][k.key] = {};
    for (const r of READERS) matrix[loc.key][k.key][r] = cell(r, p, k);
  }
}
const foundBy = (loc: string, readers: string[]) =>
  KINDS.filter((k) => readers.some((r) => matrix[loc][k.key][r] === "FOUND")).length;
const sourcesFrom = (f: string) => {
  try {
    const j = JSON.parse(body(f).join("\n"));
    return ((j.sources || j) as any[]).map((s) => ({ id: s.id, page_count: s.page_count }));
  } catch { return null; }
};
const pageCount = (f: string) => {
  const s = sourcesFrom(f);
  const a = s && s.find((x) => x.id === ARTIFACTS_ID);
  return a ? a.page_count : null;
};
const leaked: string[] = [];
for (const [f, prefix] of [["H-after-final-repo.log", ""], ["H-after-final-wt2.log", "wt2:"]] as const) {
  for (const l of body(f)) {
    const m = l.match(/^\?\? (.+)$/);
    // CLAUDE.md is written by this harness (setup-gbrain Step 8 and the /sync-gbrain guidance block)
    if (m && !(prefix === "" && m[1] === "CLAUDE.md")) leaked.push(prefix + m[1]);
  }
}
const gate: Record<string, string> = {};
for (const loc of LOCS) {
  const t = body(`${loc.phase}-${loc.key}-R2gate-skill-start-tier.log`).find((l) => l.startsWith("_GBRAIN_REPO_TIER="));
  gate[loc.key] = t ? t.slice("_GBRAIN_REPO_TIER=".length) : "unknown";
}
const findings = existsSync(env.E2E_FINDINGS!)
  ? readFileSync(env.E2E_FINDINGS!, "utf8").split("\n").filter(Boolean).map((l) => {
      const i = l.indexOf("\t"); return { id: l.slice(0, i), detail: l.slice(i + 1) };
    })
  : [];
const realNewer = body("Z1-real-dirs-newer.log").filter((l) => l.trim()).length;
const tripwire = body("Z2-network-attempts.log").filter((l) => l.includes("BLOCKED"));
const dirty = body("Z3-gstack-checkout-clean.log").filter((l) => l.trim());
const gbrainVersion = (body("00-gbrain-version.log")[0] || "").replace(/^gbrain\s+/, "").trim();
const result = {
  os: env.E2E_OS,
  gstack_sha: (body("00-gstack-sha.log")[0] || "").trim(),
  gbrain_version: gbrainVersion,
  found_from_root: foundBy("root", GBRAIN_READERS),
  total: KINDS.length,
  leaked_files: leaked,
  artifacts_page_count: pageCount("E3-sources-list.log"),
  found_from_root_any_reader: foundBy("root", READERS),
  found_from_wt2: foundBy("wt2", GBRAIN_READERS),
  found_from_outside: foundBy("outside", GBRAIN_READERS),
  artifacts_page_count_after_remedy: pageCount("X4b-sources-list.log"),
  artifacts_page_count_after_rewire: pageCount("X5b-sources-list.log"),
  sources_after_session: sourcesFrom("E3-sources-list.log"),
  skill_start_tier: gate,
  env_findings: findings,
  network_tripwire_hits: tripwire.length,
  real_state_files_newer_than_start: realNewer,
  gstack_checkout_changes: dirty,
  isolation_guard: "PASS",
  matrix,
};
writeFileSync(join(OUT, "result.json"), JSON.stringify(result, null, 2) + "\n");
const show = (v: string) => (v === "LISTED" ? "MISSING*" : v);
let md = `# gstack + gbrain memory roundtrip (recommended local PGLite path)\n\n`;
md += `OS: ${result.os}. gstack: ${result.gstack_sha}. gbrain: ${result.gbrain_version}. Run date: ${env.E2E_TODAY}.\n\n`;
md += `**Found through gbrain from the repo root: ${result.found_from_root}/${result.total}** `;
md += `(any reader, file tiers included: ${result.found_from_root_any_reader}/${result.total}; `;
md += `second worktree ${result.found_from_wt2}/${result.total}; outside ${result.found_from_outside}/${result.total}).\n\n`;
md += `Sentinels: zorblaxput (CEO plan via gbrain put), quillfrond (CEO plan file), marmotrix (learning), veltranox (decision), crumhollow (retro snapshot), tasselwyrm (checkpoint).\n\n`;
md += `Readers. R1: Brain Context Load block, \`gbrain search "<word>"\` then \`gbrain get\` on the top 3 slugs. `;
md += `R2: bin/gstack-brain-context-load.ts called as gstack-skill-start calls it, for plan-ceo-review, office-hours, retro, design-consultation and design-shotgun (default 500 ms budget). `;
md += `R3: \`gstack-decision-search --semantic --query\`. R4: /sync-gbrain guidance, \`gbrain search "<word>" --source ${ARTIFACTS_ID}\`. `;
md += `R5: context-restore brain tier (same command as R1, no get). R6: context-restore file tier, \`gstack-context-checkpoint restore\`. `;
md += `R1, R2, R4 and R5 go through gbrain; R3 and R6 read files directly.\n\n`;
md += `FOUND: the sentinel is in the reader output. MISSING: it is not. MISSING*: only the file name was listed, not its content.\n\n`;
for (const loc of LOCS) {
  md += `## ${loc.label}\n\nskill-start tier: ${gate[loc.key]}${gate[loc.key] === "deny" ? " (in a real session R2 does not run here; the R2 column is the direct call)" : ""}\n\n`;
  md += `| Memory | ${READERS.join(" | ")} |\n|---|${READERS.map(() => "---").join("|")}|\n`;
  for (const k of KINDS) md += `| ${k.label} | ${READERS.map((r) => show(matrix[loc.key][k.key][r])).join(" | ")} |\n`;
  md += `\n`;
}
md += `## Facts\n\n`;
md += `Artifacts source ${ARTIFACTS_ID} page count after the post-session /sync-gbrain: ${result.artifacts_page_count}; after the printed remedy \`gbrain sync --source\`: ${result.artifacts_page_count_after_remedy}; after a full wireup rerun (diagnostic X5): ${result.artifacts_page_count_after_rewire}.\n\n`;
md += `Files left untracked in the user repo by gstack or gbrain: ${leaked.length ? leaked.map((f) => "`" + f + "`").join(", ") : "none"}.\n\n`;
md += `Environment findings: ${findings.length ? findings.map((f) => `${f.id} (${f.detail})`).join("; ") : "none"}.\n\n`;
md += `Isolation: guard PASS before every phase; network tripwire hits: ${tripwire.length}; files under the real ~/.gstack or ~/.gbrain newer than the run start: ${realNewer} (recorded, other sessions may write there); gstack checkout changes: ${dirty.length ? dirty.join(", ") : "none"}.\n\n`;
md += `Not covered: gstack-artifacts-init (emulated with a local bare repo), agent-written content (written from the templates, no model ran), MCP, autopilot, transcripts, embeddings (off, so all search is keyword search). Raw output: logs/, one file per command.\n`;
writeFileSync(join(OUT, "RESULT.md"), md);
console.log(md);
TS

report() {
  PHASE=report
  local os
  case "${RUNNER_OS:-}" in
    "") case "$(uname -s)" in Linux) os=Linux ;; Darwin) os=macOS ;; MINGW*|MSYS*|CYGWIN*) os=Windows ;; *) os=$(uname -s) ;; esac ;;
    *) os=$RUNNER_OS ;;
  esac
  os="$os ($(uname -sr))"
  E2E_LOGS=$(native "$LOGS") E2E_OUT="$SB_NATIVE" E2E_FINDINGS=$(native "$FINDINGS") \
  E2E_ARTIFACTS_ID="$ARTIFACTS_ID" E2E_OS="$os" E2E_TODAY="$TODAY" \
    bun --no-env-file --config="$GSTACK_BUN_CONFIG" "$(native "$HARNESS/report.ts")" || die "report generation failed"
}

# ---------------------------------------------------------------------------
echo "sandbox: $SB"
echo "gstack:  $GSTACK_SRC"
echo "gbrain:  $GBRAIN_BIN"
phase_preflight
phase_A
phase_B
phase_C
phase_D
phase_E
phase_read F
phase_read G
phase_X
phase_final
report
echo "RESULT: $SB/RESULT.md"
echo "JSON:   $SB/result.json"
exit 0
