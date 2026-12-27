#!/usr/bin/env bash
# Makes a t3os machine in OrbStack on this Mac, and runs install.sh in it.
#   orbstack/create.sh [name]        default: t3os
# The machine is isolated: no files of the Mac, no SSH agent, no other machines.
# Safe to run again: a machine that is there is kept, and install.sh runs again.
# Limits: T3OS_MEMORY (8G), T3OS_CPUS (4), T3OS_DISK (64G).
set -euo pipefail
name=${1:-t3os}
here=$(cd "$(dirname "$0")/.." && pwd)
if ! orb info "$name" >/dev/null 2>&1; then
  orb create --isolated --isolate-network --memory "${T3OS_MEMORY:-8G}" --cpus "${T3OS_CPUS:-4}" \
    --disk "${T3OS_DISK:-64G}" --user agent ubuntu:resolute "$name"
fi
COPYFILE_DISABLE=1 tar -C "$here" -cf - bin docs orbstack stick/install-linux-user.sh stick/root README.md UPDATING.md VERSION |
  orb -m "$name" -u root sh -c 'rm -rf /opt/t3os-src && mkdir -p /opt/t3os-src && tar -C /opt/t3os-src --no-same-owner -xf -'
orb -m "$name" -u root env T3OS_USER=agent T3OS_T3CODE="${T3OS_T3CODE:-0}" bash /opt/t3os-src/orbstack/install.sh
