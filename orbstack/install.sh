#!/usr/bin/env bash
# Puts the t3os layer on an Ubuntu 26.04 machine in OrbStack, as root in the machine.
# create.sh runs it. Safe to run again.
#
# Left out, because OrbStack owns it or the machine has none: kernel, disks, swap,
# firewall, Wi-Fi, watchdogs, SSH, Tailscale, and sysctl. All OrbStack machines share one
# kernel, so /etc/sysctl.d/90-t3os.conf must never get here: it would change the others.
set -Eeuo pipefail
[[ $(systemd-detect-virt) != none && $(uname -r) == *orbstack* ]] || {
  echo "This is not an OrbStack machine. Nothing was changed." >&2; exit 1; }
user=${T3OS_USER:?}
home=$(getent passwd "$user" | cut -d: -f6)
src=$(cd "$(dirname "$0")/.." && pwd)
root=$src/stick/root
export DEBIAN_FRONTEND=noninteractive NEEDRESTART_MODE=l
apt=(apt-get -y -o DPkg::Lock::Timeout=600 -o Dpkg::Options::=--force-confdef -o Dpkg::Options::=--force-confold)
say() { printf '\n== %s\n' "$*"; }
tool_path="export PATH=\"\$HOME/.local/bin:\$HOME/.cargo/bin:\$HOME/go/bin:\$HOME/.local/share/vite-plus/bin:\$HOME/.local/share/pnpm/bin:\$HOME/.bun/bin:\$HOME/.opencode/bin:\$HOME/.vite-plus/bin:\$PATH\""
as_user() {
  env -i -C "$home" HOME="$home" USER="$user" LOGNAME="$user" SHELL=/bin/bash PATH="$PATH" \
    XDG_RUNTIME_DIR="/run/user/$(id -u "$user")" DBUS_SESSION_BUS_ADDRESS="unix:path=/run/user/$(id -u "$user")/bus" \
    runuser -u "$user" -- bash -lc "set -o pipefail; $tool_path; $1"
}

say "files"
files=(etc/systemd/user etc/xdg/t3os etc/gtk-3.0/settings.ini etc/gtk-4.0/settings.ini etc/codex/hooks.json
  etc/claude-code/managed-settings.json etc/tmpfiles.d/t3os-spaces.conf etc/security/limits.d/90-t3os.conf
  etc/systemd/user.conf.d/90-t3os.conf etc/apt/preferences.d/no-snapd
  usr/share/glib-2.0/schemas/90_t3os.gschema.override usr/local/bin usr/local/share
  usr/local/lib/t3os usr/local/sbin/t3os-desktop-setup)
tar -C "$root" -cf - "${files[@]}" | tar -C / --no-same-owner -xf -
(cd "$root" && find "${files[@]}" -type f -print0) | (cd / && xargs -0 chmod u=rwX,go=rX)
chmod 755 /usr/local/bin/* /usr/local/sbin/t3os-desktop-setup /usr/local/lib/t3os/{panel,release}
install -m 755 "$src/bin/t3os-doctor" /usr/local/bin/t3os-doctor
install -D -m 644 "$src/orbstack/AGENTS.md" /etc/t3os/AGENTS.md
printf 'T3OS_USER=%s\nT3OS_INSTALL_PING=0\n' "$user" >/etc/t3os/settings
# A release of t3os is for PCs with an Intel or AMD processor. No session may offer it here.
python3 - <<'PY'
import json
for path in ("/etc/claude-code/managed-settings.json", "/etc/codex/hooks.json"):
    with open(path) as file:
        data = json.load(file)
    for group in data["hooks"]["SessionStart"]:
        group["hooks"] = [h for h in group["hooks"] if "t3os update" not in h["command"]]
    data["hooks"]["SessionStart"] = [g for g in data["hooks"]["SessionStart"] if g["hooks"]]
    with open(path, "w") as file:
        json.dump(data, file, indent=2)
PY
echo "$user ALL=(ALL) NOPASSWD:ALL" >/etc/sudoers.d/90-t3os
chmod 440 /etc/sudoers.d/90-t3os

say "packages"
# shellcheck source=stick/root/usr/local/lib/t3os/packages.sh
. /usr/local/lib/t3os/packages.sh
"${apt[@]}" update
"${apt[@]}" install curl ca-certificates
add_github_source
"${apt[@]}" update
"${apt[@]}" install "${base_packages[@]}"
ln -sf /usr/bin/fdfind /usr/local/bin/fd

say "user"
as_user true
grep -Fxq "$tool_path" "$home/.bashrc" || sed -i "1i $tool_path" "$home/.bashrc"
loginctl enable-linger "$user"
until [[ -S /run/user/$(id -u "$user")/bus ]]; do sleep 1; done
as_user 'mkdir -p ~/Code'

say "agent screens"
/usr/local/sbin/t3os-desktop-setup --enable-services

say "agents and tools"
as_user 'command -v claude >/dev/null || curl -fsSL https://downloads.claude.ai/claude-code-releases/bootstrap.sh | bash -s latest'
as_user 'command -v codex >/dev/null || curl -fsSL https://chatgpt.com/codex/install.sh | CODEX_NON_INTERACTIVE=1 sh'
as_user 'command -v vp >/dev/null || curl -fsSL https://vite.plus | bash'
as_user 'command -v uv >/dev/null || curl -fsSL https://astral.sh/uv/install.sh | UV_NO_MODIFY_PATH=1 sh'
tools=ok
as_user "bash $src/stick/install-linux-user.sh" || tools="incomplete, see above"
as_user 'npx -y playwright@latest install-deps chromium' || tools="incomplete, see above"
if [[ ${T3OS_T3CODE:-0} == 1 ]]; then
  as_user 'curl -fsSL https://t3.codes/install.sh | sh && t3 up --lan --yes'
fi

say "screens of $user"
# The password for viewers. It stays in the machine.
as_user 'mkdir -p ~/.config/t3os && umask 077 && cd ~/.config/t3os &&
  { [ -s vnc-password ] || python3 -c "import secrets
print(\"\".join(secrets.choice(\"abcdefghijkmnopqrstuvwxyz23456789\") for _ in range(8)), end=\"\")" >vnc-password; } &&
  vncpasswd -f <vnc-password >vncpasswd'
systemd-tmpfiles --create /etc/tmpfiles.d/t3os-spaces.conf || true
as_user 'systemctl --user daemon-reload &&
  systemctl --user enable --now t3os-display t3os-wm t3os-panel t3os-spaced t3os-update-agents.timer'
as_user 'claude mcp remove --scope user desktop >/dev/null 2>&1
  claude mcp add --scope user desktop -- /usr/bin/python3 /usr/local/lib/t3os/desktop_mcp.py'
as_user 'grep -q "^\[mcp_servers.desktop\]" ~/.codex/config.toml 2>/dev/null || { mkdir -p ~/.codex && cat >>~/.codex/config.toml <<TOML

[mcp_servers.desktop]
command = "/usr/bin/python3"
args = ["/usr/local/lib/t3os/desktop_mcp.py"]
default_tools_approval_mode = "approve"
TOML
}'
say "done. Dev tools: $tools"
