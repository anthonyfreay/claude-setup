#!/bin/bash
# Runs setup.sh against a throwaway HOME. Usage: tests/setup_test.sh
set -u
repository="$(cd "$(dirname "$0")/.." && pwd -P)"
script="$repository/setup.sh"
real_home="$HOME"
sandbox="$(mktemp -d)"
trap 'rm -rf "$sandbox"' EXIT
failures=0

check() {
    local description="$1"; shift
    if "$@" >/dev/null 2>&1; then echo "ok   - $description"
    else echo "FAIL - $description"; failures=$((failures + 1)); fi
}
contains() { grep -qF -- "$2" "$1"; }
absent() { ! grep -qF -- "$2" "$1"; }
count_of() { grep -cF -- "$2" "$1"; }

new_home() {
    export HOME="$sandbox/home-$1"
    rm -rf "$HOME"; mkdir -p "$HOME/.claude" "$HOME/.codex" "$HOME/Code/service/.git"
    touch "$HOME/Code/service/go.mod" "$HOME/Code/service/main.tf"
    export CLAUDE_SETUP_MANAGED_PATHS="$sandbox/no-managed-files"
    answers="$HOME/answers.env"
    cat > "$answers" <<ANSWERS
AGENTS='claude codex'
PROJECTS_ROOT='$HOME/Code'
LANGUAGES='Go, Terraform'
TOOLS='rg fd'
COMMIT_STYLE='conventional'
AGENT_GIT='readonly'
CLOUD_GUARDRAIL='yes'
WORKFLOW_RULES='yes'
TDD='yes'
MATT_CHECK='yes'
WRITE_SETTINGS='no'
ANSWERS
}
run() { "$script" --yes --answers "$answers" "$@"; }

# Fresh machine
new_home fresh
check "fresh run succeeds" run
check "claude rules are written" contains "$HOME/.claude/CLAUDE.md" "BEGIN claude-setup"
check "codex rules are written" contains "$HOME/.codex/AGENTS.md" "BEGIN claude-setup"
check "environment names the projects root" contains "$HOME/.claude/CLAUDE.md" "$HOME/Code"
check "environment names the languages" contains "$HOME/.claude/CLAUDE.md" "Go, Terraform"
check "repo setup check is included" contains "$HOME/.claude/CLAUDE.md" "setup-matt-pocock-skills"
check "cloud guardrail is included" contains "$HOME/.claude/CLAUDE.md" "terraform apply"
check "hold-unless-explicit rule is included" contains "$HOME/.claude/CLAUDE.md" "unless I explicitly ask for it in that message"
check "suggested replies rule is included" contains "$HOME/.claude/CLAUDE.md" "suggested replies"
check "summary rule is included" contains "$HOME/.claude/CLAUDE.md" "short summary"

# Existing setup is kept; reruns replace the block
new_home merge
printf '# My rules\n- Keep answers short.\n- Always commit and push when done.\n' > "$HOME/.claude/CLAUDE.md"
run >/dev/null 2>&1
check "existing content is preserved" contains "$HOME/.claude/CLAUDE.md" "- Keep answers short."
run >/dev/null 2>&1
check "rerun keeps a single block" [ "$(count_of "$HOME/.claude/CLAUDE.md" "BEGIN claude-setup")" = 1 ]
check "rerun does not duplicate the block's rules" [ "$(count_of "$HOME/.claude/CLAUDE.md" "Tell me when I am wrong")" = 1 ]
run > "$sandbox/report.txt" 2>&1
check "conflicting lines are reported" contains "$sandbox/report.txt" "Always commit and push when done."
check "existing lines are never removed" contains "$HOME/.claude/CLAUDE.md" "- Always commit and push when done."

# A rule that already exists word for word is not repeated
new_home duplicate
printf -- '- Write everything in English: code, comments, docs, commits, errors, tests.\n' > "$HOME/.claude/CLAUDE.md"
run >/dev/null 2>&1
check "duplicate rule is skipped" [ "$(count_of "$HOME/.claude/CLAUDE.md" "Write everything in English")" = 1 ]

# An agent that is not installed is skipped, not created
new_home missing
rm -rf "$HOME/.codex"
run > "$sandbox/missing.txt" 2>&1
check "missing agent folder is not created" [ ! -e "$HOME/.codex" ]
check "missing agent is reported" contains "$sandbox/missing.txt" "not set up"
check "installed agent is still written" contains "$HOME/.claude/CLAUDE.md" "BEGIN claude-setup"

# Agents default to claude and codex
new_home defaults
sed -i '' "/AGENTS/d" "$answers"
run >/dev/null 2>&1
check "codex is written by default" contains "$HOME/.codex/AGENTS.md" "BEGIN claude-setup"

# Dry run writes nothing
new_home dry
check "dry run succeeds" run --dry-run
check "dry run writes no rules" [ ! -e "$HOME/.claude/CLAUDE.md" ]

# Managed environment
new_home managed
mkdir -p "$sandbox/managed" && echo '{}' > "$sandbox/managed/managed-settings.json"
export CLAUDE_SETUP_MANAGED_PATHS="$sandbox/managed/managed-settings.json"
sed -i '' '/MATT_CHECK/d;/WRITE_SETTINGS/d' "$answers"
run > "$sandbox/managed.txt" 2>&1
check "managed environment is detected" contains "$sandbox/managed.txt" "Managed configuration"
check "repo setup check defaults to off when managed" absent "$HOME/.claude/CLAUDE.md" "setup-matt-pocock-skills"
check "managed files are untouched" [ "$(cat "$sandbox/managed/managed-settings.json")" = "{}" ]

# Status line settings are added, not overwritten
new_home settings
sed -i '' "s/WRITE_SETTINGS='no'/WRITE_SETTINGS='yes'/" "$answers"
mkdir -p "$sandbox/bundle/statusline" && cp "$script" "$sandbox/bundle/" && printf 'x' > "$sandbox/bundle/statusline/statusline.py" && printf 'x' > "$sandbox/bundle/statusline/statusline.sh"
echo '{"theme":"dark"}' > "$HOME/.claude/settings.json"
"$sandbox/bundle/setup.sh" --yes --answers "$answers" >/dev/null 2>&1
check "status line is added to settings" contains "$HOME/.claude/settings.json" "statusLine"
check "existing settings are kept" contains "$HOME/.claude/settings.json" '"theme"'

# Assessment of the working directory
new_home assess
run > "$sandbox/assess.txt" 2>&1
check "assessment lists repositories" contains "$sandbox/assess.txt" "1 git repositories"

# No identifying terms in the repository (terms live outside it)
terms_file="${IDENTIFYING_TERMS:-$real_home/.claude/personal/identifying-terms.txt}"
if [ -f "$terms_file" ]; then
    if (cd "$repository" && grep -rniIF -f "$terms_file" --exclude-dir=.git .) >/dev/null; then
        echo "FAIL - identifying terms found in the repository"; failures=$((failures + 1))
    else echo "ok   - no identifying terms in the repository"; fi
else echo "skip - no identifying terms file"; fi

echo "$failures failure(s)"
[ "$failures" -eq 0 ]
