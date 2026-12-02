#!/usr/bin/env bash
# ══════════════════════════════════════════════════════════════
#  Breezy Dotfiles — set up a fresh EndeavourOS / Arch PC.
#
#    git clone --recurse-submodules https://github.com/isbunni/desktop-dotfiles.git ~/breezy-dotfiles
#    cd ~/breezy-dotfiles && ./install.sh
#
#  Safe to run again — anything it replaces is moved to
#  ~/.dotfiles-backup/<timestamp>/ first.
# ══════════════════════════════════════════════════════════════
set -uo pipefail

REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
BACKUP="$HOME/.dotfiles-backup/$(date +%Y%m%d_%H%M%S)"
SRC="$HOME/src"          # where helper repos (scan-master-cpp) get cloned
FAILED=()                # things to tell you about at the end
cd "$REPO"

G='\033[0;32m'; Y='\033[1;33m'; R='\033[0;31m'; B='\033[0;34m'; C='\033[1;36m'; W='\033[1m'; N='\033[0m'
ok()   { echo -e "${G}✓${N}  $*"; }
info() { echo -e "${B}ℹ${N}  $*"; }
warn() { echo -e "${Y}⚠${N}  $*"; FAILED+=("$*"); }
die()  { echo -e "${R}✗${N}  $*"; exit 1; }
hdr()  { echo -e "\n${W}${C}━━━ $* ━━━${N}\n"; }

[[ $EUID -eq 0 ]] && die "Run this as your normal user, not root (it will ask for sudo when needed)."
command -v pacman &>/dev/null || die "pacman not found — this is for EndeavourOS / Arch."

if [[ "$USER" != brendenb ]]; then
  echo -e "${Y}⚠${N}  Some configs (timers, i3 startup apps, scan scripts) point at /home/brendenb."
  echo    "   Your username here is '$USER', so those will need editing afterwards."
fi

hdr "Breezy Dotfiles Installer"
echo "  1. Install packages (pacman + AUR + npm)"
echo "  2. Oh My Zsh + plugins, zsh as default shell"
echo "  3. Link configs into place (old ones backed up to $BACKUP)"
echo "  4. Build scan-master-cpp, enable your systemd timers"
echo
read -rp "Continue? [Y/n] " a; [[ "$a" =~ ^[Nn] ]] && exit 0
sudo -v || die "Need sudo"
# keep sudo alive while we run
( while true; do sudo -n true; sleep 50; kill -0 "$$" 2>/dev/null || exit; done ) 2>/dev/null &

# ── Submodules (kitty, nvim) ─────────────────────────────────
git submodule update --init --recursive -q || warn "Couldn't fetch kitty/nvim submodules (check internet)"

# ── 1. Packages ──────────────────────────────────────────────
hdr "Packages"
sudo pacman -Syu --noconfirm || warn "System update had problems"

LIST="packages/pacman.txt"; [[ -f "$LIST" ]] || LIST="packages/arch.txt"
info "Using $LIST"
mapfile -t WANT < <(grep -v -e '^#' -e '^[[:space:]]*$' "$LIST" | sort -u)
mapfile -t AVAIL < <(pacman -Slq | sort -u)
mapfile -t PKGS   < <(comm -12 <(printf '%s\n' "${WANT[@]}") <(printf '%s\n' "${AVAIL[@]}"))
mapfile -t NOTREPO < <(comm -23 <(printf '%s\n' "${WANT[@]}") <(printf '%s\n' "${AVAIL[@]}"))

if sudo pacman -S --needed --noconfirm "${PKGS[@]}"; then
  ok "${#PKGS[@]} pacman packages"
else
  # One conflicting package (e.g. pulseaudio vs pipewire) makes pacman refuse the whole batch.
  # Fall back to one at a time so everything else still gets installed.
  warn "Bulk install hit a conflict — installing one at a time"
  for p in "${PKGS[@]}"; do
    pacman -Qq "$p" &>/dev/null && continue
    sudo pacman -S --needed --noconfirm "$p" &>/dev/null || warn "pacman couldn't install: $p"
  done
fi

# a few things the installer itself relies on
sudo pacman -S --needed --noconfirm git base-devel cmake github-cli curl &>/dev/null

# AUR: anything in aur.txt, plus repo-list names that turned out not to be in the repos
if ! command -v yay &>/dev/null; then
  info "Installing yay (AUR helper)..."
  sudo pacman -S --needed --noconfirm git base-devel
  tmp=$(mktemp -d); git clone -q https://aur.archlinux.org/yay-bin.git "$tmp/yay-bin" \
    && (cd "$tmp/yay-bin" && makepkg -si --noconfirm) || warn "yay install failed"
  rm -rf "$tmp"
fi
AUR=(); [[ -f packages/aur.txt ]] && mapfile -t AUR < <(grep -v -e '^#' -e '^$' -e '^yay' packages/aur.txt)
AUR+=("${NOTREPO[@]}")
if command -v yay &>/dev/null && (( ${#AUR[@]} )); then
  for p in "${AUR[@]}"; do
    pacman -Qq "$p" &>/dev/null && continue
    yay -S --needed --noconfirm --answerdiff None --answerclean None "$p" &>/dev/null \
      && ok "AUR: $p" || warn "Couldn't install (AUR): $p"
  done
fi

# npm globals go in ~/.npm-global (no sudo needed)
if command -v npm &>/dev/null; then
  npm config set prefix "$HOME/.npm-global"
  export PATH="$HOME/.npm-global/bin:$PATH"
  if [[ -f packages/npm.txt ]]; then
    while read -r p; do [[ -z "$p" ]] && continue
      npm ls -g "$p" &>/dev/null || npm install -g "$p" &>/dev/null && ok "npm: $p" || warn "npm couldn't install: $p"
    done < packages/npm.txt
  fi
fi

# ── 2. Zsh ───────────────────────────────────────────────────
hdr "Zsh"
if [[ ! -d "$HOME/.oh-my-zsh" ]]; then
  RUNZSH=no CHSH=no KEEP_ZSHRC=yes sh -c "$(curl -fsSL https://raw.githubusercontent.com/ohmyzsh/ohmyzsh/master/tools/install.sh)" \
    && ok "Oh My Zsh" || warn "Oh My Zsh install failed"
fi
# Clone any well-known third-party plugins your .zshrc asks for
ZC="${ZSH_CUSTOM:-$HOME/.oh-my-zsh/custom}/plugins"
declare -A PLUG=(
  [zsh-autosuggestions]=https://github.com/zsh-users/zsh-autosuggestions
  [zsh-syntax-highlighting]=https://github.com/zsh-users/zsh-syntax-highlighting
  [zsh-completions]=https://github.com/zsh-users/zsh-completions
  [fast-syntax-highlighting]=https://github.com/zdharma-continuum/fast-syntax-highlighting
  [zsh-history-substring-search]=https://github.com/zsh-users/zsh-history-substring-search
)
if [[ -f home/.zshrc ]]; then
  for p in "${!PLUG[@]}"; do
    grep -q "$p" home/.zshrc && [[ ! -d "$ZC/$p" ]] && git clone -q --depth 1 "${PLUG[$p]}" "$ZC/$p" && ok "zsh plugin: $p"
  done
fi
if [[ "$(getent passwd "$USER" | cut -d: -f7)" != */zsh ]]; then
  sudo chsh -s "$(command -v zsh)" "$USER" && ok "Default shell → zsh" || warn "chsh failed"
fi

# ── 3. Link configs ──────────────────────────────────────────
hdr "Linking configs"
stash() {  # move an existing file out of the way (unless it's already our symlink)
  local t="$1"
  [[ -e "$t" || -L "$t" ]] || return 0
  [[ -L "$t" && "$(readlink -f "$t")" == "$REPO"/* ]] && { rm -f "$t"; return 0; }
  local rel="${t#$HOME/}"; mkdir -p "$BACKUP/$(dirname "$rel")"
  mv "$t" "$BACKUP/$rel"
}
lnk() { mkdir -p "$(dirname "$2")"; stash "$2"; ln -s "$1" "$2"; }

while read -r mode rp hp; do
  [[ -z "$mode" || "$mode" == \#* ]] && continue
  src="$REPO/$rp"; dst="$HOME/$hp"
  [[ -e "$src" ]] || { info "skip (not in repo yet): $rp"; continue; }
  case "$mode" in
    link) lnk "$src" "$dst" ;;
    each) mkdir -p "$dst"
          for item in "$src"/* "$src"/.[!.]*; do [[ -e "$item" ]] && lnk "$item" "$dst/$(basename "$item")"; done ;;
    copy) mkdir -p "$dst"; cp -a "$src"/. "$dst"/ ;;
  esac
  ok "~/$hp"
done < manifest.txt
chmod +x "$HOME"/.local/bin/* "$HOME"/.config/scripts/*.sh "$HOME"/.config/polybar/*.sh "$HOME"/.config/polybar/scripts/* "$HOME"/.config/i3/scripts/* 2>/dev/null
mkdir -p "$HOME/OneDrive"

# Firefox user.js (profile only exists after Firefox has been opened once)
FF=$(ls -d "$HOME"/.mozilla/firefox/*.default-release "$HOME"/.config/mozilla/firefox/*.default-release 2>/dev/null | head -1)
if [[ -n "$FF" ]]; then lnk "$REPO/config/firefox/user.js" "$FF/user.js"; ok "Firefox user.js"
else warn "Firefox profile not found — open Firefox once, close it, then re-run ./install.sh"; fi

# ── 4. scan-master-cpp ───────────────────────────────────────
hdr "scan-master-cpp"
SMC_SRC="$SRC/scan-master-cpp"; SMC="$HOME/.config/scripts/scan-master-cpp"
mkdir -p "$SRC"
if [[ -d "$SMC_SRC/.git" ]]; then git -C "$SMC_SRC" pull -q
else git clone -q https://github.com/isbunni/scan-master-cpp.git "$SMC_SRC"; fi
if [[ -d "$SMC_SRC" ]] && cmake -S "$SMC_SRC" -B "$SMC_SRC/build" -DCMAKE_BUILD_TYPE=Release >/dev/null \
   && cmake --build "$SMC_SRC/build" -j"$(nproc)" >/dev/null && [[ -x "$SMC_SRC/build/scan-master" ]]; then
  mkdir -p "$SMC/bin"
  for b in scan-master scan-invoice scan-learn; do
    cp -f "$SMC_SRC/build/$b" "$SMC/$b"; cp -f "$SMC_SRC/build/$b" "$SMC/bin/$b"
  done
  cp -rn "$SMC_SRC/vendors" "$SMC/" 2>/dev/null
  # your wrappers + learned vendors win over the repo defaults
  [[ -d extras/scan-master-cpp ]] && cp -a extras/scan-master-cpp/. "$SMC"/
  chmod +x "$SMC"/*.sh "$SMC"/scan-* "$SMC"/bin/* 2>/dev/null
  ok "Built and installed to ~/.config/scripts/scan-master-cpp"
else
  warn "scan-master-cpp build failed — see $SMC_SRC"
fi

# ── systemd --user units ─────────────────────────────────────
hdr "Timers & services"
systemctl --user daemon-reload 2>/dev/null
if [[ -f packages/systemd-user.txt ]]; then
  while read -r u; do [[ -z "$u" ]] && continue
    systemctl --user enable "$u" &>/dev/null && ok "enabled $u" || warn "couldn't enable $u"
  done < packages/systemd-user.txt
fi

# ── System services ──────────────────────────────────────────
hdr "System services"
if [[ -f packages/systemd-system.txt ]]; then
  while read -r u; do [[ -z "$u" ]] && continue
    systemctl is-enabled "$u" &>/dev/null && continue
    systemctl cat "$u" &>/dev/null || continue            # not installed on this PC
    # don't fight a login screen the installer already set up
    if [[ "$u" == lightdm.service || "$u" == sddm.service || "$u" == gdm.service ]] \
       && [[ -e /etc/systemd/system/display-manager.service ]]; then continue; fi
    sudo systemctl enable "$u" &>/dev/null && ok "enabled $u" || warn "couldn't enable $u"
  done < packages/systemd-system.txt
fi

# Monitor brightness keys (ddcutil talks to the Dells over i2c)
if command -v ddcutil &>/dev/null; then
  echo i2c-dev | sudo tee /etc/modules-load.d/i2c-dev.conf >/dev/null
  sudo modprobe i2c-dev 2>/dev/null
  getent group i2c >/dev/null || sudo groupadd -r i2c
  sudo usermod -aG i2c "$USER" && ok "ddcutil: i2c set up (brightness keys work after next login)"
fi

# Brother network scanner
if command -v brsaneconfig4 &>/dev/null && [[ -s packages/brother-scanners.txt ]]; then
  while read -r name model ip; do
    sudo brsaneconfig4 -a name="$name" model="$model" ip="$ip" &>/dev/null \
      && ok "scanner: $model at $ip" || warn "couldn't add scanner $model ($ip)"
  done < packages/brother-scanners.txt
fi

# ── Finishing touches ────────────────────────────────────────
hdr "Finishing up"
xdg-user-dirs-update 2>/dev/null
mkdir -p "$HOME"/{Desktop,Documents,Downloads,Music,Pictures,Videos,Projects}
[[ -f "$HOME/.config/.theme-state" && -x "$HOME/.local/bin/theme" ]] && "$HOME/.local/bin/theme" "$(cat "$HOME/.config/.theme-state")" &>/dev/null
command -v nvim &>/dev/null && { nvim --headless "+Lazy! sync" +qa &>/dev/null && ok "Neovim plugins" || warn "Open nvim and run :Lazy"; }

hdr "Done"
[[ -d "$BACKUP" ]] && echo -e "  ${W}Old files backed up to:${N} $BACKUP"
if (( ${#FAILED[@]} )); then
  echo -e "\n  ${Y}Needs a look:${N}"; printf '    • %s\n' "${FAILED[@]}"
fi
cat <<MSG

  Still manual:
    • Log out and pick the i3 session at the login screen
    • Monitors: run 'xrandr' to see this PC's output names. If they aren't
      DP-3 / HDMI-1, change them in ~/.config/i3/config and ~/.config/polybar/config.ini
    • Printer: add the Brother in Settings → Printers (system-config-printer)
    • Firefox: sign in to Firefox Sync for bookmarks/passwords
    • Thunderbird: copy ~/.thunderbird from the old PC (has your mail accounts)
    • OneDrive: run  onedriver ~/OneDrive  once and sign in
    • OpenClaw: run  openclaw setup
    • GitHub login for pushing changes back:  gh auth login
    • The timers/autostart run things in ~/apps, ~/Obsidian, ~/.openclaw —
      copy those folders over (or clone their repos) or they'll fail

  Change something later?  ./sync.sh  pushes it to GitHub.
MSG
