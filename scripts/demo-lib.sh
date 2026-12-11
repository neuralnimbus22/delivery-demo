# Shared helpers for the justfile recipes. Sourced by every recipe, never run directly.
# Configuration values arrive as environment variables exported by the justfile (`set export`).
#
# Sections:
#   Output            ok / doing / warn / bad / die / info / show / run / quiet / next / plain
#   Guided demo       browse / pause / step / wait_for / open_watch_window
#   Port-forwards     port_forward / stop_port_forward / port_forward_running / ensure_port_forward
#   Kubernetes        watch_pods
#   GitHub            live_prs / resolve_number
#   This demo         the pull request, its checks, what dev and prod run, worktrees, preflight

set -euo pipefail

if [[ -t 1 ]]; then
  GREEN=$'\033[32m'; RED=$'\033[31m'; YELLOW=$'\033[33m'; BLUE=$'\033[34m'
  DIM=$'\033[2m'; BOLD=$'\033[1m'; RESET=$'\033[0m'
else
  GREEN=''; RED=''; YELLOW=''; BLUE=''; DIM=''; BOLD=''; RESET=''
fi

STATE_DIR="${STATE_DIR:-.demo-state}"
mkdir -p "$STATE_DIR"

# ===== Output ================================================================

ok()    { printf '%s✓%s %s\n' "$GREEN" "$RESET" "$*"; }
doing() { printf '%s→%s %s\n' "$BLUE" "$RESET" "$*"; }
warn()  { printf '%s!%s %s\n' "$YELLOW" "$RESET" "$*"; }
bad()   { printf '%s✗%s %s\n' "$RED" "$RESET" "$*"; }
die()   { bad "$*"; exit 1; }
info()  { printf '  %s\n' "$*"; }

# Print a command the way a terminal would, then run it. The audience sees real commands.
show()  { printf '%s$ %s%s\n' "$DIM" "$*" "$RESET"; }
run()   { show "$*"; "$@"; }

# Run a command quietly; print its output only if it fails.
quiet() {
  local out
  if ! out=$("$@" 2>&1); then
    printf '%s\n' "$out"
    return 1
  fi
}

# The cue that ends every step: what to show next, where, and how long to wait.
# Inside `just start` (GUIDED=1) the next step runs by itself, so the " Then: just ..." hint is dropped.
next() {
  local msg="$*"
  [[ "${GUIDED:-0}" == "1" ]] && msg="${msg%% Then: just*}"
  printf '\n%s→ Next:%s %s\n' "$BOLD" "$RESET" "$msg"
}

# Strip colour codes from CLI output so it can be matched with grep.
plain() { sed -e $'s/\033\\[[0-9;]*m//g'; }

# ===== Guided demo ===========================================================

# Open a URL in the default browser. NO_BROWSER=1 only prints it (unattended test runs).
browse() {
  info "Opening $1"
  [[ -n "${NO_BROWSER:-}" ]] || open "$1" >/dev/null 2>&1 || true
}

# Between steps of the guided demo: wait for Enter, unless AUTO=1.
# Reads /dev/tty so it still works when output is piped.
pause() {
  [[ "${AUTO:-0}" == "1" ]] && return 0
  printf '\n%s⏎  Press Enter to %s%s (Ctrl-C to stop) ' "$BOLD" "$1" "$RESET"
  read -r _ </dev/tty || true
}

# A numbered heading for each step of the guided demo.
step() { printf '\n%s%s[%s] %s%s\n' "$BOLD" "$BLUE" "$1" "$2" "$RESET"; }

# Wait until a check passes, saying what is being waited on. The status command prints the
# current state; a new line is printed only when it changes, so a slow step never looks hung.
#   wait_for <timeout-seconds> <failure message> <check command> [status command]
wait_for() {
  local timeout=$1 failure=$2 check=$3 status=${4:-} start=$SECONDS last="" msg
  until $check >/dev/null 2>&1; do
    if [[ -n "$status" ]]; then
      msg=$($status 2>/dev/null || true)
      [[ -n "$msg" && "$msg" != "$last" ]] && { doing "$msg"; last=$msg; }
    fi
    (( SECONDS - start > timeout )) && die "$failure"
    sleep 3
  done
}

# Open `just watch` in a new terminal window, unless a watch is already running.
# macOS asks for automation permission the first time.
open_watch_window() {
  local pattern="${WATCH_PATTERN:-kubectl get pods -A --watch-only}"
  if pgrep -f "$pattern" >/dev/null 2>&1; then
    ok "Watch window is already running"
    return 0
  fi
  local cmd="cd '$PWD' && clear && just watch"
  case "${TERM_PROGRAM:-}" in
    Apple_Terminal)
      osascript -e "tell application \"Terminal\" to do script \"$cmd\"" >/dev/null 2>&1 \
        && { ok "Opened the watch in a new Terminal window"; return 0; } ;;
    iTerm.app)
      osascript -e "tell application \"iTerm\" to create window with default profile command \"/bin/zsh -lc \\\"$cmd\\\"\"" >/dev/null 2>&1 \
        && { ok "Opened the watch in a new iTerm window"; return 0; } ;;
  esac
  warn "Open a second terminal in this folder and run: just watch"
}

# ===== Port-forwards =========================================================

# Start a kubectl port-forward in the background, replacing any earlier one on the same port.
# The process ID and log live in STATE_DIR, so `just reset` can stop it.
#   port_forward <name> <namespace> <service> <local-port> <remote-port>
port_forward() {
  local name=$1 ns=$2 svc=$3 lport=$4 rport=$5 holder
  stop_port_forward "$name"
  holder=$(lsof -ti "tcp:$lport" -sTCP:LISTEN 2>/dev/null || true)
  if [[ -n "$holder" ]]; then
    if ps -o command= -p "$holder" | grep -q 'kubectl.*port-forward'; then
      kill "$holder" 2>/dev/null || true; sleep 1
    else
      die "Port $lport is in use by another program. Free it, then rerun this step."
    fi
  fi
  show "kubectl -n $ns port-forward svc/$svc $lport:$rport &"
  nohup kubectl --context "$KUBE_CONTEXT" -n "$ns" port-forward "svc/$svc" "$lport:$rport" > "$STATE_DIR/pf-$name.log" 2>&1 &
  echo $! > "$STATE_DIR/pf-$name.pid"
  for _ in $(seq 1 20); do
    lsof -ti "tcp:$lport" -sTCP:LISTEN >/dev/null 2>&1 && return 0
    sleep 0.5
  done
  cat "$STATE_DIR/pf-$name.log"
  die "Port-forward to $svc in $ns did not start (log above)."
}

stop_port_forward() {
  local pidfile="$STATE_DIR/pf-$1.pid"
  if [[ -s "$pidfile" ]]; then
    kill "$(cat "$pidfile")" 2>/dev/null || true
    rm -f "$pidfile"
  fi
}

port_forward_running() {
  local pidfile="$STATE_DIR/pf-$1.pid"
  [[ -s "$pidfile" ]] && kill -0 "$(cat "$pidfile")" 2>/dev/null
}

# A port-forward can outlive the pod it points at and silently stop working.
# Check with a real request, and restart it if the check fails.
#   ensure_port_forward <name> <namespace> <service> <local-port> <remote-port> <health-url>
ensure_port_forward() {
  local name=$1 url=$6
  if port_forward_running "$name" && curl -sk -m 3 -o /dev/null "$url"; then return 0; fi
  port_forward "$@"
}

# ===== Kubernetes ============================================================

# Stream every pod the demo touches, one line per status change:
#   time  namespace  pod  status  role
# WATCH_NS_REGEX  namespaces to show (awk regex)
# WATCH_ROLES     "regex=label;regex=label" mapping a namespace to the role in the last column
# Uses JSON + jq because `-o custom-columns` breaks with `--output-watch-events`.
watch_pods() {
  kubectl --context "$KUBE_CONTEXT" get pods -A --watch-only --output-watch-events -o json 2>/dev/null \
  | jq -r --unbuffered '
      .type as $t | .object
      | [ $t, .metadata.namespace, .metadata.name,
          (if $t == "DELETED" then "Deleted"
           elif .metadata.deletionTimestamp then "Terminating"
           else ([.status.containerStatuses[]?.state | (.waiting.reason // .terminated.reason // empty)] | first) // .status.phase
           end) ] | @tsv' \
  | awk -F'\t' -v nsre="${WATCH_NS_REGEX:-^$}" -v roles="${WATCH_ROLES:-}" \
        -v g="$GREEN" -v r="$RED" -v y="$YELLOW" -v d="$DIM" -v z="$RESET" '
      BEGIN { n = split(roles, rr, ";") }
      {
        ns=$2; name=$3; st=$4; role=""
        if (ns !~ nsre) next
        for (i = 1; i <= n; i++) { split(rr[i], kv, "="); if (ns ~ kv[1]) { role = kv[2]; break } }
        if (role == "") role = ns
        key = ns "/" name
        if (seen[key] == st) next
        seen[key] = st
        if (st == "Running" || st == "Completed" || st == "Succeeded") c = g
        else if (st ~ /Err|BackOff|Failed|Error/) c = r
        else if (st == "Terminating" || st == "Deleted") c = d
        else c = y
        cmd = "date +%H:%M:%S"; cmd | getline ts; close(cmd)
        printf "%s  %-12s %-48s %s%-18s%s %s%s%s\n", ts, ns, name, c, st, z, d, role, z
        fflush()
      }' || true
}

# ===== GitHub ================================================================

# Open pull requests the demo opened (those carrying LIVE_LABEL), newest first.
# Filters labels locally: GitHub's label search lags a few seconds behind new pull requests.
live_prs() {
  gh pr list --repo "$GH_REPO" --state open --json number,labels \
    --jq "[.[] | select(any(.labels[]; .name == \"$LIVE_LABEL\")) | .number] | .[]" 2>/dev/null || true
}

# The pull request a step should act on: the argument if given, else the last one the demo
# opened (saved in STATE_DIR/last), else the newest live pull request.
resolve_number() {
  local n="${1:-}"
  [[ -z "$n" && -s "$STATE_DIR/last" ]] && n=$(cat "$STATE_DIR/last")
  [[ -z "$n" ]] && n=$(live_prs | head -1)
  [[ -n "$n" ]] || die "No demo pull request yet. Run: just open"
  [[ "$n" =~ ^[0-9]+$ ]] || die "Expected a pull request number, got: $n"
  printf '%s' "$n"
}

# ===== This demo =============================================================

# Refuse to act on a pull request the demo did not open, so fallback material is never touched.
require_live() {
  local labels
  labels=$(gh pr view "$1" --repo "$GH_REPO" --json labels --jq '[.labels[].name] | join(" ")') \
    || die "Could not read pull request #$1 from GitHub."
  [[ " $labels " == *" $LIVE_LABEL "* ]] \
    || die "Pull request #$1 was not opened by just open. Act on it by hand if you mean to."
}

# `gh api` that prints nothing when the call fails (an error body is not an answer).
ghq() { local out; out=$(gh api "$@" 2>/dev/null) || return 0; printf '%s\n' "$out"; }

# The commit a pull request's branch points at (full SHA).
pr_head_sha() { gh pr view "$1" --repo "$GH_REPO" --json headRefOid --jq .headRefOid; }

# One check on a commit, newest run first: queued, in_progress, or its result
# (success, failure, cancelled ...). Empty while the check has not started.
check_state() {
  ghq "repos/$GH_REPO/commits/$1/check-runs" \
    --jq "[.check_runs[] | select(.name == \"$2\")] | sort_by(.started_at) | last
          | if . == null then \"\" elif .status == \"completed\" then .conclusion else .status end"
}

# True once a check has a result, whatever it is.
check_finished() {
  case "$(check_state "$1" "$2")" in
    ""|queued|in_progress|waiting|pending|requested) return 1 ;;
    *) return 0 ;;
  esac
}

# The Testkube run the gate started for a commit. The gate job prints the link as a notice.
gate_link() {
  local id
  id=$(ghq "repos/$GH_REPO/commits/$1/check-runs" \
    --jq '[.check_runs[] | select(.name == "testkube-gate")] | sort_by(.started_at) | last | .id // empty')
  [[ -n "$id" ]] || return 0
  ghq "repos/$GH_REPO/check-runs/$id/annotations" --jq '.[] | select(.annotation_level == "notice") | .message' \
    | grep -Eo 'https://app\.testkube\.io/[^ ]+' | head -1 || true
}

# The newest run of one workflow for a commit: "<status> <result> <url>", or empty.
run_for() {
  ghq "repos/$GH_REPO/actions/workflows/$1/runs?per_page=20" \
    --jq "[.workflow_runs[] | select(.head_sha == \"$2\")] | first
          | if . == null then \"\" else \"\(.status) \(.conclusion // \"-\") \(.html_url)\" end"
}

# What an environment runs: the full commit SHA from its /version page, or empty if it does not answer.
env_commit() { curl -fsS -m 4 "$1/version" 2>/dev/null | jq -r '.commit // empty' 2>/dev/null || true; }

# The commit the demo starts from (the demo-baseline branch).
baseline_sha() { git ls-remote "https://github.com/$GH_REPO" refs/heads/demo-baseline 2>/dev/null | cut -f1; }

# Make demo commits in a temporary worktree, so the presenter's own checkout is never touched.
# Sets WT to its path and removes it when the recipe ends.
start_worktree() {
  quiet git fetch --quiet origin
  WT=$(mktemp -d "${TMPDIR:-/tmp}/delivery-demo.XXXXXX")
  quiet git worktree add --detach "$WT" "$1"
  trap 'git worktree remove --force "$WT" >/dev/null 2>&1 || true' EXIT
}

# Argo CD's view of one application: "<health> <sync>", for example "Healthy Synced".
argocd_app_state() {
  kubectl --context "$KUBE_CONTEXT" -n argocd get applications.argoproj.io "$1" \
    -o jsonpath='{.status.health.status} {.status.sync.status}' 2>/dev/null || true
}

# The Argo CD UI on https://localhost:ARGOCD_PORT (no login prompt only if the cluster allows it).
argocd_ui() {
  ensure_port_forward argocd argocd argocd-server "$ARGOCD_PORT" 443 "https://localhost:$ARGOCD_PORT"
}

# Fast checks before the guided demo; `just doctor` is the full version.
preflight() {
  command -v gh >/dev/null || die "The GitHub CLI is missing. Run: brew bundle"
  gh auth status -h github.com >/dev/null 2>&1 || die "The GitHub CLI is not logged in. Run: gh auth login"
  [[ -z "$(live_prs | head -1)" ]] || die "A demo pull request from an earlier run is still open. Run: just reset"
  [[ -n "$(env_commit "$DEV_URL")" ]] || die "Dev does not answer at $DEV_URL. Run: just doctor"
  [[ -n "$(env_commit "$PROD_URL")" ]] || die "Prod does not answer at $PROD_URL. Run: just doctor"
  ok "Ready to start"
}
