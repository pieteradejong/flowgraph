#!/usr/bin/env bash
# test.sh — every check for flowgraph in one place (tests, lint, format, type-check); exit 0 = green.
# The checks run per detected stack (scripts/_common.sh, scripts/project.conf); this repo is Node.js.
# scripts/test.sh, which CI runs, and `./run.sh test` both exec this script.
#
#   ./test.sh                all: tests and lint, then format and type-check (the default mode)
#   ./test.sh backend        Python/Rust/Go tests and lint (+ format, type-check)
#   ./test.sh frontend       Node.js tests and lint (+ format, type-check)
#   ./test.sh lint|format|type-check   only that kind of check, for every stack
#   ./test.sh health         start the backend locally and check /health/live and /health/ready
#   ./test.sh --quick        skip the slow checks (format, type-check); -q is kept as its alias
#   ./test.sh -v|--verbose   stream each step's full output as it runs (the default under CI)
#   ./test.sh --quiet        a passing step shows only its last line of output
#   ./test.sh --list         print each step and what it proves; run nothing
#   ./test.sh <step>         run one step by name (see --list), e.g. ./test.sh node-tests
#
# A run prints a preamble (project, branch @ commit, mode, tool versions, log dir, the plan), then
# for each step "[n/N] ▶ name  what it proves", the function, a heartbeat every HEARTBEAT seconds
# (default 10, 0 turns it off) and a result line with the time and the step's last lines of
# output. A failure shows its last 40 lines, the full log and the command that reruns it. Every
# step runs even after an earlier failure; a table of all of them and the counts end the run.
# Colour on a terminal or under CI; NO_COLOR=1 turns it off, FORCE_COLOR=1 on.
# Emoji are on; NO_EMOJI=1 turns them off. They sit beside ✓ ✗ ▷ ▶, never instead of them.
#
# bash 3.2 compatible.
set -uo pipefail
cd "$(dirname "$0")" || exit 1

PROJECT="flowgraph"            # the name in the preamble
TOOLS="bash git node npm"      # the tools whose versions the preamble prints

# log_*, stack detection and scripts/project.conf; cds to the repo root. Sourced before the colour
# block below, which then replaces its colours with the runner's own decision.
# shellcheck source=scripts/_common.sh
. ./scripts/_common.sh

# -q meant --quick before this script moved to the verbose runner; it still does. --quiet is quiet.
MODE="all"; QUICK_MODE=false
LIST=0; ONLY=""; VERBOSE="${VERBOSE:-}"; TAIL=3; ARGS="$*"
for arg in "$@"; do
    case "$arg" in
        all|backend|frontend|lint|format|type-check) MODE="$arg" ;;
        health) MODE=health ;;
        --quick|-q) QUICK_MODE=true ;;
        --list) LIST=1 ;;
        -v|--verbose) VERBOSE=1 ;;
        --quiet) VERBOSE=0; TAIL=1 ;;
        -h|--help) awk 'NR > 1 && /^#/ { sub(/^# ?/, ""); print; next } NR > 1 { exit }' "$0"; exit 0 ;;
        -*) echo "Unknown option: $arg (see ./test.sh --help)"; exit 2 ;;
        *) ONLY="$arg" ;;
    esac
done
# A CI log is read after the run, by someone who was not watching: stream everything there.
if [ -z "$VERBOSE" ]; then
    if [ "${CI:-}" = true ] || [ "${GITHUB_ACTIONS:-}" = true ]; then VERBOSE=1; else VERBOSE=0; fi
fi

# Colour, decided once: off for NO_COLOR, on for FORCE_COLOR or GitHub Actions, else a terminal.
if [ -n "${NO_COLOR:-}" ]; then COLOR=0
elif [ "${FORCE_COLOR:-0}" != 0 ] || [ "${GITHUB_ACTIONS:-}" = true ]; then COLOR=1
elif [ -t 1 ] && [ "${TERM:-dumb}" != dumb ]; then COLOR=1
else COLOR=0; fi
if [ "$COLOR" -eq 1 ]; then
    BOLD=$'\033[1m'; DIM=$'\033[2m'; RED=$'\033[31m'; GREEN=$'\033[32m'
    YELLOW=$'\033[33m'; BLUE=$'\033[34m'; CYAN=$'\033[36m'; RESET=$'\033[0m'
else
    BOLD=''; DIM=''; RED=''; GREEN=''; YELLOW=''; BLUE=''; CYAN=''; RESET=''
fi
# Emoji, decided once: state only (claude/CLAUDE.md § Progress), next to the symbol, never alone.
if [ -n "${NO_EMOJI:-}" ]; then
    E_SUITE=''; E_RUN=''; E_WAIT=''; E_PASS=''; E_FAIL=''; E_SKIP=''; E_GREEN=''; E_RED=''; E_YELLOW=''
else
    E_SUITE='🧪 '; E_RUN='🔵 '; E_WAIT='⏳ '; E_PASS='✅ '; E_FAIL='❌ '; E_SKIP='⚠️  '
    E_GREEN='🟢 '; E_RED='🔴 '; E_YELLOW='🟡 '
fi
HEARTBEAT="${HEARTBEAT:-10}"
case "$HEARTBEAT" in ''|*[!0-9]*) HEARTBEAT=10 ;; esac

# Parallel indexed arrays (bash 3.2 has no associative arrays).
NAMES=(); RESULTS=(); SECONDS_TAKEN=()
record() { NAMES+=("$1"); RESULTS+=("$2"); SECONDS_TAKEN+=("$3"); }

# What each step proves, in one line: shown as the step starts and by --list.
step_what() {
    case "$1" in
        python-tests)     echo "the Python tests pass (pytest in the venv)" ;;
        python-lint)      echo "the Python code lints clean (ruff, flake8 or pylint)" ;;
        python-format)    echo "the Python code is formatted (ruff format or black --check)" ;;
        python-typecheck) echo "the Python code type-checks (mypy or pyright)" ;;
        node-tests)       echo "the Node.js tests pass (npm test: vitest run)" ;;
        node-lint)        echo "the Node.js code lints clean (a lint script or ESLint; warns when neither exists)" ;;
        node-format)      echo "the Node.js code is formatted (Prettier --check; warns when not configured)" ;;
        node-typecheck)   echo "the TypeScript type-checks (npm run type-check: tsc --noEmit)" ;;
        site-build)       echo "scripts/vercel-build.sh builds the hosted demo: commit stamped, no database settings inside" ;;
        rust-tests)       echo "the Rust tests pass (cargo test)" ;;
        rust-lint)        echo "clippy finds no warnings" ;;
        rust-format)      echo "the Rust code is formatted (cargo fmt --check)" ;;
        go-tests)         echo "the Go tests pass (go test ./...)" ;;
        go-lint)          echo "the Go code lints clean (golangci-lint or go vet)" ;;
        go-format)        echo "the Go code is gofmt-formatted" ;;
        health)           echo "the backend starts and answers /health/live (and /health/ready if present)" ;;
        no-stack)         echo "(placeholder) a stack this mode checks was detected" ;;
        *)                echo "(no description: add one to step_what)" ;;
    esac
}

# suite() runs twice: PHASE=plan counts the steps for [n/N] and the preamble, then PHASE=run runs
# them (or PHASE=list prints them). wanted <name> <skip reason or "">: true when the step runs now.
PHASE=plan; TOTAL=0; STEP_N=0; PLANNED=""; PLAN_SKIPS=0
wanted() {
    [ -z "$ONLY" ] || [ "$ONLY" = "$1" ] || return 1
    case "$PHASE" in
        plan) TOTAL=$((TOTAL + 1)); PLANNED="$PLANNED $1"
              [ -z "$2" ] || PLAN_SKIPS=$((PLAN_SKIPS + 1)); return 1 ;;
        list) printf '%s%-10s%s %s%s\n' "$BOLD" "$1" "$RESET" "$(step_what "$1")" \
                  "${2:+  ${YELLOW}(skipped: $2)${RESET}}"; return 1 ;;
    esac
    STEP_N=$((STEP_N + 1))
}

info() { printf '   %s%-7s%s %s\n' "$DIM" "$1" "$RESET" "$2"; }

tool_version() {
    [ "$1" = bash ] && { echo "$BASH_VERSION"; return; }
    command -v "$1" > /dev/null 2>&1 || { echo "not installed"; return; }
    "$1" --version 2>&1 | grep -oE '[0-9]+(\.[0-9]+)+' | head -n 1
}

# What is about to be tested, and where: enough to tell two runs' logs apart.
preamble() {
    local here t tools="" branch sha dirty
    here="$(pwd -P)"
    # shellcheck disable=SC2088 # a literal ~ for display, not a path to expand
    case "$here" in "$HOME"/*) here="~/${here#"$HOME"/}" ;; esac
    printf '%s%s%s%s  test suite\n' "$BOLD" "$E_SUITE" "$PROJECT" "$RESET"
    if git rev-parse --is-inside-work-tree > /dev/null 2>&1; then
        branch="$(git rev-parse --abbrev-ref HEAD 2>/dev/null)"
        sha="$(git rev-parse --short HEAD 2>/dev/null || echo 'no commits')"
        dirty="$(git status --porcelain 2>/dev/null | wc -l | tr -d ' ')"
        info repo "$here  ($branch @ $sha, $dirty uncommitted)"
    else
        info repo "$here  (not a git repo)"
    fi
    if [ "$VERBOSE" -eq 1 ]; then info mode "${ARGS:-default} · verbose: streaming every step"
    else info mode "${ARGS:-default} · pass -v to stream every step's output"; fi
    for t in $TOOLS; do tools="$tools${tools:+ · }$t $(tool_version "$t")"; done
    info tools "$tools"
    info logs "$LOG_DIR"
    if [ "$PLAN_SKIPS" -gt 0 ]; then info plan "$TOTAL step(s):$PLANNED  ($PLAN_SKIPS to be skipped)"
    else info plan "$TOTAL step(s):$PLANNED"; fi
}

# run_step <name> <command...>: announces the step, runs it with its output in a log (streamed with
# -v), keeps a heartbeat while it is quiet, and reports the result. Never aborts the script.
run_step() {
    local name="$1"; shift
    wanted "$name" "" || return 0
    local log="$LOG_DIR/$name.log" start rc took last size prev=-1 a cmd=""
    printf '\n%s%s[%s/%s] ▶ %s%s  %s\n' "$BOLD$CYAN" "$E_RUN" "$STEP_N" "$TOTAL" "$name" "$RESET" "$(step_what "$name")"
    if [ "$(type -t "$1")" = function ]; then
        printf '  %sƒ %s  (a function in test.sh)%s\n' "$DIM" "$1" "$RESET"
    else
        for a in "$@"; do case "$a" in *[[:space:]]*) cmd="$cmd '$a'" ;; *) cmd="$cmd $a" ;; esac; done
        printf '  %s$%s%s\n' "$DIM" "$cmd" "$RESET"
    fi
    start=$SECONDS
    : > "$log"
    if [ "$VERBOSE" -eq 1 ]; then
        ( ( "$@" ) 2>&1 | tee "$log" | sed "s/^/    ${DIM}│${RESET} /"; exit "${PIPESTATUS[0]}" ) &
    else
        ( "$@" ) > "$log" 2>&1 &
    fi
    local pid=$! next=$((SECONDS + HEARTBEAT))
    while kill -0 "$pid" 2>/dev/null; do
        sleep 0.2
        if [ "$HEARTBEAT" -gt 0 ] && [ "$SECONDS" -ge "$next" ] && kill -0 "$pid" 2>/dev/null; then
            size="$(wc -c < "$log" | tr -d ' ')"
            # Streamed lines are progress already; the heartbeat speaks when the step is quiet.
            if [ "$VERBOSE" -eq 0 ] || [ "$size" = "$prev" ]; then
                last="$(awk 'NF { l = $0 } END { print l }' "$log" | cut -c1-80)"
                printf '  %s%s… [%s/%s] still running %s (%ss)%s%s\n' "$BLUE" "$E_WAIT" "$STEP_N" "$TOTAL" \
                    "$name" "$((SECONDS - start))" "$RESET" "${last:+  ${DIM}· ${last}${RESET}}"
            fi
            prev="$size"; next=$((SECONDS + HEARTBEAT))
        fi
    done
    wait "$pid"; rc=$?
    took=$((SECONDS - start))
    if [ "$rc" -eq 0 ]; then
        record "$name" PASS "$took"
        printf '  %s%s✓ pass%s  %s%s in %ss%s\n' "$GREEN" "$E_PASS" "$RESET" "$DIM" "$name" "$took" "$RESET"
        # Not streamed: the step's last lines of output, which is what it concluded.
        if [ "$VERBOSE" -eq 0 ]; then
            if [ -s "$log" ]; then
                awk 'NF' "$log" | tail -n "$TAIL" | cut -c1-120 | sed "s/^/    ${DIM}│ /; s/\$/${RESET}/"
            else
                printf '    %s│ (no output)%s\n' "$DIM" "$RESET"
            fi
        fi
    else
        record "$name" FAIL "$took"
        KEEP_LOGS=1
        printf '  %s%s✗ FAIL%s  %s exited %s after %ss; last 40 lines:\n' "$BOLD$RED" "$E_FAIL" "$RESET" "$name" "$rc" "$took"
        tail -n 40 "$log" | sed "s/^/    ${RED}│${RESET} /"
        printf '    %sfull log: %s\n    rerun:    ./test.sh %s%s\n' "$DIM" "$log" "$name" "$RESET"
    fi
}

# skip_step <name> <reason>: the reason names the flag or the tool that would enable the step.
skip_step() {
    wanted "$1" "$2" || return 0
    printf '\n%s%s[%s/%s] ▷ %s%s  %s\n  %sskipped: %s%s\n' "$YELLOW" "$E_SKIP" "$STEP_N" "$TOTAL" "$1" "$RESET" \
        "$(step_what "$1")" "$DIM" "$2" "$RESET"
    record "$1" "SKIP: $2" 0
}

summary() {
    local i=0 failed=0 skipped=0 color mark total reruns=""
    printf '\n%s%-10s %-6s %s%s\n' "$BOLD" STEP TIME RESULT "$RESET"
    while [ "$i" -lt "${#NAMES[@]}" ]; do
        case "${RESULTS[$i]}" in
            PASS) color="$GREEN"; mark="$E_GREEN" ;;
            FAIL) color="$RED"; mark="$E_RED"; failed=$((failed + 1)); reruns="$reruns ./test.sh ${NAMES[$i]};" ;;
            *)    color="$YELLOW"; mark="$E_YELLOW"; skipped=$((skipped + 1)) ;;
        esac
        printf '%-10s %-6s %s%s%s%s\n' "${NAMES[$i]}" "${SECONDS_TAKEN[$i]}s" "$color" "$mark" "${RESULTS[$i]}" "$RESET"
        i=$((i + 1))
    done
    total=$((SECONDS - T0))
    if [ "$failed" -gt 0 ]; then
        printf '\n%s%s✗ %s of %s step(s) failed%s in %ss (%s passed, %s skipped). Logs kept in %s\n' \
            "$BOLD$RED" "$E_RED" "$failed" "${#NAMES[@]}" "$RESET" "$total" \
            "$((${#NAMES[@]} - failed - skipped))" "$skipped" "$LOG_DIR"
        printf '  %srerun:%s%s\n' "$DIM" "${reruns%;}" "$RESET"
        return 1
    fi
    if [ "$skipped" -gt 0 ]; then mark="$E_YELLOW"; else mark="$E_GREEN"; fi
    printf '\n%s%s✓ All checks passed%s  %s%s step(s), %s skipped, in %ss%s\n' \
        "$BOLD$GREEN" "$mark" "$RESET" "$DIM" "${#NAMES[@]}" "$skipped" "$total" "$RESET"
}

# --- step bodies ----------------------------------------------------------------------------------
# The checks are scripts/test.sh's from before the verbose runner, kept as they were (only made safe
# under set -u). Each sets EXIT_CODE=1 on a real failure; one that has nothing to run (no venv, no
# linter configured) prints a warning and does not fail, as before.

# shellcheck disable=SC2034 # used by _common.sh's log_* functions
NC="$RESET"   # _common.sh's log_* end with NC: follow the runner's colour decision
EXIT_CODE=0

# =============================================================================
# PYTHON TESTS
# =============================================================================

run_python_tests() {
    local python_dir; python_dir=$(get_python_dir)
    local venv_path; venv_path=$(get_venv_path)
    
    if [ ! -d "$venv_path" ]; then
        log_warn "Virtual environment not found. Skipping Python tests"
        return 1
    fi
    
    log_header "Python Tests"
    
    source "$venv_path/bin/activate"
    
    # Check for test command
    local test_cmd=""
    if [ -n "${TEST_PYTHON_CMD:-}" ]; then
        test_cmd="${TEST_PYTHON_CMD:-}"
    elif python -m pytest --version &>/dev/null; then
        # Look for test directories
        if [ -d "$python_dir/tests" ]; then
            test_cmd="python -m pytest $python_dir/tests -v --tb=short"
        elif [ -d "$python_dir/test" ]; then
            test_cmd="python -m pytest $python_dir/test -v --tb=short"
        elif [ -n "$(find "$python_dir" -name "test_*.py" -o -name "*_test.py" 2>/dev/null)" ]; then
            test_cmd="python -m pytest $python_dir -v --tb=short"
        else
            log_warn "No Python test files found"
            deactivate
            return 0
        fi
    else
        log_warn "pytest not installed. Skipping Python tests"
        deactivate
        return 1
    fi
    
    log_step "Running: $test_cmd"
    if eval "$test_cmd"; then
        log_success "Python tests passed"
    else
        log_error "Python tests failed"
        EXIT_CODE=1
    fi
    
    deactivate
    echo ""
}

run_python_lint() {
    local python_dir; python_dir=$(get_python_dir)
    local venv_path; venv_path=$(get_venv_path)
    
    if [ ! -d "$venv_path" ]; then
        return 1
    fi
    
    log_header "Python Linting"
    
    source "$venv_path/bin/activate"
    
    local lint_cmd=""
    if [ -n "${LINT_PYTHON_CMD:-}" ]; then
        lint_cmd="${LINT_PYTHON_CMD:-}"
    elif python -m ruff --version &>/dev/null; then
        lint_cmd="python -m ruff check $python_dir"
    elif python -m flake8 --version &>/dev/null; then
        lint_cmd="python -m flake8 $python_dir --max-line-length=100"
    elif python -m pylint --version &>/dev/null; then
        lint_cmd="python -m pylint $python_dir"
    else
        log_warn "No Python linter installed (ruff, flake8, or pylint)"
        deactivate
        return 1
    fi
    
    log_step "Running: $lint_cmd"
    if eval "$lint_cmd"; then
        log_success "Python linting passed"
    else
        log_error "Python linting failed"
        EXIT_CODE=1
    fi
    
    deactivate
    echo ""
}

run_python_format() {
    local python_dir; python_dir=$(get_python_dir)
    local venv_path; venv_path=$(get_venv_path)
    
    if [ ! -d "$venv_path" ]; then
        return 1
    fi
    
    log_header "Python Format Check"
    
    source "$venv_path/bin/activate"
    
    local format_cmd=""
    if [ -n "${FORMAT_PYTHON_CMD:-}" ]; then
        format_cmd="${FORMAT_PYTHON_CMD:-} --check"
    elif python -m ruff --version &>/dev/null; then
        format_cmd="python -m ruff format --check $python_dir"
    elif python -m black --version &>/dev/null; then
        format_cmd="python -m black --check $python_dir"
    else
        log_warn "No Python formatter installed (ruff or black)"
        deactivate
        return 1
    fi
    
    log_step "Running: $format_cmd"
    if eval "$format_cmd"; then
        log_success "Python formatting check passed"
    else
        log_error "Python formatting check failed"
        EXIT_CODE=1
    fi
    
    deactivate
    echo ""
}

run_python_typecheck() {
    local python_dir; python_dir=$(get_python_dir)
    local venv_path; venv_path=$(get_venv_path)
    
    if [ ! -d "$venv_path" ]; then
        return 1
    fi
    
    log_header "Python Type Checking"
    
    source "$venv_path/bin/activate"
    
    local typecheck_cmd=""
    if [ -n "${TYPECHECK_PYTHON_CMD:-}" ]; then
        typecheck_cmd="${TYPECHECK_PYTHON_CMD:-}"
    elif python -m mypy --version &>/dev/null; then
        typecheck_cmd="python -m mypy $python_dir --ignore-missing-imports"
    elif python -m pyright --version &>/dev/null; then
        typecheck_cmd="python -m pyright $python_dir"
    else
        log_warn "No Python type checker installed (mypy or pyright)"
        deactivate
        return 1
    fi
    
    log_step "Running: $typecheck_cmd"
    if eval "$typecheck_cmd"; then
        log_success "Python type checking passed"
    else
        log_error "Python type checking failed"
        EXIT_CODE=1
    fi
    
    deactivate
    echo ""
}

# =============================================================================
# NODE.JS TESTS
# =============================================================================

run_node_tests() {
    local node_dir; node_dir=$(get_node_dir)
    local run_prefix; run_prefix=$(get_node_run_prefix)
    
    if [ ! -d "$node_dir/node_modules" ]; then
        log_warn "node_modules not found. Skipping Node.js tests"
        return 1
    fi
    
    log_header "Node.js Tests"
    
    cd "$node_dir" || return 1
    
    local test_cmd=""
    if [ -n "${TEST_NODE_CMD:-}" ]; then
        test_cmd="${TEST_NODE_CMD:-}"
    elif grep -q '"test"' package.json 2>/dev/null; then
        # Check if vitest (add --run for non-watch mode)
        if grep -q 'vitest' package.json 2>/dev/null; then
            test_cmd="$run_prefix test -- --run"
        else
            test_cmd="$run_prefix test"
        fi
    else
        log_warn "No test script found in package.json"
        cd "$PROJECT_ROOT" || return 1
        return 0
    fi
    
    log_step "Running: $test_cmd"
    if eval "$test_cmd"; then
        log_success "Node.js tests passed"
    else
        log_error "Node.js tests failed"
        EXIT_CODE=1
    fi
    
    cd "$PROJECT_ROOT" || return 1
    echo ""
}

run_node_lint() {
    local node_dir; node_dir=$(get_node_dir)
    local run_prefix; run_prefix=$(get_node_run_prefix)
    
    if [ ! -d "$node_dir/node_modules" ]; then
        return 1
    fi
    
    log_header "Node.js Linting"
    
    cd "$node_dir" || return 1
    
    local lint_cmd=""
    if [ -n "${LINT_NODE_CMD:-}" ]; then
        lint_cmd="${LINT_NODE_CMD:-}"
    elif grep -q '"lint"' package.json 2>/dev/null; then
        lint_cmd="$run_prefix lint"
    elif [ -f ".eslintrc.js" ] || [ -f ".eslintrc.json" ] || [ -f "eslint.config.js" ]; then
        lint_cmd="npx eslint ."
    else
        log_warn "No lint script or ESLint config found"
        cd "$PROJECT_ROOT" || return 1
        return 1
    fi
    
    log_step "Running: $lint_cmd"
    if eval "$lint_cmd"; then
        log_success "Node.js linting passed"
    else
        log_error "Node.js linting failed"
        EXIT_CODE=1
    fi
    
    cd "$PROJECT_ROOT" || return 1
    echo ""
}

run_node_format() {
    local node_dir; node_dir=$(get_node_dir)
    local run_prefix; run_prefix=$(get_node_run_prefix)
    
    if [ ! -d "$node_dir/node_modules" ]; then
        return 1
    fi
    
    log_header "Node.js Format Check"
    
    cd "$node_dir" || return 1
    
    local format_cmd=""
    if [ -n "${FORMAT_NODE_CMD:-}" ]; then
        format_cmd="${FORMAT_NODE_CMD:-}"
    elif grep -q '"format:check"' package.json 2>/dev/null; then
        format_cmd="$run_prefix format:check"
    elif grep -q '"format"' package.json 2>/dev/null && grep -q 'prettier' package.json 2>/dev/null; then
        # Try to run format with --check
        format_cmd="npx prettier --check ."
    elif [ -f ".prettierrc" ] || [ -f ".prettierrc.json" ] || [ -f "prettier.config.js" ]; then
        format_cmd="npx prettier --check ."
    else
        log_warn "No format script or Prettier config found"
        cd "$PROJECT_ROOT" || return 1
        return 1
    fi
    
    log_step "Running: $format_cmd"
    if eval "$format_cmd"; then
        log_success "Node.js formatting check passed"
    else
        log_error "Node.js formatting check failed"
        EXIT_CODE=1
    fi
    
    cd "$PROJECT_ROOT" || return 1
    echo ""
}

run_node_typecheck() {
    local node_dir; node_dir=$(get_node_dir)
    local run_prefix; run_prefix=$(get_node_run_prefix)
    
    if [ ! -d "$node_dir/node_modules" ]; then
        return 1
    fi
    
    log_header "Node.js Type Checking"
    
    cd "$node_dir" || return 1
    
    local typecheck_cmd=""
    if [ -n "${TYPECHECK_NODE_CMD:-}" ]; then
        typecheck_cmd="${TYPECHECK_NODE_CMD:-}"
    elif grep -q '"type-check"' package.json 2>/dev/null; then
        typecheck_cmd="$run_prefix type-check"
    elif grep -q '"typecheck"' package.json 2>/dev/null; then
        typecheck_cmd="$run_prefix typecheck"
    elif [ -f "tsconfig.json" ]; then
        typecheck_cmd="npx tsc --noEmit"
    else
        log_warn "No TypeScript config found"
        cd "$PROJECT_ROOT" || return 1
        return 1
    fi
    
    log_step "Running: $typecheck_cmd"
    if eval "$typecheck_cmd"; then
        log_success "Node.js type checking passed"
    else
        log_error "Node.js type checking failed"
        EXIT_CODE=1
    fi
    
    cd "$PROJECT_ROOT" || return 1
    echo ""
}

# =============================================================================
# RUST TESTS
# =============================================================================

run_rust_tests() {
    if ! check_command cargo; then
        return 1
    fi
    
    log_header "Rust Tests"
    
    local test_cmd="${TEST_RUST_CMD:-cargo test}"
    
    log_step "Running: $test_cmd"
    if eval "$test_cmd"; then
        log_success "Rust tests passed"
    else
        log_error "Rust tests failed"
        EXIT_CODE=1
    fi
    
    echo ""
}

run_rust_lint() {
    if ! check_command cargo; then
        return 1
    fi
    
    log_header "Rust Linting"
    
    local lint_cmd="${LINT_RUST_CMD:-cargo clippy -- -D warnings}"
    
    log_step "Running: $lint_cmd"
    if eval "$lint_cmd"; then
        log_success "Rust linting passed"
    else
        log_error "Rust linting failed"
        EXIT_CODE=1
    fi
    
    echo ""
}

run_rust_format() {
    if ! check_command cargo; then
        return 1
    fi
    
    log_header "Rust Format Check"
    
    local format_cmd="${FORMAT_RUST_CMD:-cargo fmt -- --check}"
    
    log_step "Running: $format_cmd"
    if eval "$format_cmd"; then
        log_success "Rust formatting check passed"
    else
        log_error "Rust formatting check failed"
        EXIT_CODE=1
    fi
    
    echo ""
}

# =============================================================================
# GO TESTS
# =============================================================================

run_go_tests() {
    if ! check_command go; then
        return 1
    fi
    
    log_header "Go Tests"
    
    local test_cmd="${TEST_GO_CMD:-go test ./...}"
    
    log_step "Running: $test_cmd"
    if eval "$test_cmd"; then
        log_success "Go tests passed"
    else
        log_error "Go tests failed"
        EXIT_CODE=1
    fi
    
    echo ""
}

run_go_lint() {
    log_header "Go Linting"
    
    local lint_cmd=""
    if [ -n "${LINT_GO_CMD:-}" ]; then
        lint_cmd="${LINT_GO_CMD:-}"
    elif check_command golangci-lint; then
        lint_cmd="golangci-lint run"
    elif check_command go; then
        lint_cmd="go vet ./..."
    else
        log_warn "No Go linter available"
        return 1
    fi
    
    log_step "Running: $lint_cmd"
    if eval "$lint_cmd"; then
        log_success "Go linting passed"
    else
        log_error "Go linting failed"
        EXIT_CODE=1
    fi
    
    echo ""
}

run_go_format() {
    if ! check_command gofmt; then
        return 1
    fi
    
    log_header "Go Format Check"
    
    log_step "Checking Go formatting..."
    
    local unformatted; unformatted=$(gofmt -l .)
    if [ -z "$unformatted" ]; then
        log_success "Go formatting check passed"
    else
        log_error "Go formatting check failed"
        echo "Unformatted files:"
        echo "$unformatted"
        EXIT_CODE=1
    fi
    
    echo ""
}

# =============================================================================
# HEALTH CHECK TESTS
# =============================================================================

# Configuration for health checks
HEALTH_CHECK_PORT=${HEALTH_CHECK_PORT:-${BACKEND_PORT:-8000}}
HEALTH_CHECK_TIMEOUT=${HEALTH_CHECK_TIMEOUT:-30}
HEALTH_LIVE_PATH=${HEALTH_LIVE_PATH:-/health/live}
HEALTH_READY_PATH=${HEALTH_READY_PATH:-/health/ready}

# Process tracking for health check mode
HEALTH_TEST_PID=""
HEALTH_TEST_LOG="/tmp/${PROJECT_NAME:-project}_health_test.log"

cleanup_health_test() {
    if [ -n "$HEALTH_TEST_PID" ]; then
        kill "$HEALTH_TEST_PID" 2>/dev/null || true
        wait "$HEALTH_TEST_PID" 2>/dev/null || true
        HEALTH_TEST_PID=""
    fi
}

start_backend_for_health_test() {
    local python_dir; python_dir=$(get_python_dir)
    local venv_path; venv_path=$(get_venv_path)
    
    if is_python_enabled && [ -d "$venv_path" ]; then
        source "$venv_path/bin/activate"
        cd "$python_dir" || return 1
        
        local run_cmd=""
        if [ -n "${RUN_PYTHON_CMD:-}" ]; then
            run_cmd="${RUN_PYTHON_CMD:-}"
        elif [ -f "main.py" ]; then
            run_cmd="uvicorn main:app --port $HEALTH_CHECK_PORT --host 0.0.0.0"
        elif [ -f "app.py" ]; then
            if grep -q "flask\|Flask" app.py 2>/dev/null; then
                run_cmd="flask run --port $HEALTH_CHECK_PORT --host 0.0.0.0"
            else
                run_cmd="python app.py"
            fi
        elif [ -f "manage.py" ]; then
            run_cmd="python manage.py runserver 0.0.0.0:$HEALTH_CHECK_PORT"
        fi
        
        if [ -n "$run_cmd" ]; then
            eval "$run_cmd" > "$HEALTH_TEST_LOG" 2>&1 &
            HEALTH_TEST_PID=$!
            cd "$PROJECT_ROOT" || return 1
            return 0
        fi
        
        cd "$PROJECT_ROOT" || return 1
    fi
    
    if is_rust_enabled && check_command cargo; then
        local run_cmd="${RUN_RUST_CMD:-cargo run}"
        eval "$run_cmd" > "$HEALTH_TEST_LOG" 2>&1 &
        HEALTH_TEST_PID=$!
        return 0
    fi
    
    if is_go_enabled && check_command go; then
        local run_cmd="${RUN_GO_CMD:-go run .}"
        eval "$run_cmd" > "$HEALTH_TEST_LOG" 2>&1 &
        HEALTH_TEST_PID=$!
        return 0
    fi
    
    return 1
}

run_health_checks() {
    log_header "Health Check Verification"
    
    local base_url="http://localhost:$HEALTH_CHECK_PORT"
    local live_url="${base_url}${HEALTH_LIVE_PATH}"
    local ready_url="${base_url}${HEALTH_READY_PATH}"
    
    # Check if service is already running
    local service_was_running=false
    if check_port "$HEALTH_CHECK_PORT"; then
        log_info "Service already running on port $HEALTH_CHECK_PORT"
        service_was_running=true
    else
        # Start the service
        log_step "Starting backend service for health check testing..."
        
        if ! start_backend_for_health_test; then
            log_error "Could not start backend service for health check testing"
            log_info "Make sure you have run './scripts/init.sh' first"
            EXIT_CODE=1
            return 1
        fi
        
        log_info "Waiting for service to start (PID: $HEALTH_TEST_PID)..."
        
        # Wait for service to become healthy
        if ! wait_for_health "$live_url" "$HEALTH_CHECK_TIMEOUT"; then
            log_error "Service did not become healthy within ${HEALTH_CHECK_TIMEOUT}s"
            log_info "Check logs: $HEALTH_TEST_LOG"
            cleanup_health_test
            EXIT_CODE=1
            return 1
        fi
        
        log_success "Service started and responding"
    fi
    
    echo ""
    
    # Test liveness endpoint
    log_step "Testing liveness endpoint: $live_url"
    local live_status
    live_status=$(get_health_status "$live_url")
    
    if [ "$live_status" = "unreachable" ]; then
        log_error "Liveness endpoint unreachable"
        EXIT_CODE=1
    elif [ "$live_status" = "ok" ] || [ "$live_status" = "degraded" ]; then
        log_success "Liveness check passed (status: $live_status)"
    else
        log_error "Liveness check failed (status: $live_status)"
        EXIT_CODE=1
    fi
    
    # Test readiness endpoint
    log_step "Testing readiness endpoint: $ready_url"
    local ready_status
    ready_status=$(get_health_status "$ready_url")
    
    if [ "$ready_status" = "unreachable" ]; then
        log_warn "Readiness endpoint not found at $ready_url"
        log_info "This is optional but recommended. See LOGGING.md for details."
    elif [ "$ready_status" = "ok" ]; then
        log_success "Readiness check passed (status: $ready_status)"
    elif [ "$ready_status" = "degraded" ]; then
        log_warn "Readiness check returned degraded status"
        log_info "Some non-critical dependencies may be unavailable"
    else
        log_error "Readiness check failed (status: $ready_status)"
        EXIT_CODE=1
    fi
    
    # Cleanup if we started the service
    if [ "$service_was_running" = false ]; then
        echo ""
        log_step "Shutting down test service..."
        cleanup_health_test
        log_success "Test service stopped"
    fi
    
    echo ""
}


# Each step runs one check above and fails only when that check set EXIT_CODE.
step_python_tests()     { EXIT_CODE=0; run_python_tests;     return "$EXIT_CODE"; }
step_python_lint()      { EXIT_CODE=0; run_python_lint;      return "$EXIT_CODE"; }
step_python_format()    { EXIT_CODE=0; run_python_format;    return "$EXIT_CODE"; }
step_python_typecheck() { EXIT_CODE=0; run_python_typecheck; return "$EXIT_CODE"; }
step_node_tests()       { EXIT_CODE=0; run_node_tests;       return "$EXIT_CODE"; }
step_node_lint()        { EXIT_CODE=0; run_node_lint;        return "$EXIT_CODE"; }
step_node_format()      { EXIT_CODE=0; run_node_format;      return "$EXIT_CODE"; }
step_node_typecheck()   { EXIT_CODE=0; run_node_typecheck;   return "$EXIT_CODE"; }
# The hosted demo, built into a temp dir so dist/ is left alone.
step_site_build() (
    set -e
    tmp="$(mktemp -d)"
    trap 'rm -rf "$tmp"' EXIT
    OUT="$tmp/dist" ./scripts/vercel-build.sh
    grep -q '<meta name="build-commit" content="[0-9a-f]*">' "$tmp/dist/index.html"
    if grep -rqE '127\.0\.0\.1:55321|localhost:55321' "$tmp/dist"; then
        echo "the build contains the local database address"; exit 1
    fi
    node -e 'JSON.parse(require("fs").readFileSync("vercel.json", "utf8"))'
    echo "hosted build ok: commit stamped, no database settings"
)
step_rust_tests()       { EXIT_CODE=0; run_rust_tests;       return "$EXIT_CODE"; }
step_rust_lint()        { EXIT_CODE=0; run_rust_lint;        return "$EXIT_CODE"; }
step_rust_format()      { EXIT_CODE=0; run_rust_format;      return "$EXIT_CODE"; }
step_go_tests()         { EXIT_CODE=0; run_go_tests;         return "$EXIT_CODE"; }
step_go_lint()          { EXIT_CODE=0; run_go_lint;          return "$EXIT_CODE"; }
step_go_format()        { EXIT_CODE=0; run_go_format;        return "$EXIT_CODE"; }
step_health()           { EXIT_CODE=0; run_health_checks;    return "$EXIT_CODE"; }

# The detected stacks, decided once (scripts/_common.sh; ENABLE_* in project.conf override).
PY=0; NODE=0; RUST=0; GO=0
if is_python_enabled; then PY=1; fi
if is_node_enabled; then NODE=1; fi
if is_rust_enabled; then RUST=1; fi
if is_go_enabled; then GO=1; fi

# --- the suite ------------------------------------------------------------------------------------

# check <stack on: 0|1> <step> <function>: a step for a detected stack. slow: the same, skipped
# under --quick (format and type-check are the slow checks).
MODE_STEPS=0
check() {
    [ "$1" -eq 1 ] || return 0
    MODE_STEPS=$((MODE_STEPS + 1)); run_step "$2" "$3"
}
slow() {
    [ "$1" -eq 1 ] || return 0
    MODE_STEPS=$((MODE_STEPS + 1))
    if [ "$QUICK_MODE" = true ]; then skip_step "$2" "--quick (format and type-check are the slow checks)"
    else run_step "$2" "$3"; fi
}

suite() {
    MODE_STEPS=0
    case "$MODE" in
        backend)
            check "$PY" python-tests step_python_tests; check "$PY" python-lint step_python_lint
            slow "$PY" python-format step_python_format; slow "$PY" python-typecheck step_python_typecheck
            check "$RUST" rust-tests step_rust_tests; check "$RUST" rust-lint step_rust_lint
            slow "$RUST" rust-format step_rust_format
            check "$GO" go-tests step_go_tests; check "$GO" go-lint step_go_lint
            slow "$GO" go-format step_go_format ;;
        frontend)
            check "$NODE" node-tests step_node_tests; check "$NODE" node-lint step_node_lint
            slow "$NODE" node-format step_node_format; slow "$NODE" node-typecheck step_node_typecheck ;;
        lint)
            check "$PY" python-lint step_python_lint; check "$NODE" node-lint step_node_lint
            check "$RUST" rust-lint step_rust_lint; check "$GO" go-lint step_go_lint ;;
        format)
            check "$PY" python-format step_python_format; check "$NODE" node-format step_node_format
            check "$RUST" rust-format step_rust_format; check "$GO" go-format step_go_format ;;
        type-check)
            # Rust and Go have built-in type checking via the compiler.
            check "$PY" python-typecheck step_python_typecheck
            check "$NODE" node-typecheck step_node_typecheck ;;
        health)
            check 1 health step_health ;;
        *)
            check "$PY" python-tests step_python_tests; check "$NODE" node-tests step_node_tests
            check "$RUST" rust-tests step_rust_tests; check "$GO" go-tests step_go_tests
            check "$PY" python-lint step_python_lint; check "$NODE" node-lint step_node_lint
            check "$RUST" rust-lint step_rust_lint; check "$GO" go-lint step_go_lint
            slow "$PY" python-format step_python_format; slow "$NODE" node-format step_node_format
            slow "$RUST" rust-format step_rust_format; slow "$GO" go-format step_go_format
            slow "$PY" python-typecheck step_python_typecheck
            slow "$NODE" node-typecheck step_node_typecheck; slow "$NODE" site-build step_site_build
            skip_step health "mode health (./test.sh health starts the backend on a local port)" ;;
    esac
    [ "$MODE_STEPS" -gt 0 ] || skip_step no-stack "no stack that mode '$MODE' checks was detected"
}

suite
[ "$TOTAL" -gt 0 ] || { echo "No step named '$ONLY' (see ./test.sh --list)"; exit 2; }
if [ "$LIST" -eq 1 ]; then PHASE=list; suite; exit 0; fi

LOG_DIR="$(mktemp -d "${TMPDIR:-/tmp}/$PROJECT-test.XXXXXX")"
KEEP_LOGS=0   # a failed step sets this: its full log is worth reading
trap '[ "$KEEP_LOGS" -eq 1 ] || rm -rf "$LOG_DIR"' EXIT
T0=$SECONDS
preamble
PHASE=run; suite
summary
