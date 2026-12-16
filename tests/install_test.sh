#!/bin/bash
# Runs install.sh against a throwaway HOME with stand-ins for brew, git and curl. Usage: tests/install_test.sh
set -u
repository="$(cd "$(dirname "$0")/.." && pwd -P)"
script="$repository/install.sh"
sandbox="$(cd "$(mktemp -d)" && pwd -P)"
trap 'rm -rf "$sandbox"' EXIT
failures=0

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
echo "git \$*" >> "$log"
mkdir -p "\${!#}"
STUB
    cat > "$sandbox/brew-stub" <<STUB
#!/bin/bash
echo "brew \$*" >> "$log"
[ "\$1" != shellenv ] || echo "export HOMEBREW_PREFIX=/nowhere"
STUB
    # Stands in for downloading the Homebrew installer: the "installer" puts brew in place.
    printf '#!/bin/bash\necho "curl" >> "%s"\necho "cp %q %q"\n' "$log" "$sandbox/brew-stub" "$bin/brew" > "$bin/curl"
    chmod +x "$bin/git" "$bin/curl" "$sandbox/brew-stub"
    [ "${2:-}" = without-brew ] || cp "$sandbox/brew-stub" "$bin/brew"
}
run() { PATH="$bin:/usr/bin:/bin" CLAUDE_SETUP_BREW_PATHS="$bin/brew" "$script" "$@" > "$sandbox/out.txt" 2>&1; }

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
