# Demo commands for Corner Coffee, the software delivery demo.
#
#   just              show the plan and the command that runs it
#   just --list       list every command with its description
#   just menu         pick one step at a time
#
# Recipes wrap the steps in README.md ("The two demo changes") and the cluster in
# docs/cluster-setup.md. Shared shell helpers live in scripts/demo-lib.sh.
#
# Layering: each demo step is its own recipe (group 2). `just start delivery` runs those
# same recipes in order, with pauses, browser tabs and a watch window. AUTO=1 skips the
# pauses (and is the end-to-end test); GUIDED=1 tells a step it is running inside `start`.

set export := true
set shell := ["bash", "-euo", "pipefail", "-c"]

# ---------------------------------------------------------------------------
# Configuration. Every value a presenter might change lives here, with a comment.
# Never put tokens or passwords here: they go straight into the systems that use them.
# ---------------------------------------------------------------------------

# Demos `just start` accepts. This repository has one.
DEMOS := "delivery"

# Tools the demo needs; `doctor` checks each is on PATH. Keep in step with the Brewfile.
TOOLS := "just fzf jq gh git kubectl curl"

# The kubectl context of the cluster where dev, prod, Argo CD and the Testkube runner live.
# On the laptop this was built on, the home-lab cluster is the context named "default".
KUBE_CONTEXT := "default"

# Where a browser reaches the two environments: any node of the cluster, on the NodePorts
# set in deploy/overlays (prod 30080, dev 30081).
DEV_URL := "http://192.168.2.15:30081"
PROD_URL := "http://192.168.2.15:30080"

# The GitHub repository, and the branch the demo opens its pull request from.
GH_REPO := "neuralnimbus22/delivery-demo"
DEMO_BRANCH := "demo/todays-special"

# The branch `reset` uses to take today's special out of main again after a full run.
UNDO_BRANCH := "demo/regular-menu"

# Label put on every pull request the demo opens. `reset` closes only these,
# so other pull requests are never touched.
LIVE_LABEL := "demo-live"

# Testkube: the dashboard of the environment that holds the gate's workflow, the workflow,
# and the runner inside the cluster (the gate's DEMO_RUNNER variable in GitHub).
TK_DASHBOARD := "https://app.testkube.io/organization/SA-Demo/environment/default/dashboard"
WORKFLOW := "shop-e2e"
RUNNER := "testkube-runner"

# Local port for the Argo CD UI (kubectl port-forward to argocd-server).
ARGOCD_PORT := "8443"

# Pod watch: the two environments and the namespace where Testkube runs the test.
WATCH_NS_REGEX := "^(shop-dev|shop-prod|testkube)$"
WATCH_ROLES := "^shop-dev$=dev;^shop-prod$=prod;^testkube$=Testkube"

# Local, git-ignored folder for the last pull request opened and port-forward process IDs.
STATE_DIR := ".demo-state"

# ---------------------------------------------------------------------------

[private]
default: plan

# ===== 1. Start here =======================================================

# Show the demo, step by step, and the one command that runs it
[group('1. Start here')]
plan:
    #!/usr/bin/env bash
    source scripts/demo-lib.sh
    h() { printf '\n%s%s%s   %s%s%s\n' "$BOLD" "$1" "$RESET" "$BLUE" "$2" "$RESET"; }
    s() { printf '  %s%2s%s  %s\n' "$DIM" "$1" "$RESET" "$2"; }
    printf '%sOne demo. One command runs it, start to finish.%s\n' "$BOLD" "$RESET"

    h "Delivery demo: one change from a branch to prod, with a Testkube gate in the middle" "just start delivery"
    s 1 "Checks everything the demo needs, and opens prod as it is today"
    s 2 "Opens a watch in a new terminal window"
    s 3 "Opens the pull request that adds today's special (it hides the Order now button by mistake)"
    s 4 "Waits for the build, then for dev to run the change by itself (about 1 minute)"
    s 5 "Waits for the Testkube gate: it fails, and the merge is blocked"
    s 6 "Pushes the fix"
    s 7 "Waits for the new build in dev, then for the gate: it passes"
    s 8 "Merge: you click Merge on GitHub"
    s " " "(auto: merges from the terminal instead)"
    s 9 "Waits for the release, then opens prod: the same image that passed the gate"

    printf '\n%sHow it runs%s\n' "$BOLD" "$RESET"
    info "It pauses before each step so you can talk; press Enter to go on."
    info "Add auto (just start delivery auto) to run straight through."
    printf '\n%sAround the demo%s\n' "$BOLD" "$RESET"
    info "Before the call      just doctor     checks everything, changes nothing"
    info "After the call       just reset      closes the demo pull request, puts dev and prod back"
    info "One step at a time   just menu"

# Run the demo start to finish: `just start delivery` (add `auto` to skip pauses)
[group('1. Start here')]
start demo="" mode="":
    #!/usr/bin/env bash
    source scripts/demo-lib.sh
    demo="{{ demo }}"; mode="{{ mode }}"
    case "$mode" in
      "") export AUTO=0 ;;
      auto) export AUTO=1 ;;
      *) die "Unknown option '$mode'. Use nothing or: auto" ;;
    esac
    export GUIDED=1
    [[ " $DEMOS " == *" $demo "* && -n "$demo" ]] || { just plan; echo; die "Say which demo: just start delivery"; }
    just "_start-$demo"

# Stream the pods of dev, prod and the Testkube test runs, one line per change (Ctrl-C to stop)
[group('1. Start here')]
watch:
    #!/usr/bin/env bash
    source scripts/demo-lib.sh
    printf '%sThe cluster, live%s  dev and prod are the shop; Testkube is where the test runs\n' "$BOLD" "$RESET"
    show "kubectl get pods -A --watch-only"
    watch_pods

# Pick one demo step at a time from a list
[group('1. Start here')]
menu:
    @just --choose --unsorted

# Check that everything the demo needs is in place (changes nothing)
[group('1. Start here')]
doctor:
    #!/usr/bin/env bash
    source scripts/demo-lib.sh
    set +e
    problems=0; warnings=0
    problem() { bad "$1"; info "Fix: $2"; problems=$((problems + 1)); }
    caution() { warn "$1"; warnings=$((warnings + 1)); }

    # Tools
    missing=()
    for t in $TOOLS; do command -v "$t" >/dev/null || missing+=("$t"); done
    if ((${#missing[@]})); then problem "Missing tools: ${missing[*]}" "brew bundle"
    else ok "Tools installed"; fi

    # GitHub
    if ! gh auth status -h github.com >/dev/null 2>&1; then problem "GitHub CLI is not logged in" "gh auth login"
    elif ! gh repo view "$GH_REPO" >/dev/null 2>&1; then problem "Can't read $GH_REPO on GitHub" "check that your GitHub account can see it"
    else
      ok "GitHub CLI is logged in and can see $GH_REPO"
      required=$(gh api "repos/$GH_REPO/branches/main/protection/required_status_checks" --jq '.contexts | join(" ")' 2>/dev/null)
      if [[ " $required " == *" testkube-gate "* ]]; then ok "main requires the testkube-gate check"
      elif [[ -z "$required" ]]; then caution "Could not read the branch rule on main (needs admin). It should require testkube-gate."
      else problem "main does not require testkube-gate (it requires: $required)" "Settings, Branches, main: require the status check testkube-gate"; fi
      if gh label list --repo "$GH_REPO" --json name --jq '.[].name' 2>/dev/null | grep -qx "$LIVE_LABEL"; then ok "Label $LIVE_LABEL exists"
      else caution "Label $LIVE_LABEL does not exist yet. just open creates it."; fi
    fi

    # Cluster
    if [[ "$(kubectl config get-contexts -o name 2>/dev/null | grep -cx "$KUBE_CONTEXT")" != "1" ]]; then
      problem "kubectl has no context named $KUBE_CONTEXT" "set KUBE_CONTEXT at the top of the justfile to your cluster's context"
    elif ! kubectl --context "$KUBE_CONTEXT" get ns default >/dev/null 2>&1; then
      problem "Can't reach the cluster ($KUBE_CONTEXT)" "check that you are on the same network as the cluster and that it is on"
    else
      ok "Cluster $KUBE_CONTEXT is reachable"
      for app in shop-dev shop-prod image-updater; do
        st=$(argocd_app_state "$app")
        if [[ "$st" == "Healthy Synced" ]]; then ok "Argo CD app $app is Healthy and Synced"
        else problem "Argo CD app $app is '${st:-missing}'" "kubectl apply -f deploy/argocd/applications.yaml, then look at it in the Argo CD UI (just links)"; fi
      done
      if kubectl --context "$KUBE_CONTEXT" -n testkube get pods --no-headers 2>/dev/null | grep -i runner | grep -q Running; then ok "Testkube runner pod is running in the cluster"
      else problem "No Testkube runner pod is running in the testkube namespace" "kubectl -n testkube get pods; see docs/cluster-setup.md"; fi
    fi

    # The two environments, and the starting point
    base=$(baseline_sha)
    [[ -n "$base" ]] || problem "There is no demo-baseline branch" "git push origin main:demo-baseline"
    for env in dev prod; do
      [[ "$env" == dev ]] && url=$DEV_URL || url=$PROD_URL
      c=$(env_commit "$url")
      if [[ -z "$c" ]]; then problem "$env does not answer at $url" "check the Argo CD app shop-$env (just links)"
      elif [[ -n "$base" && "$c" != "$base" ]]; then caution "$env runs ${c:0:7}, not the starting point ${base:0:7}. Run: just reset"
      else ok "$env answers at $url and runs the starting point ${c:0:7}"; fi
    done

    # Leftovers from an earlier run (warnings only)
    left=$(live_prs | tr '\n' ' ')
    [[ -z "$left" ]] && ok "No demo pull request is open" || caution "Demo pull request(s) still open: $left. Run: just reset"
    if git ls-remote --exit-code --heads "https://github.com/$GH_REPO" "$DEMO_BRANCH" >/dev/null 2>&1; then
      caution "The branch $DEMO_BRANCH is still there. Run: just reset"
    fi

    echo
    if ((problems)); then bad "$problems problem(s). Fix the lines marked ✗ above."; exit 1
    elif ((warnings)); then ok "Ready, with $warnings warning(s) above."
    else ok "All ready."; fi

# Print every URL the demo uses, and start the Argo CD UI
[group('1. Start here')]
links:
    #!/usr/bin/env bash
    source scripts/demo-lib.sh
    printf '%sThe shop%s\n' "$BOLD" "$RESET"
    info "Prod                     $PROD_URL"
    info "Dev                      $DEV_URL"
    printf '%sGitHub%s\n' "$BOLD" "$RESET"
    info "Pull requests            https://github.com/$GH_REPO/pulls"
    info "Pipeline runs            https://github.com/$GH_REPO/actions"
    info "Image registry           https://github.com/$GH_REPO/pkgs/container/delivery-demo"
    printf '%sTestkube%s\n' "$BOLD" "$RESET"
    info "The gate's workflow      $TK_DASHBOARD/test-workflows/$WORKFLOW"
    printf '%sArgo CD%s\n' "$BOLD" "$RESET"
    if argocd_ui >/dev/null 2>&1; then info "UI                       https://localhost:$ARGOCD_PORT"
    else warn "Could not start the Argo CD UI. Run: kubectl -n argocd port-forward svc/argocd-server $ARGOCD_PORT:443"; fi

# ===== Guided run (private: called by `just start delivery`) ================

[private]
_start-delivery:
    #!/usr/bin/env bash
    source scripts/demo-lib.sh
    printf '%sDelivery demo: one change from a branch to prod%s\n' "$BOLD" "$RESET"
    step 1 "Check everything the demo needs"
    preflight
    browse "$PROD_URL"
    next "This is prod, what customers see today: a menu and an Order now button."
    step 2 "Watch window"
    open_watch_window

    pause "open the pull request"
    step 3 "A developer opens a pull request"
    just open

    step 4 "GitHub builds the change, and dev runs it by itself"
    just dev

    step 5 "The gate: Testkube tests dev"
    just gate

    pause "push the fix"
    step 6 "The developer fixes it and pushes again"
    just fix

    step 7 "The new build reaches dev, and the gate runs again"
    just dev
    just gate

    pause "merge"
    step 8 "Merge"
    just merge

    step 9 "The same image goes to prod"
    just prod
    printf '\n%s✓ Delivery demo done.%s After the call: just reset\n' "$GREEN" "$RESET"

# ===== 2. The delivery demo, one step at a time =============================

# Open the pull request that adds today's special (it hides the Order now button by mistake)
[group('2. Delivery demo, one step at a time')]
open:
    #!/usr/bin/env bash
    source scripts/demo-lib.sh
    left=$(live_prs | head -1)
    [[ -z "$left" ]] || die "Demo pull request #$left from an earlier run is still open. Run: just reset"
    if git ls-remote --exit-code --heads "https://github.com/$GH_REPO" "$DEMO_BRANCH" >/dev/null 2>&1; then
      die "The branch $DEMO_BRANCH is still there from an earlier run. Run: just reset"
    fi
    start_worktree origin/main
    grep -q 'data-testid="todays-special"' "$WT/app/public/index.html" \
      && die "main already has today's special from an earlier run. Run: just reset"
    show "git switch -c $DEMO_BRANCH origin/main"
    git -C "$WT" switch --quiet -C "$DEMO_BRANCH"
    show "git apply demo/patches/01-todays-special.patch"
    git -C "$WT" apply demo/patches/01-todays-special.patch
    show "git commit -am \"Add today's special to the menu\""
    quiet git -C "$WT" commit -am "Add today's special to the menu"
    show "git push -u origin $DEMO_BRANCH"
    quiet git -C "$WT" push -u origin "$DEMO_BRANCH"
    quiet gh label create "$LIVE_LABEL" --repo "$GH_REPO" --color 1d76db --force \
      --description "Opened by the demo commands. just reset closes it."
    show "gh pr create --base main --head $DEMO_BRANCH --label $LIVE_LABEL"
    url=$(gh pr create --repo "$GH_REPO" --base main --head "$DEMO_BRANCH" --label "$LIVE_LABEL" \
      --title "Add today's special to the menu" \
      --body "Adds a Today's special card to the menu: Maple oat latte, \$5.00.")
    n=${url##*/}
    echo "$n" > "$STATE_DIR/last"
    ok "Pull request #$n is open"
    browse "$url"
    next "Show the pull request: the build starts and the gate waits for it (about 30 seconds). Then: just dev"

# Wait for the build, then for dev to run the new commit by itself
[group('2. Delivery demo, one step at a time')]
dev number="":
    #!/usr/bin/env bash
    source scripts/demo-lib.sh
    n=$(resolve_number "{{ number }}")
    sha=$(pr_head_sha "$n")
    build_done()   { check_finished "$sha" build; }
    build_status() { local s; s=$(check_state "$sha" build); printf 'build of %s: %s' "${sha:0:7}" "${s:-waiting to start}"; }
    wait_for 600 "The build did not finish in 10 minutes. Look at: https://github.com/$GH_REPO/actions" build_done build_status
    result=$(check_state "$sha" build)
    [[ "$result" == success ]] || die "The build ended with '$result'. Look at: https://github.com/$GH_REPO/pull/$n/checks"
    ok "Built ${sha:0:7}, and the dev tag points at the new image"
    dev_ready()  { [[ "$(env_commit "$DEV_URL")" == "$sha" ]]; }
    dev_status() { local c; c=$(env_commit "$DEV_URL"); printf 'dev runs %s, waiting for %s' "${c:0:7}" "${sha:0:7}"; }
    wait_for 300 "Dev did not pick up ${sha:0:7} in 5 minutes. Look at the Argo CD app shop-dev (just links)" dev_ready dev_status
    ok "Dev runs ${sha:0:7}. Argo CD deployed it; nobody did it by hand"
    browse "$DEV_URL"
    next "Show dev: the pink DEV banner, pull request #$n, the new card. Then look closely: the Order now button is gone. Then: just gate"

# Wait for the Testkube gate and show its result (the Testkube run opens in the browser)
[group('2. Delivery demo, one step at a time')]
gate number="":
    #!/usr/bin/env bash
    source scripts/demo-lib.sh
    n=$(resolve_number "{{ number }}")
    sha=$(pr_head_sha "$n")
    gate_done()   { check_finished "$sha" testkube-gate; }
    gate_status() { local s; s=$(check_state "$sha" testkube-gate); printf 'gate on %s: %s' "${sha:0:7}" "${s:-waiting for the build}"; }
    wait_for 900 "The gate did not finish in 15 minutes. Look at: https://github.com/$GH_REPO/pull/$n/checks" gate_done gate_status
    link=$(gate_link "$sha")
    [[ -n "$link" ]] && browse "$link"
    if [[ "$(check_state "$sha" testkube-gate)" == success ]]; then
      ok "The gate passed. Pull request #$n can be merged"
      next "Show the passed run in Testkube, then the green check and the green Merge button on GitHub. Then: just merge"
    else
      bad "The gate failed. Pull request #$n cannot be merged"
      next "Show the failed step and the screenshot in Testkube, then the red check and the grey Merge button: https://github.com/$GH_REPO/pull/$n . Then: just fix"
    fi

# Push the fix: show the Order now button again
[group('2. Delivery demo, one step at a time')]
fix number="":
    #!/usr/bin/env bash
    source scripts/demo-lib.sh
    n=$(resolve_number "{{ number }}")
    require_live "$n"
    start_worktree "origin/$DEMO_BRANCH"
    git -C "$WT" switch --quiet -C "$DEMO_BRANCH" "origin/$DEMO_BRANCH"
    show "git apply demo/patches/02-show-order-button.patch"
    git -C "$WT" apply demo/patches/02-show-order-button.patch
    show "git commit -am \"Show the Order now button again\""
    quiet git -C "$WT" commit -am "Show the Order now button again"
    show "git push"
    quiet git -C "$WT" push origin "$DEMO_BRANCH"
    new=$(git -C "$WT" rev-parse HEAD)
    moved() { [[ "$(pr_head_sha "$n")" == "$new" ]]; }
    wait_for 60 "GitHub does not show the fix on pull request #$n yet. Look at: https://github.com/$GH_REPO/pull/$n" moved
    ok "Pushed the fix to pull request #$n"
    next "The pipeline runs again by itself: a new build, dev updates, the gate runs again. Then: just dev, then just gate"

# Merge the pull request once the gate passed (you click Merge; auto merges from here)
[group('2. Delivery demo, one step at a time')]
merge number="":
    #!/usr/bin/env bash
    source scripts/demo-lib.sh
    n=$(resolve_number "{{ number }}")
    require_live "$n"
    sha=$(pr_head_sha "$n")
    [[ "$(check_state "$sha" testkube-gate)" == success ]] || die "The gate has not passed on ${sha:0:7}. Run: just gate"
    if [[ "${AUTO:-0}" == "1" ]]; then
      run gh pr merge "$n" --repo "$GH_REPO" --merge
    else
      browse "https://github.com/$GH_REPO/pull/$n"
      info "Click Merge pull request, then Confirm merge."
      merged()       { [[ "$(gh pr view "$n" --repo "$GH_REPO" --json state --jq .state 2>/dev/null)" == MERGED ]]; }
      merge_status() { printf 'waiting for the merge of pull request #%s' "$n"; }
      wait_for 900 "Pull request #$n was not merged in 15 minutes." merged merge_status
    fi
    ok "Pull request #$n is merged"
    next "The release to prod starts by itself (about 30 seconds). Then: just prod"

# Wait for the release, then for prod to run the image that passed the gate
[group('2. Delivery demo, one step at a time')]
prod number="":
    #!/usr/bin/env bash
    source scripts/demo-lib.sh
    n=$(resolve_number "{{ number }}")
    sha=$(pr_head_sha "$n")
    released()       { [[ "$(run_for promote.yml "$sha" | cut -d' ' -f1)" == completed ]]; }
    release_status() { local r; r=$(run_for promote.yml "$sha"); printf 'release of %s: %s' "${sha:0:7}" "${r%% *}"; [[ -n "$r" ]] || printf 'waiting to start'; }
    wait_for 600 "The release did not finish in 10 minutes. Look at: https://github.com/$GH_REPO/actions/workflows/promote.yml" released release_status
    read -r _ result url < <(run_for promote.yml "$sha")
    [[ "$result" == success ]] || die "The release ended with '$result'. Look at: $url"
    ok "Released. The prod tag points at the image that passed the gate: $url"
    prod_ready()  { [[ "$(env_commit "$PROD_URL")" == "$sha" ]]; }
    prod_status() { local c; c=$(env_commit "$PROD_URL"); printf 'prod runs %s, waiting for %s' "${c:0:7}" "${sha:0:7}"; }
    wait_for 300 "Prod did not pick up ${sha:0:7} in 5 minutes. Look at the Argo CD app shop-prod (just links)" prod_ready prod_status
    ok "Prod runs ${sha:0:7}, the commit that passed the gate in dev"
    browse "$PROD_URL"
    next "Show prod: the new card and the Order now button. In the release summary, the fingerprint tested in dev is the one in prod: $url"

# ===== 3. After the call ====================================================

# Close the demo pull request, put dev and prod back at the start, stop port-forwards
[group('3. After the call')]
reset:
    #!/usr/bin/env bash
    source scripts/demo-lib.sh
    for n in $(live_prs); do
      run gh pr close "$n" --repo "$GH_REPO" --delete-branch
    done
    for b in "$DEMO_BRANCH" "$UNDO_BRANCH"; do
      if git ls-remote --exit-code --heads "https://github.com/$GH_REPO" "$b" >/dev/null 2>&1; then
        show "git push origin --delete $b"
        quiet git push origin --delete "$b"
      fi
      git branch -D "$b" >/dev/null 2>&1 || true
    done
    ok "No demo pull request or branch is left"
    # A demo that reached prod merged today's special into main. Take it out again the same
    # way it went in: a pull request that passes the gate. (main accepts nothing else.)
    start_worktree origin/main
    if grep -q 'data-testid="todays-special"' "$WT/app/public/index.html"; then
      doing "main has today's special from the demo. Opening a pull request that takes it out"
      quiet gh label create "$LIVE_LABEL" --repo "$GH_REPO" --color 1d76db --force \
        --description "Opened by the demo commands. just reset closes it."
      git -C "$WT" switch --quiet -C "$UNDO_BRANCH"
      git -C "$WT" apply -R demo/patches/02-show-order-button.patch 2>/dev/null || true
      git -C "$WT" apply -R demo/patches/01-todays-special.patch
      quiet git -C "$WT" commit -am "Back to the regular menu"
      quiet git -C "$WT" push -u origin "$UNDO_BRANCH"
      url=$(gh pr create --repo "$GH_REPO" --base main --head "$UNDO_BRANCH" --label "$LIVE_LABEL" \
        --title "Back to the regular menu" --body "Takes today's special out again after a demo run.")
      u=${url##*/}
      sha=$(git -C "$WT" rev-parse HEAD)
      ok "Pull request #$u: $url"
      undo_done()   { check_finished "$sha" testkube-gate; }
      undo_status() { local s; s=$(check_state "$sha" testkube-gate); printf 'gate on the undo pull request: %s' "${s:-waiting for the build}"; }
      wait_for 900 "The gate on pull request #$u did not finish. Look at: $url" undo_done undo_status
      [[ "$(check_state "$sha" testkube-gate)" == success ]] || die "The gate failed on pull request #$u. Look at: $url"
      run gh pr merge "$u" --repo "$GH_REPO" --merge --delete-branch
      released()       { [[ "$(run_for promote.yml "$sha" | cut -d' ' -f1)" == completed ]]; }
      release_status() { printf 'release of the regular menu: %s' "$(run_for promote.yml "$sha" | cut -d' ' -f1)"; }
      wait_for 600 "The release of pull request #$u did not finish. Look at: https://github.com/$GH_REPO/actions" released release_status
      ok "main is back to the regular menu"
    else
      ok "main has the regular menu"
    fi
    base=$(baseline_sha)
    [[ -n "$base" ]] || die "There is no demo-baseline branch. Run: git push origin main:demo-baseline"
    if [[ "$(env_commit "$DEV_URL")" == "$base" && "$(env_commit "$PROD_URL")" == "$base" ]]; then
      ok "Dev and prod already run the starting point ${base:0:7}"
    else
      run gh workflow run baseline.yml --repo "$GH_REPO" --ref main
      sleep 5
      back()        { [[ "$(env_commit "$DEV_URL")" == "$base" && "$(env_commit "$PROD_URL")" == "$base" ]]; }
      back_status() { printf 'dev runs %s, prod runs %s, waiting for %s' "$(env_commit "$DEV_URL" | cut -c1-7)" "$(env_commit "$PROD_URL" | cut -c1-7)" "${base:0:7}"; }
      wait_for 600 "Dev and prod are not back at ${base:0:7} after 10 minutes. Look at: https://github.com/$GH_REPO/actions/workflows/baseline.yml" back back_status
      ok "Dev and prod run the starting point ${base:0:7}"
    fi
    for f in "$STATE_DIR"/pf-*.pid; do
      [[ -e "$f" ]] || continue
      name=$(basename "$f" .pid); name=${name#pf-}
      stop_port_forward "$name"; ok "Stopped port-forward: $name"
    done
    rm -f "$STATE_DIR/last"

# Set up a new laptop: install the tools, then check (the cluster itself is set up by hand)
[group('3. After the call')]
setup:
    #!/usr/bin/env bash
    source scripts/demo-lib.sh
    command -v brew >/dev/null || die "Homebrew is missing. Install it from https://brew.sh, then run: just setup"
    run brew bundle
    info "The cluster, Argo CD, the Testkube runner and the GitHub settings are set up by hand:"
    info "README.md (Set up) and docs/cluster-setup.md, step by step."
    info "Set KUBE_CONTEXT, DEV_URL and PROD_URL at the top of the justfile for your cluster."
    just doctor
