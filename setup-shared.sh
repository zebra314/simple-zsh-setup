#!/usr/bin/env bash
set -euo pipefail

# Shared server: NO sudo, NO changes to /etc, /usr, or other users' accounts.
if (( EUID == 0 )); then
    echo 'Do not run this script as root.' >&2
    exit 1
fi

DATA_DIR="/data/$(id -un)"
if [[ ! -d "$DATA_DIR" || ! -w "$DATA_DIR" ]]; then
    echo "Need a writable personal directory: $DATA_DIR" >&2
    exit 1
fi

for cmd in curl tar mktemp; do
    if ! command -v "$cmd" >/dev/null 2>&1; then
        echo "Missing basic prerequisite: $cmd (ask admin to provide it)." >&2
        exit 1
    fi
done

ZSHRC="$HOME/.zshrc"
TMUX_CONF="$HOME/.tmux.conf"
OH_MY_ZSH="$HOME/.oh-my-zsh"
THEME_DIR="$OH_MY_ZSH/custom/themes/powerlevel10k"
PLUGIN_DIR="$OH_MY_ZSH/custom/plugins"
BIN_DIR="$HOME/.local/bin"
export MAMBA_ROOT_PREFIX="$DATA_DIR/.local/share/micromamba"
TOOLS_ENV="$MAMBA_ROOT_PREFIX/envs/shell-tools"

# 1. Bootstrap micromamba to your HOME (no root privileges).
mkdir -p "$BIN_DIR" "$MAMBA_ROOT_PREFIX"
if [[ ! -x "$BIN_DIR/micromamba" ]]; then
    case "$(uname -m)" in
        x86_64) MAMBA_PLATFORM='linux-64' ;;
        aarch64|arm64) MAMBA_PLATFORM='linux-aarch64' ;;
        *) echo 'Supported architectures: x86_64, aarch64.' >&2; exit 1 ;;
    esac
    temp_dir="$(mktemp -d)"
    trap 'rm -rf "$temp_dir"' EXIT
    curl -fLsS "https://micro.mamba.pm/api/micromamba/$MAMBA_PLATFORM/latest" \
        -o "$temp_dir/micromamba.tar.bz2"
    if ! tar -xjf "$temp_dir/micromamba.tar.bz2" -C "$temp_dir" bin/micromamba; then
        echo 'Extraction failed; tar needs bzip2 support.' >&2
        exit 1
    fi
    install -m 755 "$temp_dir/bin/micromamba" "$BIN_DIR/micromamba"
fi

# 2. Isolated Zsh, tmux, Git and dependencies (ncurses, libevent, etc.).
if [[ ! -x "$TOOLS_ENV/bin/zsh" || ! -x "$TOOLS_ENV/bin/tmux" || ! -x "$TOOLS_ENV/bin/git" ]]; then
    if [[ -d "$TOOLS_ENV/conda-meta" ]]; then
        "$BIN_DIR/micromamba" install -y -p "$TOOLS_ENV" \
            --override-channels -c conda-forge zsh tmux git
    else
        "$BIN_DIR/micromamba" create -y -p "$TOOLS_ENV" \
            --override-channels -c conda-forge zsh tmux git
    fi
fi
export PATH="$TOOLS_ENV/bin:$BIN_DIR:$PATH"

clone_once() {
    local url="$1" destination="$2"
    if [[ ! -d "$destination/.git" ]]; then
        if [[ -e "$destination" ]]; then
            echo "Not a Git clone; inspect manually: $destination" >&2
            exit 1
        fi
        mkdir -p "$(dirname "$destination")"
        git clone --depth 1 "$url" "$destination"
    fi
}

backup_once_per_run() {
    local file="$1"
    if [[ -f "$file" ]]; then
        cp -p "$file" "$file.bak.$(date +%Y%m%d_%H%M%S)"
    fi
}

# 3. Keep your toolchain on /data, and add it to interactive Bash PATH.
BASHRC="$HOME/.bashrc"
backup_once_per_run "$BASHRC"
touch "$BASHRC"
if ! grep -Fq '# shell-tools PATH (user-only)' "$BASHRC"; then
    cat >> "$BASHRC" <<EOF

# shell-tools PATH (user-only)
export PATH="$TOOLS_ENV/bin:\$HOME/.local/bin:\$PATH"
EOF
fi

# 4. Oh My Zsh + Powerlevel10k + plugins (all in your HOME).
clone_once https://github.com/ohmyzsh/ohmyzsh.git "$OH_MY_ZSH"
clone_once https://github.com/romkatv/powerlevel10k.git "$THEME_DIR"
clone_once https://github.com/zsh-users/zsh-autosuggestions.git "$PLUGIN_DIR/zsh-autosuggestions"
clone_once https://github.com/zsh-users/zsh-syntax-highlighting.git "$PLUGIN_DIR/zsh-syntax-highlighting"
clone_once https://github.com/zsh-users/zsh-completions.git "$PLUGIN_DIR/zsh-completions"

backup_once_per_run "$ZSHRC"
touch "$ZSHRC"
if ! grep -q 'oh-my-zsh.sh' "$ZSHRC"; then
    cat >> "$ZSHRC" <<EOF

# Shell setup (shared host)
export PATH="$TOOLS_ENV/bin:\$HOME/.local/bin:\$PATH"
export ZSH="\$HOME/.oh-my-zsh"
ZSH_THEME="powerlevel10k/powerlevel10k"
plugins=(git tmux zsh-completions zsh-autosuggestions zsh-syntax-highlighting)
source "\$ZSH/oh-my-zsh.sh"
EOF
else
    sed -i 's|^ZSH_THEME=.*|ZSH_THEME="powerlevel10k/powerlevel10k"|' "$ZSHRC"
    sed -i 's|^plugins=(.*)|plugins=(git tmux zsh-completions zsh-autosuggestions zsh-syntax-highlighting)|' "$ZSHRC"
    # Existing file may source Oh My Zsh without declaring these options.
    if ! grep -Eq '^(export )?ZSH=' "$ZSHRC"; then
        sed -i '/oh-my-zsh.sh/i export ZSH="$HOME/.oh-my-zsh"' "$ZSHRC"
    fi
    if ! grep -q '^ZSH_THEME=' "$ZSHRC"; then
        sed -i '/oh-my-zsh.sh/i ZSH_THEME="powerlevel10k/powerlevel10k"' "$ZSHRC"
    fi
    if ! grep -q '^plugins=(' "$ZSHRC"; then
        sed -i '/oh-my-zsh.sh/i plugins=(git tmux zsh-completions zsh-autosuggestions zsh-syntax-highlighting)' "$ZSHRC"
    fi
    if ! grep -Fq "$TOOLS_ENV/bin" "$ZSHRC"; then
        printf '\nexport PATH="%s/bin:$HOME/.local/bin:$PATH"\n' "$TOOLS_ENV" >> "$ZSHRC"
    fi
    echo 'Existing Oh My Zsh setup found; retained other .zshrc settings.'
fi
if ! grep -Fq '.p10k.zsh' "$ZSHRC"; then
    printf '%s\n' '[[ ! -f ~/.p10k.zsh ]] || source ~/.p10k.zsh' >> "$ZSHRC"
fi

# 5. TPM + Catppuccin
clone_once https://github.com/tmux-plugins/tpm.git "$HOME/.tmux/plugins/tpm"
backup_once_per_run "$TMUX_CONF"
touch "$TMUX_CONF"
sed -i "\|^run '~/.tmux/plugins/tpm/tpm'$|d" "$TMUX_CONF"
if ! grep -Fq 'set -g mouse' "$TMUX_CONF"; then
    printf '%s\n' 'set -g mouse on' >> "$TMUX_CONF"
fi
if ! grep -Fq 'tmux-plugins/tmux-sensible' "$TMUX_CONF"; then
    printf '%s\n' "set -g @plugin 'tmux-plugins/tmux-sensible'" >> "$TMUX_CONF"
fi
if ! grep -Fq 'catppuccin/tmux' "$TMUX_CONF"; then
    cat >> "$TMUX_CONF" <<'EOF'

# Catppuccin tmux theme
set -g @plugin 'catppuccin/tmux#v2.1.3'
set -g @catppuccin_flavor 'mocha'
set -g @catppuccin_window_status_style 'rounded'
set -g status-position top
EOF
fi
if ! grep -Fq 'tmux-plugins/tpm' "$TMUX_CONF"; then
    printf '%s\n' "set -g @plugin 'tmux-plugins/tpm'" >> "$TMUX_CONF"
fi
printf '\n%s\n' "run '~/.tmux/plugins/tpm/tpm'" >> "$TMUX_CONF"
"$HOME/.tmux/plugins/tpm/bin/install_plugins"

# No chsh: leave login shell as Bash for SSH/scp/rsync compatibility.
# No fonts: Kitty/Nerd Fonts belong on your LOCAL machine.
echo 'Done. Run: source ~/.bashrc && zsh'
echo 'Then: p10k configure'
if [[ "${TERM:-}" == 'xterm-kitty' ]] && ! infocmp xterm-kitty >/dev/null 2>&1; then
    echo 'Kitty terminfo is unavailable here; use TERM=xterm-256color tmux'
    echo 'or copy xterm-kitty terminfo from your local Arch Linux.'
fi
