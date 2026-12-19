#!/usr/bin/env bash
set -euo pipefail

# Personal machine: system packages are allowed. Run as your own user, not root.
if (( EUID == 0 )); then
    echo 'Run as a normal user (the script calls sudo when needed).' >&2
    exit 1
fi

ZSHRC="$HOME/.zshrc"
TMUX_CONF="$HOME/.tmux.conf"
OH_MY_ZSH="$HOME/.oh-my-zsh"
THEME_DIR="$OH_MY_ZSH/custom/themes/powerlevel10k"
PLUGIN_DIR="$OH_MY_ZSH/custom/plugins"
FONT_DIR="$HOME/.local/share/fonts"

# 1. Install system packages
if [[ -f /etc/arch-release ]]; then
    sudo pacman -S --needed --noconfirm git curl wget fontconfig zsh tmux
elif [[ -f /etc/debian_version ]]; then
    sudo apt-get update
    sudo apt-get install -y git curl wget fontconfig zsh tmux
elif [[ -f /etc/fedora-release ]]; then
    sudo dnf install -y git curl wget fontconfig zsh tmux util-linux-user
else
    echo 'Unsupported distribution (Arch, Debian/Ubuntu, Fedora).' >&2
    exit 1
fi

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

# 2. Install fonts on the machine running your terminal emulator
mkdir -p "$FONT_DIR"
for font in \
    'MesloLGS NF Regular.ttf' \
    'MesloLGS NF Bold.ttf' \
    'MesloLGS NF Italic.ttf' \
    'MesloLGS NF Bold Italic.ttf'; do
    if [[ ! -s "$FONT_DIR/$font" ]]; then
        curl -fL --retry 3 \
            "https://github.com/romkatv/powerlevel10k-media/raw/master/${font// /%20}" \
            -o "$FONT_DIR/$font"
    fi
done
fc-cache -f "$FONT_DIR" >/dev/null

# 3. Oh My Zsh + Powerlevel10k + plugins
clone_once https://github.com/ohmyzsh/ohmyzsh.git "$OH_MY_ZSH"
clone_once https://github.com/romkatv/powerlevel10k.git "$THEME_DIR"
clone_once https://github.com/zsh-users/zsh-autosuggestions.git "$PLUGIN_DIR/zsh-autosuggestions"
clone_once https://github.com/zsh-users/zsh-syntax-highlighting.git "$PLUGIN_DIR/zsh-syntax-highlighting"
clone_once https://github.com/zsh-users/zsh-completions.git "$PLUGIN_DIR/zsh-completions"

backup_once_per_run "$ZSHRC"
touch "$ZSHRC"
if ! grep -q 'oh-my-zsh.sh' "$ZSHRC"; then
    cat >> "$ZSHRC" <<'EOF'

# Shell setup (personal)
export ZSH="$HOME/.oh-my-zsh"
ZSH_THEME="powerlevel10k/powerlevel10k"
plugins=(git tmux zsh-completions zsh-autosuggestions zsh-syntax-highlighting)
source "$ZSH/oh-my-zsh.sh"
EOF
else
    # Existing Oh My Zsh configuration: only update plain one-line values.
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
    echo 'Existing Oh My Zsh setup found; retained other .zshrc settings.'
fi
if ! grep -Fq '.p10k.zsh' "$ZSHRC"; then
    printf '%s\n' '[[ ! -f ~/.p10k.zsh ]] || source ~/.p10k.zsh' >> "$ZSHRC"
fi

# 4. TPM and Catppuccin
clone_once https://github.com/tmux-plugins/tpm.git "$HOME/.tmux/plugins/tpm"
backup_once_per_run "$TMUX_CONF"
touch "$TMUX_CONF"

# Ensure TPM is always initialized after all plugin definitions.
sed -i "\|^run '~/.tmux/plugins/tpm/tpm'$|d" "$TMUX_CONF"
if ! grep -Fq 'set -g mouse' "$TMUX_CONF"; then
    printf '%s\n' 'set -g mouse on' >> "$TMUX_CONF"
fi
if ! grep -Fq "tmux-plugins/tmux-sensible" "$TMUX_CONF"; then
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
if ! grep -Fq "tmux-plugins/tpm" "$TMUX_CONF"; then
    printf '%s\n' "set -g @plugin 'tmux-plugins/tpm'" >> "$TMUX_CONF"
fi
printf '\n%s\n' "run '~/.tmux/plugins/tpm/tpm'" >> "$TMUX_CONF"

# Install plugins now, without opening tmux.
"$HOME/.tmux/plugins/tpm/bin/install_plugins"

# 5. Only your login shell changes (not other users').
ZSH_BIN="$(command -v zsh)"
CURRENT_SHELL="$(getent passwd "$(id -un)" | cut -d: -f7)"
if [[ "$CURRENT_SHELL" != "$ZSH_BIN" ]]; then
    if command -v chsh >/dev/null 2>&1; then
        echo "Setting your default login shell to $ZSH_BIN (may ask for your password)."
        chsh -s "$ZSH_BIN" || echo 'Could not change login shell; run zsh manually.'
    else
        echo 'chsh unavailable; run zsh manually.'
    fi
fi

echo 'Done. Open a new terminal, then run: p10k configure'
