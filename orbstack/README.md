# t3os in OrbStack, on a Mac with Apple silicon

This branch of a fork puts the t3os layer on Ubuntu 26.04 for ARM in an OrbStack machine.
The t3os project does not support it. Do not report its problems there.

```sh
orbstack/create.sh          # makes the machine `t3os` and installs everything in it
```

The machine is isolated. It sees no files of the Mac and no other OrbStack machines.
`T3OS_MEMORY`, `T3OS_CPUS` and `T3OS_DISK` change its limits (8G, 4 and 64G).

## What is in it

- a private screen, mouse and keyboard for each agent session
- Google Chrome, Claude Code, Codex and the dev tools of t3os, all for ARM
- the notes for agents, in [AGENTS.md](AGENTS.md)

T3 Code is installed only with `T3OS_T3CODE=1`. That path has not been tested.

## What is left out

- the kernel, disks, firewall, Wi-Fi, watchdogs, SSH settings and Tailscale
- the kernel settings in `90-t3os.conf`. All OrbStack machines share one kernel, so they would change the others too.
- the notice about new t3os releases. A release is for Intel and AMD.
- the GPU. The screens are drawn by the processor.

## Check it

Two sessions open Chrome and type at the same time, each on its own screen:

```sh
orb -m t3os -u agent python3 /opt/t3os-src/orbstack/check.py /tmp
```

## Take a new t3os release

```sh
git fetch upstream --tags
git merge v0.0.9            # the new release
orbstack/create.sh          # runs again on the same machine
```

Then compare [AGENTS.md](AGENTS.md) with `stick/root/etc/t3os/AGENTS.md`. It is a changed copy.
