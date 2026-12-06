#!/bin/bash
# Questionnaire that merges shared agent rules into an existing Claude Code / Codex setup.
#
# It assesses the machine, asks a few questions (defaults come from the assessment and from earlier
# answers), then writes one marked block into each agent's user-level rules file. Nothing outside the
# block is changed, and managed (organization-controlled) files are never written.
#
# Usage: ./setup.sh [--yes] [--dry-run] [--print] [--answers FILE]
#   --yes       accept every default without asking
#   --dry-run   show what would change, write nothing
#   --print     print the generated rules to stdout (for copy and paste); implies --dry-run
#   --answers   answers file (default: ~/.config/claude-setup/answers.env)
set -euo pipefail

assume_yes=false
dry_run=false
print_only=false
answers_file="$HOME/.config/claude-setup/answers.env"
while [ $# -gt 0 ]; do
    case "$1" in
        --yes) assume_yes=true ;;
        --dry-run) dry_run=true ;;
        --print) print_only=true; dry_run=true ;;
        --answers) shift; answers_file="${1:?--answers needs a file}" ;;
        *) echo "Error: unknown option '$1'. Usage: ./setup.sh [--yes] [--dry-run] [--print] [--answers FILE]" >&2; exit 1 ;;
    esac
    shift
done

bundle="$(cd "$(dirname "$0")" && pwd -P)"
begin_marker="<!-- BEGIN claude-setup -->"
end_marker="<!-- END claude-setup -->"
backup_directory="$HOME/.config/claude-setup/backups"
timestamp="$(date +%Y%m%d-%H%M%S)"

say() { echo "$@" >&2; }

# ---------------------------------------------------------------------------------------------
# Assessment
# ---------------------------------------------------------------------------------------------

managed_paths="${CLAUDE_SETUP_MANAGED_PATHS-/Library/Application Support/ClaudeCode/managed-settings.json:/Library/Application Support/ClaudeCode/CLAUDE.md:/etc/codex/requirements.toml:/etc/codex/managed_config.toml}"
managed_found=""
saved_ifs="$IFS"; IFS=':'
for path in $managed_paths; do
    [ -e "$path" ] && managed_found="$managed_found$path; "
done
IFS="$saved_ifs"

detect_languages() {
    local root="$1" found=""
    add() { case ", $found, " in *", $1, "*) ;; *) found="${found:+$found, }$1" ;; esac; }
    local markers
    markers="$(find "$root" -maxdepth 3 \( -name node_modules -o -name .git -o -name vendor \) -prune -o -type f \
        \( -name go.mod -o -name pyproject.toml -o -name requirements.txt -o -name package.json -o -name '*.tf' \
        -o -name Cargo.toml -o -name Package.swift -o -name pom.xml -o -name build.gradle \) -print 2>/dev/null)"
    while IFS= read -r file; do
        case "$(basename "$file")" in
            go.mod) add Go ;;
            pyproject.toml|requirements.txt) add Python ;;
            package.json) add "JavaScript/TypeScript" ;;
            *.tf) add Terraform ;;
            Cargo.toml) add Rust ;;
            Package.swift) add Swift ;;
            pom.xml|build.gradle) add Java ;;
        esac
    done <<< "$markers"
    printf '%s' "$found"
}

# ---------------------------------------------------------------------------------------------
# Questions
# ---------------------------------------------------------------------------------------------

[ -f "$answers_file" ] && . "$answers_file"

# ask VARIABLE QUESTION DEFAULT: an earlier answer replaces the default; --yes accepts it.
ask() {
    local variable="$1" question="$2" default="$3" current reply
    current="${!variable-}"
    [ -n "$current" ] && default="$current"
    if [ "$assume_yes" = true ]; then
        printf -v "$variable" '%s' "$default"
        return
    fi
    printf '%s [%s]: ' "$question" "$default" >&2
    IFS= read -r reply || reply=""
    printf -v "$variable" '%s' "${reply:-$default}"
}

ask_yes_no() {
    local variable="$1" question="$2" default="$3"
    ask "$variable" "$question (yes/no)" "$default"
    case "$(printf '%s' "${!variable}" | tr '[:upper:]' '[:lower:]')" in
        y|yes) printf -v "$variable" yes ;;
        *) printf -v "$variable" no ;;
    esac
}

default_root="${PROJECTS_ROOT:-}"
[ -z "$default_root" ] && { if [ -d "$HOME/Code" ]; then default_root="$HOME/Code"; else default_root="$PWD"; fi; }

# Claude Code and Codex are assumed to be set up already; a missing folder is reported and skipped.
default_agents="claude codex"

say "Assessing $default_root ..."
repository_count=0
for candidate in "$default_root"/*/; do
    [ -e "${candidate}.git" ] && repository_count=$((repository_count + 1))
done
detected_languages="$(detect_languages "$default_root")"
existing_files=""
for file in "$HOME/.claude/CLAUDE.md" "$HOME/.codex/AGENTS.md" "$default_root/AGENTS.md" "$default_root/CLAUDE.md"; do
    [ -f "$file" ] && existing_files="$existing_files$file "
done
detected_tools=""
for tool in rg fd tree jq; do command -v "$tool" >/dev/null && detected_tools="${detected_tools:+$detected_tools }$tool"; done

os_name="$([ "$(uname)" = Darwin ] && echo macOS || uname)"
shell_name="$(basename "${SHELL:-sh}")"
say "  $os_name, $shell_name; $repository_count git repositories directly under the root"
say "  languages: ${detected_languages:-none found}; tools on PATH: ${detected_tools:-none}"
say "  existing agent files: ${existing_files:-none}"
if [ -n "$managed_found" ]; then
    say "  Managed configuration found: $managed_found"
    say "  Those files are never written. Optional extras default to off."
    managed=yes
else
    managed=no
fi
say ""

extras_default=yes; [ "$managed" = yes ] && extras_default=no

ask AGENTS "Agents to write rules for (claude, codex; add devin to print its text)" "$default_agents"
ask PROJECTS_ROOT "Folder you start every session from" "$default_root"
ask LANGUAGES "Main languages" "${detected_languages:-none}"
ask TOOLS "Command-line tools to prefer (rg, fd, tree, jq)" "${detected_tools:-none}"
ask COMMIT_STYLE "Commit message style (conventional/none)" "conventional"
ask AGENT_GIT "Git access for the agent (readonly/ask)" "readonly"
ask_yes_no CLOUD_GUARDRAIL "Add guardrails against mutating cloud or remote state" "yes"
ask_yes_no WORKFLOW_RULES "Add workflow rules (interview first, shared vocabulary, small steps)" "yes"
ask_yes_no TDD "Add the test-first rule" "yes"
ask_yes_no MATT_CHECK "Add the Matt Pocock repo-setup reminder" "$extras_default"
ask_yes_no WRITE_SETTINGS "Add the status line to Claude settings" "$extras_default"

if [ "$dry_run" = false ]; then
    mkdir -p "$(dirname "$answers_file")"
    {
        for variable in AGENTS PROJECTS_ROOT LANGUAGES TOOLS COMMIT_STYLE AGENT_GIT CLOUD_GUARDRAIL \
                        WORKFLOW_RULES TDD MATT_CHECK WRITE_SETTINGS; do
            printf "%s='%s'\n" "$variable" "${!variable}"
        done
    } > "$answers_file"
fi

# ---------------------------------------------------------------------------------------------
# Rules text
# ---------------------------------------------------------------------------------------------

render_rules() {
    cat <<'RULES'
## Tone and Behavior
- Be concise. Give short summaries by default; save detailed breakdowns for when we are working through a plan.
- Keep praise for when I ask for your judgment.
- Tell me when I am wrong, or might be wrong. Tell me if there is a better approach, or a relevant standard or convention I seem unaware of.
- When you are unsure of my intent, ask. Many questions are fine.
- When reviewing or proposing code, check for: error handling gaps, edge cases, performance problems, security concerns, missing input validation, and conflicts with existing patterns in the codebase.
- Report outcomes faithfully. If tests fail or a step was skipped, say so.
RULES

    if [ "$WORKFLOW_RULES" = yes ] || [ "$TDD" = yes ]; then
        echo "## Workflow"
        if [ "$WORKFLOW_RULES" = yes ]; then
            echo "- Align before building. For any non-trivial change, interview me about intent, constraints and edge cases until every branch of the design is resolved, then summarize the agreed plan before writing code."
            echo "- Use the project's shared vocabulary. If a \`GLOSSARY.md\` (or \`CONTEXT.md\`) exists, use its terms for names and conversation. If the terminology is ambiguous, ask and propose adding the term."
        fi
        if [ "$TDD" = yes ]; then
            echo "- Keep feedback loops tight. Start with a failing test (red), make it pass (green), then refactor. Run the project's tests, type checks and linters after changes, and reproduce bugs with a failing test before fixing them."
        fi
        if [ "$WORKFLOW_RULES" = yes ]; then
            echo "- Take small steps. Work in vertical slices that can be verified one at a time."
            echo "- Design deep modules: a lot of behavior behind a small interface. Flag changes that add shallow pass-through layers or widen an interface."
        fi
    fi

    if [ "$MATT_CHECK" = yes ]; then
        cat <<'RULES'
## Repo Setup Check
- At the start of work in a git repo, check whether `docs/agents/issue-tracker.md` exists. If it is missing, remind me once that `/setup-matt-pocock-skills` has not been run here and offer to run it. Continue with my request whichever way I answer, and leave repos that are not git repos alone.
RULES
    fi

    cat <<'RULES'
## Handoffs
- Do not commit, push, publish, or delete or change anything outside this machine unless I explicitly ask for it in that message. Finish the local work, then stop and say what is waiting on me.
- When you need a decision or are waiting on me, end with one to three suggested replies I can send as written, for example: Reply "commit and push".
- End each task with a short summary: what changed, what was verified, and what is unverified, skipped or pending. Say so first if something is stuck.
## Before Writing Code
- Read 3-5 similar files first to learn the local conventions.
- Identify the existing testing pattern and error-handling approach, and follow them.
- Look for existing utilities before creating new ones.
- Ask before adding a dependency.
## Code Style
- Names are complete words, as concise as possible while staying specific in context, and understandable to someone unfamiliar with the codebase.
  - Good: `calculateTotalPrice`, `userAuthToken`, `isEmailValid`
  - Bad: `calc`, `tok`, `flag1`
- Prefer self-documenting code. Add a comment when the purpose of a block is not obvious, when we deviate from the standard or obvious approach, or when a caveat or foot-gun remains after you have tried to remove it through structure or types.
- Comments add information the name does not already carry.
## Git and Safety
RULES
    if [ "$AGENT_GIT" = readonly ]; then
        echo "- Use read-only git commands (status, diff, log, show, blame) unless I explicitly say otherwise. Leave commits, pushes, resets and rebases to my instruction."
    else
        echo "- Ask before any git command that changes history or remote state (commit, push, reset, rebase)."
    fi
    if [ "$COMMIT_STYLE" = conventional ]; then
        cat <<'RULES'
- When I ask for a commit, use `<type>(<scope>): <subject>`:
  - Types: feat, fix, docs, style, refactor, test, chore, perf
  - Subject: max 50 chars, imperative mood, no trailing period
  - Keep commits atomic; split unrelated concerns.
RULES
    fi
    if [ "$CLOUD_GUARDRAIL" = yes ]; then
        echo "- Guardrail: do not run \`terraform apply\`/\`destroy\`, or any command that mutates cloud or remote state, without explicit instruction. \`terraform plan\` is fine."
    fi
    cat <<'RULES'
- Guardrail: keep secrets (.env, credentials, keys) out of commits and output. Warn me if I ask otherwise.
- Look at what is there before deleting or overwriting files.
RULES

    echo "## Environment"
    echo "- $os_name, $shell_name. Start sessions from \`$PROJECTS_ROOT\`; work often spans several repos there. Languages: $LANGUAGES."
    local preferences=""
    case " $TOOLS " in *" rg "*) preferences="${preferences}\`rg\` over \`grep\`, " ;; esac
    case " $TOOLS " in *" fd "*) preferences="${preferences}\`fd\` over \`find\`, " ;; esac
    case " $TOOLS " in *" tree "*) preferences="${preferences}\`tree\` for directory structure, " ;; esac
    [ -n "$preferences" ] && echo "- Prefer ${preferences%, }."
    cat <<'RULES'
- Write everything in English: code, comments, docs, commits, errors, tests.
- Use inclusive terminology: allowlist/blocklist, primary/replica, main branch.
RULES
}

# Drops bullets that already appear word for word in the existing file, and headings left empty.
remove_duplicates() {
    local existing="$1"
    awk -v existing="$existing" '
        BEGIN { while ((getline line < existing) > 0) { sub(/[ \t]+$/, "", line); seen[line] = 1 } }
        /^## /   { heading = $0; pending = 1; skipping = 0; next }
        /^- /    { line = $0; sub(/[ \t]+$/, "", line)
                   if (line in seen) { skipping = 1; next }
                   skipping = 0
                   if (pending) { print heading; pending = 0 }
                   print; next }
        /^  /    { if (!skipping) print; next }
    '
}

strip_block() {
    awk -v begin="$begin_marker" -v end="$end_marker" '
        $0 == begin { skip = 1; next }
        $0 == end   { skip = 0; next }
        !skip       { print }
    ' "$1"
}

# Lines in the user's own text that touch the same topics as the generated rules.
report_overlaps() {
    local file="$1" outside="$2"
    local topics='commit|push|terraform|apply|destroy|tdd|test first|failing test|red.green|grep|find |concise|verbose|ask |interview'
    local hits
    hits="$(grep -n -i -E "$topics" "$outside" | head -n 12 || true)"
    [ -z "$hits" ] && return
    say "Review: lines in $file that may overlap or conflict with the generated rules (nothing was removed):"
    printf '%s\n' "$hits" | while IFS= read -r hit; do say "  ${hit%%:*}: ${hit#*:}"; done
}

# ---------------------------------------------------------------------------------------------
# Writing
# ---------------------------------------------------------------------------------------------

write_block() {
    local file="$1"
    if [ ! -d "$(dirname "$file")" ]; then
        say "Skipped $file: $(dirname "$file") does not exist, so that agent is not set up here."
        return
    fi
    local outside block rendered
    outside="$(mktemp)"; block="$(mktemp)"; rendered="$(mktemp)"
    [ -f "$file" ] && strip_block "$file" > "$outside" || : > "$outside"

    render_rules | remove_duplicates "$outside" > "$rendered"
    {
        echo "$begin_marker"
        echo "<!-- Generated by claude-setup. Edits between the markers are overwritten when setup.sh runs again. -->"
        cat "$rendered"
        echo "$end_marker"
    } > "$block"

    if [ "$dry_run" = true ]; then
        say "Would write to $file:"
        [ "$print_only" = true ] && cat "$block" || say "  $(wc -l < "$block" | tr -d ' ') lines inside the block"
    else
        mkdir -p "$(dirname "$file")"
        if [ -f "$file" ]; then
            mkdir -p "$backup_directory"
            cp "$file" "$backup_directory/$(basename "$file")-$timestamp"
        fi
        if [ -f "$file" ] && grep -qxF "$begin_marker" "$file"; then
            awk -v begin="$begin_marker" -v end="$end_marker" -v block_file="$block" '
                BEGIN { while ((getline line < block_file) > 0) replacement = replacement line "\n" }
                $0 == begin { printf "%s", replacement; skip = 1; next }
                $0 == end   { skip = 0; next }
                !skip       { print }
            ' "$file" > "$rendered"
            cat "$rendered" > "$file"
        else
            { [ -s "$file" ] && echo; cat "$block"; } >> "$file"
        fi
        say "Updated $file"
    fi
    report_overlaps "$file" "$outside"
    rm -f "$outside" "$block" "$rendered"
}

for agent in $AGENTS; do
    case "$agent" in
        claude) write_block "$HOME/.claude/CLAUDE.md" ;;
        codex) write_block "$HOME/.codex/AGENTS.md" ;;
        devin)
            say "Devin: paste this into its rules or knowledge settings."
            { echo "$begin_marker"; render_rules; echo "$end_marker"; } ;;
        *) say "Warning: unknown agent '$agent' skipped." ;;
    esac
done

# ---------------------------------------------------------------------------------------------
# Settings (added only when absent; never overwritten)
# ---------------------------------------------------------------------------------------------

if [ "$WRITE_SETTINGS" = yes ]; then
    if [ ! -f "$bundle/statusline/statusline.sh" ] || [ ! -f "$bundle/statusline/statusline.py" ]; then
        say "Status line files not found next to setup.sh; skipped."
    elif ! command -v jq >/dev/null; then
        say "jq not found; status line settings skipped."
    elif [ "$dry_run" = true ]; then
        say "Would add the status line to $HOME/.claude/settings.json if it has none."
    else
        settings="$HOME/.claude/settings.json"
        mkdir -p "$HOME/.claude"
        [ -f "$settings" ] || echo '{}' > "$settings"
        if jq -e 'has("statusLine")' "$settings" >/dev/null; then
            say "settings.json already has a statusLine; left alone."
        else
            cp "$bundle/statusline/statusline.sh" "$bundle/statusline/statusline.py" "$HOME/.claude/"
            chmod +x "$HOME/.claude/statusline.sh" "$HOME/.claude/statusline.py"
            mkdir -p "$backup_directory"; cp "$settings" "$backup_directory/settings.json-$timestamp"
            jq '. + {statusLine: {type: "command", command: "~/.claude/statusline.sh", padding: 0}}' "$settings" > "$settings.tmp"
            cat "$settings.tmp" > "$settings"; rm -f "$settings.tmp"
            say "Added the status line to $settings"
        fi
    fi
fi
