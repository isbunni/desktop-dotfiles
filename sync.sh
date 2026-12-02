#!/usr/bin/env bash
# ══════════════════════════════════════════════════════════════
#  sync.sh — snapshot THIS PC's setup into the repo and push it.
#
#  Run it on whichever PC has the setup you want to keep:
#    ~/breezy-dotfiles/sync.sh            # snapshot, commit, push
#    ~/breezy-dotfiles/sync.sh --no-push  # snapshot + commit only
#
#  What it captures:
#    • every path in manifest.txt (configs, scripts, wallpapers)
#    • package lists: pacman (repo), AUR, global npm
#    • which systemd --user units are enabled
#    • scan-master-cpp wrappers + learned vendor files
#    • kitty / nvim changes (pushed to their own repos)
#
#  Before committing it scans for things that look like
#  passwords or API keys and stops if it finds any — this repo
#  is PUBLIC on GitHub.
# ══════════════════════════════════════════════════════════════
set -uo pipefail

REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PUSH=1; [[ "${1:-}" == "--no-push" ]] && PUSH=0
cd "$REPO"
# commits inside kitty/nvim use the same identity as this repo
export GIT_AUTHOR_NAME="${GIT_AUTHOR_NAME:-$(git config user.name)}" GIT_AUTHOR_EMAIL="${GIT_AUTHOR_EMAIL:-$(git config user.email)}"
export GIT_COMMITTER_NAME="$GIT_AUTHOR_NAME" GIT_COMMITTER_EMAIL="$GIT_AUTHOR_EMAIL"

G='\033[0;32m'; Y='\033[1;33m'; R='\033[0;31m'; B='\033[0;34m'; C='\033[1;36m'; N='\033[0m'
ok()   { echo -e "${G}✓${N}  $*"; }
info() { echo -e "${B}ℹ${N}  $*"; }
warn() { echo -e "${Y}⚠${N}  $*"; }
die()  { echo -e "${R}✗${N}  $*"; exit 1; }
hdr()  { echo -e "\n${C}━━━ $* ━━━${N}"; }

# Is $1 a symlink that points into this repo? (then it's already tracked live)
in_repo() { [[ -L "$1" ]] && [[ "$(readlink -f "$1")" == "$REPO"/* ]]; }

# Copy $1 → $2, replacing $2 entirely, dropping backup files
mirror() {
  local src="$1" dst="$2"
  rm -rf "$dst"; mkdir -p "$(dirname "$dst")"
  if [[ -d "$src" ]]; then mkdir -p "$dst"; cp -a "$src"/. "$dst"/   # follows a symlinked top dir
  else cp -aL "$src" "$dst"; fi
  [[ -d "$dst" ]] && find "$dst" \( -name '*.bak' -o -name '*.bak.*' -o -name '*.backup.*' -o -name '.git' \) -prune -exec rm -rf {} + 2>/dev/null
  return 0
}

# ── Up to date with GitHub first ─────────────────────────────
hdr "Pulling latest from GitHub"
git pull --rebase --autostash -q || { git rebase --abort 2>/dev/null; die "git pull hit a conflict — nothing changed. Run 'git status' to see why."; }
git submodule update --init -q || warn "submodule init had problems"
ok "Up to date"

# ── Configs from manifest ────────────────────────────────────
hdr "Snapshotting configs"
while read -r mode rp hp; do
  [[ -z "$mode" || "$mode" == \#* ]] && continue
  src="$HOME/$hp"; dst="$REPO/$rp"
  # kitty / nvim are submodules: handled below
  [[ "$rp" == config/kitty || "$rp" == config/nvim ]] && continue
  if [[ ! -e "$src" ]]; then warn "missing on this PC: ~/$hp"; continue; fi
  if in_repo "$src"; then ok "~/$hp (already linked)"; continue; fi
  case "$mode" in
    link|copy) mirror "$src" "$dst" ;;
    each)
      mkdir -p "$dst"
      for item in "$src"/* "$src"/.[!.]*; do
        [[ -e "$item" ]] || continue
        name="$(basename "$item")"
        [[ "$name" == scan-master-cpp || "$name" == *.bak* ]] && continue
        in_repo "$item" && continue
        # ~/.local/bin: only take scripts we already track or that are plain text shell scripts
        if [[ "$rp" == home/.local/bin && ! -e "$dst/$name" ]]; then
          head -c 2 "$item" | grep -q '#!' && grep -q -m1 'bash\|sh$' <(head -1 "$item") || continue
        fi
        mirror "$item" "$dst/$name"
      done ;;
  esac
  ok "~/$hp"
done < manifest.txt

# ── scan-master-cpp: wrappers + learned vendors (binaries are rebuilt) ─
SMC="$HOME/.config/scripts/scan-master-cpp"
if [[ -d "$SMC" ]]; then
  mkdir -p extras/scan-master-cpp
  for f in polybar-scan.sh polybar-learn.sh; do [[ -f "$SMC/$f" ]] && cp -a "$SMC/$f" extras/scan-master-cpp/; done
  [[ -d "$SMC/vendors" ]] && mirror "$SMC/vendors" extras/scan-master-cpp/vendors
  [[ -d "$SMC/share" ]]   && mirror "$SMC/share"   extras/scan-master-cpp/share
  ok "scan-master-cpp wrappers + vendor files"
fi

# ── Firefox user.js ──────────────────────────────────────────
for p in "$HOME"/.mozilla/firefox/*.default-release "$HOME"/.config/mozilla/firefox/*.default-release; do
  [[ -f "$p/user.js" ]] && ! in_repo "$p/user.js" && cp "$p/user.js" config/firefox/user.js && ok "firefox user.js"
done

# ── Package lists ────────────────────────────────────────────
hdr "Package lists"
mkdir -p packages
if command -v pacman &>/dev/null; then
  pacman -Qqen > packages/pacman.txt
  pacman -Qqem | grep -v -e '-debug$' > packages/aur.txt
  ok "pacman: $(wc -l < packages/pacman.txt) packages, AUR: $(wc -l < packages/aur.txt)"
fi
NPMG="$(npm root -g 2>/dev/null || true)"
if [[ -n "$NPMG" && -d "$NPMG" ]]; then
  ( cd "$NPMG" && for d in */ @*/*/; do d="${d%/}"; [[ -f "$d/package.json" ]] && echo "$d"; done ) \
    | grep -v -x -e npm -e corepack | sort -u > packages/npm.txt
  ok "npm globals: $(wc -l < packages/npm.txt)"
fi
UNITS="$HOME/.config/systemd/user"
if [[ -d "$UNITS" ]]; then
  find "$UNITS" -path '*.wants/*' -printf '%f\n' 2>/dev/null | sort -u > packages/systemd-user.txt
  ok "systemd --user units enabled: $(wc -l < packages/systemd-user.txt)"
fi

# system services (cups, bluetooth, tailscale, ...) — install.sh turns these back on
if command -v systemctl &>/dev/null; then
  systemctl list-unit-files --state=enabled --no-legend --type=service,timer,socket 2>/dev/null \
    | awk '{print $1}' | grep -v '@' | sort -u > packages/systemd-system.txt
  ok "system services enabled: $(wc -l < packages/systemd-system.txt)"
fi
# Brother network scanner (brscan4) — name / model / IP
if command -v brsaneconfig4 &>/dev/null; then
  brsaneconfig4 -q 2>/dev/null | sed -nE 's/^ *[0-9]+ +([^ ]+) +"([^"]+)" +I:([0-9.]+).*/\1 \2 \3/p' > packages/brother-scanners.txt
  ok "Brother scanners: $(wc -l < packages/brother-scanners.txt)"
fi

# ── kitty + nvim live in their own repos ─────────────────────
hdr "kitty + nvim"
# pull --rebase then push; on any conflict, abort so the folder is left exactly as it was
safe_push() {  # $1 = repo dir, $2 = branch
  local d="$1" b="$2"
  if git -C "$d" ls-remote --exit-code --heads origin "$b" &>/dev/null; then
    if ! git -C "$d" pull --rebase -q origin "$b"; then
      git -C "$d" rebase --abort 2>/dev/null
      warn "$d has changes on GitHub ($b) that conflict with this PC's — left untouched, nothing pushed"
      return 1
    fi
  fi
  git -C "$d" push -q origin "HEAD:refs/heads/$b" || { warn "$d: push failed"; return 1; }
}

sub_push() {  # $1 = submodule path in this repo, $2 = live config dir
  local sub="$1" live="$2" br
  [[ -d "$sub/.git" || -f "$sub/.git" ]] || { warn "$sub not initialised"; return; }
  # branch comes from .gitmodules (nvim uses its own "inspiron" branch so it never
  # collides with the ThinkPad config on master)
  br="$(git config -f .gitmodules "submodule.$sub.branch" || true)"
  [[ -z "$br" ]] && br="$(git -C "$sub" remote show origin 2>/dev/null | sed -n 's/.*HEAD branch: //p')"
  br="${br:-master}"
  if [[ -d "$live/.git" ]] && ! in_repo "$live"; then
    # live dir is its own clone (old setup) — commit + push there, then point the submodule at it
    if [[ -n "$(git -C "$live" status --porcelain)" ]]; then
      git -C "$live" add -A && git -C "$live" commit -qm "sync: $(hostname) $(date +%F)"
    fi
    if (( PUSH )); then
      safe_push "$live" "$br" || return
    fi
    git -C "$sub" fetch -q origin && git -C "$sub" checkout -q "$(git -C "$live" rev-parse HEAD)" 2>/dev/null \
      || warn "$sub: couldn't move to $live's commit"
  else
    if ! in_repo "$live" && [[ -d "$live" ]]; then
      for f in "$live"/*; do [[ -f "$f" && "$f" != *.bak* ]] && cp -a "$f" "$sub/"; done
    fi
    if [[ -n "$(git -C "$sub" status --porcelain)" ]]; then
      git -C "$sub" add -A && git -C "$sub" commit -qm "sync: $(hostname) $(date +%F)"
    fi
    # push even if clean — an earlier --no-push run may have left commits behind
    if (( PUSH )); then
      safe_push "$sub" "$br" || return
    fi
  fi
  ok "$sub"
}
sub_push config/kitty "$HOME/.config/kitty"
sub_push config/nvim  "$HOME/.config/nvim"

# ── Secret check (repo is public) ────────────────────────────
hdr "Checking for secrets"
git add -A
PAT='(ghp_|gho_|github_pat_)[A-Za-z0-9_]{20,}|sk-[A-Za-z0-9_-]{20,}|AKIA[0-9A-Z]{16}|xox[abpr]-[A-Za-z0-9-]{10,}|-----BEGIN [A-Z ]*PRIVATE KEY|(api[_-]?key|secret|token|passw(or)?d)[A-Za-z_]*[[:space:]]*[=:][[:space:]]*["'"'"']?[A-Za-z0-9/+_.-]{12,}'
HITS="$(git diff --cached -U0 | grep '^+' | grep -v '^+++' | grep -iEn "$PAT" | grep -viE 'your[_-]?(api|key|token)|example|placeholder|changeme|xxxx' || true)"
if [[ -n "$HITS" ]]; then
  git reset -q
  echo "$HITS" | cut -c1-160
  die "Found something that looks like a password/API key (shown above). Move it out of the file
     (e.g. into ~/.zshrc.local, which isn't synced) and run sync.sh again. Nothing was committed."
fi
ok "No secrets found"

# ── Commit + push ────────────────────────────────────────────
hdr "Saving"
if git diff --cached --quiet; then ok "Nothing changed — repo already matches this PC"; exit 0; fi
git diff --cached --stat | tail -1
git commit -qm "sync: $(hostname) $(date '+%F %H:%M')"
ok "Committed"
if (( PUSH )); then
  git push -q && ok "Pushed to GitHub" || die "Push failed — check your GitHub login (gh auth login)"
fi
