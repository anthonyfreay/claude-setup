#!/bin/bash
# Runs install.sh against a throwaway HOME with stand-ins for brew, git and curl. Usage: tests/install_test.sh
set -u
repository="$(cd "$(dirname "$0")/.." && pwd -P)"
script="$repository/install.sh"
sandbox="$(cd "$(mktemp -d)" && pwd -P)"
trap 'rm -rf "$sandbox"' EXIT
failures=0
# Prompts must never wait on the caller's terminal; cases that answer them pass their own input.
exec < /dev/null

check() {
    local description="$1"; shift
    if "$@" >/dev/null 2>&1; then echo "ok   - $description"
    else echo "FAIL - $description"; failures=$((failures + 1)); fi
}
contains() { grep -qF -- "$2" "$1"; }
absent() { ! grep -qF -- "$2" "$1"; }
fails() { ! "$@"; }
linked() { [ -L "$HOME/$1" ] && [ "$(readlink "$HOME/$1")" = "$repository/home/$2" ]; }
listing() { find "$HOME" -exec ls -ld {} + | awk '{print $1, $NF}' | sort; }

new_machine() { # <name> [without-brew]: sets HOME (with a space), the stand-ins and their log
    export HOME="$sandbox/$1 home"; bin="$sandbox/$1-bin"; log="$sandbox/$1.log"
    mkdir -p "$HOME" "$bin"; : > "$log"
    cat > "$bin/git" <<STUB
#!/bin/bash
[ "\$1" != config ] || exec /usr/bin/git "\$@"
echo "git \$*" >> "$log"
mkdir -p "\${!#}"
case "\${!#}" in
    */skills-library) printf '#!/bin/bash\necho "skills install \$*" >> "%s"\n' "$log" > "\${!#}/install.sh"; chmod +x "\${!#}/install.sh" ;;
esac
STUB
    cat > "$sandbox/brew-stub" <<STUB
#!/bin/bash
echo "brew \$*" >> "$log"
[ "\$1" != shellenv ] || echo "export HOMEBREW_PREFIX=/nowhere"
STUB
    # Stands in for downloading the Homebrew installer: the "installer" puts brew in place.
    cat > "$sandbox/$1-claude" <<STUB
#!/bin/bash
echo "claude \$*" >> "$log"
STUB
    cat > "$bin/curl" <<STUB
#!/bin/bash
echo "curl \$*" >> "$log"
case "\$*" in
    *claude.ai*) printf 'mkdir -p "\$HOME/.local/bin"; cp %q "\$HOME/.local/bin/claude"; chmod +x "\$HOME/.local/bin/claude"\n' "$sandbox/$1-claude" ;;
    *) printf 'cp %q %q\n' "$sandbox/brew-stub" "$bin/brew" ;;
esac
STUB
    printf '#!/bin/bash\necho "questionnaire" >> "%s"\n' "$log" > "$bin/questionnaire"
    cp "$sandbox/$1-claude" "$bin/claude"
    chmod +x "$bin/claude" "$bin/questionnaire"
    export CLAUDE_SETUP_SKILLS_DIRECTORY="$sandbox/$1 code/skills-library"
    export CLAUDE_SETUP_QUESTIONNAIRE="$bin/questionnaire"
    chmod +x "$bin/git" "$bin/curl" "$sandbox/brew-stub"
    [ "${2:-}" = without-brew ] || cp "$sandbox/brew-stub" "$bin/brew"
}
run() { GIT_CONFIG_NOSYSTEM=1 PATH="$bin:/usr/bin:/bin" CLAUDE_SETUP_BREW_PATHS="$bin/brew" "$script" "$@" > "$sandbox/out.txt" 2>&1; }

new_machine fresh
check "install succeeds" run
check "brew bundle uses the Brewfile" contains "$log" "brew bundle --file=$repository/Brewfile --no-upgrade"
check "clones Oh My Zsh" contains "$log" "https://github.com/ohmyzsh/ohmyzsh.git $HOME/.oh-my-zsh"
check "clones the theme" contains "$log" "themes/powerlevel10k"
check "clones both plugins" test "$(grep -c '/custom/plugins/zsh-' "$log")" = 2
check "links zshrc" linked .zshrc zshrc
check "links zprofile" linked .zprofile zprofile
check "links the prompt" linked .p10k.zsh p10k.zsh
check "links the Ghostty config" linked .config/ghostty/config ghostty.config
check "no backup when nothing existed" test ! -e "$HOME/.config/claude-setup/backups"
: > "$log"; before="$(listing)"
check "rerun succeeds" run
check "rerun clones nothing" absent "$log" "git clone"
check "rerun changes no files" test "$before" = "$(listing)"

new_machine existing
echo "old zshrc" > "$HOME/.zshrc"; mkdir -p "$HOME/.config/ghostty"; echo "old ghostty" > "$HOME/.config/ghostty/config"
check "install over existing files succeeds" run
backups() { find "$HOME/.config/claude-setup/backups" -type f -exec cat {} +; }
check "backs up zshrc" test "$(backups | grep -c 'old zshrc')" = 1
check "backs up a nested file" test "$(backups | grep -c 'old ghostty')" = 1
check "replaces it with the link" linked .zshrc zshrc

new_machine dry
echo "old zshrc" > "$HOME/.zshrc"; before="$(listing)"
check "dry run succeeds" run --dry-run
check "dry run writes nothing" test "$before" = "$(listing)"
check "dry run installs nothing" test ! -s "$log"
check "dry run names the backup" contains "$sandbox/out.txt" "would back up: $HOME/.zshrc"

new_machine nobrew without-brew
check "declining Homebrew fails" fails run <<< "n"
check "declining downloads nothing" absent "$log" "curl"
check "declining links nothing" test ! -e "$HOME/.zshrc"
check "accepting Homebrew installs it and continues" run <<< "y"
check "bundle runs with the new brew" contains "$log" "brew bundle"

new_machine dry_nobrew without-brew
check "dry run without Homebrew succeeds" run --dry-run
check "dry run without Homebrew downloads nothing" test ! -s "$log"

gitvalue() { HOME="$HOME" GIT_CONFIG_NOSYSTEM=1 /usr/bin/git config --global --includes "$1"; }
settings() { /usr/bin/jq -r "$1" "$HOME/.claude/settings.json"; }

new_machine git
check "install asks for a git identity" run <<< $'Test Person\ntest@example.com'
check "name is stored locally" test "$(gitvalue user.name)" = "Test Person"
check "email stays out of the repository" absent "$repository/home/gitconfig" "test@example.com"
check "shared editor applies" test "$(gitvalue core.editor)" = "code --wait"
check "shared default branch applies" test "$(gitvalue init.defaultBranch)" = main
check "gitconfig is a local file" test ! -L "$HOME/.gitconfig"
run
check "rerun includes the shared file once" test "$(grep -c 'path = ' "$HOME/.gitconfig")" = 1

new_machine gitexisting
printf '[user]\n\tname = Old Name\n\temail = old@example.com\n' > "$HOME/.gitconfig"
run
check "existing identity is kept" test "$(gitvalue user.email)" = old@example.com
check "existing gitconfig is backed up" test "$(find "$HOME/.config/claude-setup/backups" -name .gitconfig | wc -l | tr -d ' ')" = 1

new_machine claude
rm "$bin/claude"
check "declining Claude Code still succeeds" run <<< $'\n\nn'
check "declining downloads nothing" absent "$log" "claude.ai"
check "accepting installs Claude Code" run <<< $'\n\ny'
check "installed Claude Code gets the plugin" contains "$log" "claude plugin install swift-lsp@claude-plugins-official"

new_machine skills
run
origin="$(git config --file "$repository/.git/config" --get remote.origin.url)"
check "clones skills-library from the same account" contains "$log" "${origin%/*}/skills-library.git"
check "runs the skills installer" contains "$log" "skills install"
check "runs the questionnaire" contains "$log" "questionnaire"
check "writes shared Claude settings" test "$(settings .theme)" = auto
check "core only by default" absent "$log" "Brewfile.extras"
: > "$log"
check "extras succeeds" run --extras
check "extras installs the second Brewfile" contains "$log" "Brewfile.extras"

new_machine noskills
printf '#!/bin/bash\n[ "$1" != config ] || exec /usr/bin/git "$@"\n[[ "$*" != *skills-library* ]] || exit 1\nmkdir -p "${!#}"\n' > "$bin/git"
check "unreachable skills do not stop the install" run
check "questionnaire still runs" contains "$log" "questionnaire"

new_machine settings
mkdir -p "$HOME/.claude"; echo '{"theme":"dark","hooks":{"Stop":[]}}' > "$HOME/.claude/settings.json"
run
check "local settings win" test "$(settings .theme)" = dark
check "local-only settings stay" test "$(settings '.hooks|has("Stop")')" = true
check "shared settings are added" test "$(settings .model)" = sonnet
check "settings are backed up" test "$(find "$HOME/.config/claude-setup/backups" -name settings.json | wc -l | tr -d ' ')" = 1

new_machine badsettings
mkdir -p "$HOME/.claude"; echo 'not json' > "$HOME/.claude/settings.json"
check "invalid settings are reported" fails run
check "invalid settings are left alone" test "$(cat "$HOME/.claude/settings.json")" = "not json"

new_machine drysecond
run --dry-run --extras
check "dry run writes no files" test -z "$(find "$HOME" -type f -o -type l)"
check "dry run runs nothing" test ! -s "$log"

new_machine option
check "unknown option fails" fails run --force
check "unknown option prints usage" contains "$sandbox/out.txt" "Usage:"

# The shell configuration itself
new_machine shell
start_shell() { env -i HOME="$HOME" PATH="/usr/bin:/bin" /bin/zsh -f -c "source '$repository/home/zshrc'; $1"; }
check "a shell with no tools installed starts quietly" test -z "$(start_shell true 2>&1)"
check "PATH has no duplicates" test -z "$(start_shell 'source '"'$repository/home/zshrc'"'; print -l $path' | sort | uniq -d)"
echo 'export FROM_LOCAL=yes' > "$HOME/.zshrc.local"
check "reads machine-specific settings" test "$(start_shell 'print $FROM_LOCAL')" = yes
check "no hardcoded home folder" absent "$repository/home/zshrc" "$(printf "/%s/" Users)"
check "zprofile is valid without Homebrew" env -i HOME="$HOME" /bin/zsh -n "$repository/home/zprofile"

echo "$failures failure(s)"
[ "$failures" -eq 0 ]
