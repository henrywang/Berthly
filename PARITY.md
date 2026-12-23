# CLI parity

How Berthly's GUI maps onto [Apple's `container`](https://github.com/apple/container)
CLI, subcommand by subcommand — and the few places it deliberately doesn't.

> Audited against **container CLI 1.8.0** (2026-12-23). When a change closes or
> opens a gap, update this file in the same commit.

## Containers

| CLI | Berthly |
|---|---|
| `create` | Run sheet with "create only" (provision, leave stopped) |
| `run` | Run sheet — detached or attached foreground |
| `start` / `stop` | Row hover buttons, detail toolbar, menu bar |
| `kill` | "Force Kill" on a running container (SIGKILL) |
| `delete` / `prune` | Row/detail Delete; System → Clean Up |
| `list` | Compute sidebar + list (running and stopped) |
| `inspect` | Detail view Overview/Config tabs |
| `logs` / `logs --boot` | Logs tab with follow, filter, wrap, copy; Output/Boot source picker |
| `stats` | Live CPU/memory/network charts in the detail view; CPU is a percentage of one core, the CLI's `cpuUtilization` × 100 (#235) |
| `exec` | Integrated terminal tab (SwiftTerm) |
| `copy` | Copy Files sheet, both directions |
| `export` | Export Filesystem… save panel (writes `<name>-rootfs.tar`) |
| `commit` | Commit to Image… sheet (detail header and row menu), running or stopped |

The Run/Create sheet exposes the full flag surface: env + env-file, ports,
volumes, mounts, tmpfs, networks with DNS aliases (`alias=`), labels, entrypoint, workdir, user/uid/gid,
cpus/memory, capabilities add/drop, kernel boot arguments (`--kernel-arg`),
ulimits, DNS (nameserver, domain, search, options, no-dns), platform/os/arch,
read-only rootfs, init process, cidfile, interactive/tty, ssh, shm-size,
Rosetta, virtualization. As in the 1.6.1 CLI
([apple/container#2422](https://github.com/apple/container/pull/2422)), the
platform is inferred from the image when Platform is left at its default, so
an amd64-only image runs under Rosetta. A GUI app launched from Finder doesn't
inherit a shell's `CONTAINER_DEFAULT_PLATFORM`, so multi-platform images
default to the host. DNS fields left empty fall back to the `[container.dns]`
defaults in `config.toml` (new in 1.7.1,
[apple/container#1614](https://github.com/apple/container/pull/1614)). A value
in the sheet overrides them, like the CLI's flags. Out-of-range cpus or memory
get the CLI's own error, since 1.7.1 validates both on the client.

## Images

| CLI | Berthly |
|---|---|
| `build` | Build sheet (context, Dockerfile, tag, platform, build args, labels, target, no-cache, secrets, ssh, cpus/memory, pull) with streaming logs |
| `pull` / `push` | Pull/Push sheets with progress; per-platform and insecure-registry options |
| `save` / `load` | Save/Load OCI tar archive sheets |
| `tag` | Tag sheet |
| `delete` / `prune` | Row/detail Delete; Prune… in the Images toolbar; System → Clean Up |
| `list` / `inspect` | Images list + detail view (variants, config, history) |

Berthly additionally persists each image's build context and settings, so
**Rebuild** re-runs a build without re-entering anything — no CLI equivalent.

Also CLI-less: **update detection** (a background registry HEAD comparison
badges images whose tag has a newer digest, plus the containers running them)
and **Recreate with Latest Image** on a container (pull, then delete/recreate
from its stored configuration, restoring the prior run state) — the CLI would
need a manual `pull` + `delete` + a re-typed `run` for the same result.

Like the CLI since 1.8.0
([apple/container#2628](https://github.com/apple/container/pull/2628)), Load and
Commit refuse an archive that would replace the init or builder image. The
upstream check is in the `image load` command rather than `ClientImage.load`, so
Berthly runs its own copy (`ImageArchiveIndex`).

## Registries

`login`, `logout`, `list` — the Registries page, using the same Keychain
entries as the CLI.

## Machines

| CLI | Berthly |
|---|---|
| `create` | Machine sheet (image, name, cpus, memory, home-mount, no-boot, set-default, account: user/uid/gid/home) |
| `delete` / `stop` | Row/detail actions |
| `list` / `inspect` | Sidebar + detail view |
| `logs` / `logs --boot` | Logs tab with Output/Boot source picker |
| `run` | Terminal tab (login shell in the machine) |
| `set` | Edit sheet (cpus, memory, home-mount; applies on next boot) |
| `set-default` | Set Default action with exclusive badge |

## Volumes & networks

`create`, `delete`, `list`, `inspect`, `prune` — dedicated pages, create
sheets, and Prune… in the Networks toolbar. Volume pruning stays behind its
own explicitly-confirmed action (System → Disk Usage): an unattached volume
can hold real data, so it never rides along with bulk cleanup.

Since 1.8.0 the daemon creates named volumes with ordered journaling unless the
`journal` option says otherwise
([apple/container#2588](https://github.com/apple/container/pull/2588)). Berthly
doesn't send that option, so its new volumes are journaled; `journal=none` and
the other modes stay a CLI affair. Existing volumes keep the mode they were
created with.

## Builder

`start`, `stop`, `status`, `delete` — the System page's Builder section
(status badge, Start on a stopped builder, Stop, Delete-with-cache-reset).
Builds also start the builder on demand, like the CLI.

1.6.0 moved `build`/`builder` out of the core CLI into a plugin
([apple/container#2298](https://github.com/apple/container/pull/2298)). Berthly
is unaffected: it builds in-process through the `ContainerBuild` library and
bootstraps the buildkit container itself, never invoking either command
(verified against a 1.6.1 daemon in #196). Like the CLI, it gives the builder
the `[container.dns]` defaults, or the network gateway's resolver when none are
set, and recreates the builder when its DNS changes (#233).

1.8.0 made the builder's debug mode opt-in
([apple/container#2621](https://github.com/apple/container/pull/2621)), because
it opens unauthenticated debug endpoints. Berthly follows `[build] debug` in
`config.toml` (default off) and recreates a builder whose debug setting differs,
as the CLI does. The per-command `--debug` has no GUI equivalent.

## System

| CLI | Berthly |
|---|---|
| `start` / `stop` / `status` | Daemon controls + connection state throughout the app |
| `df` | Disk usage cards with reclaimable-space breakdown |
| `kernel` | Kernel info |
| `logs` | Daemon Logs viewer |
| `property` | System properties list, including the `container.dns.*` defaults (#234) |
| `version` | Versions shown on the System page |

## Deliberate gaps

Expert or scripting-oriented flags and commands the GUI intentionally leaves
to the CLI:

- **`system dns`** — registering a local DNS domain is a one-time setup step
  that needs an administrator password and writes `/etc/resolver`; run
  `sudo container system dns create <domain>` instead. Berthly removed its
  Local DNS section (#251), which was also the only place it ran the
  `container` CLI as root. Container DNS settings (the run sheet's DNS
  fields, network aliases, the `container.dns.*` defaults) are unaffected.
- **`kill --signal` / `stop --signal --time`** — the GUI offers force-kill
  (SIGKILL) as the unwedge action and default stop only; arbitrary signals
  and custom stop timeouts stay a CLI affair.
- **`clean`** — new in 1.4.1 ([apple/container#1949](https://github.com/apple/container/pull/1949);
  fix for read-only named-volume mounts in
  [#2228](https://github.com/apple/container/pull/2228)). Runs an fstrim on a
  *running* container's rootfs and its non-read-only block mounts (named
  volumes), reclaiming unused blocks from their sparse backing images — no
  data is deleted, so it's unrelated to `delete`/`prune`. It's the same trim
  behind Disk Usage's reclaimable-space numbers, but scoped to one running
  container rather than something the disk view can drive. Since 1.8.0 the
  runtime also does this hourly on its own
  ([#2380](https://github.com/apple/container/pull/2380)). Reachable over
  the same XPC client Berthly already uses (`ContainerClient.clean(id:)`);
  a niche maintenance op, not exposed.
- **`--publish-socket`** on run/create — forwarding a Unix socket
  host↔container is niche enough to omit from the sheet (the sole run flag
  not exposed).
- **`list --label`** — new in 1.8.0
  ([apple/container#2435](https://github.com/apple/container/pull/2435)). A
  scripting filter; the Compute list has its own search.
- **`builder start -c/-m`** — the GUI starts the builder with the configured
  default resources; change them via system properties instead.
- **`logs -n`** — the viewer streams the full log with follow/filter and an
  internal 5,000-line cap; a tail-count option adds nothing in a scrolling UI.
- **`--masked-path` / `--read-only-path`** on run/create — the CLI flag
  surface landed in 1.2.1 ([apple/container#2069](https://github.com/apple/container/pull/2069)),
  on top of the `ContainerConfiguration` support added in 1.2.0
  ([apple/container#1996](https://github.com/apple/container/pull/1996)).
  Both flags are marked `[EXPERIMENTAL]` upstream ("subject to change") in
  both source and `--help` text. Still genuinely expert, security-sensitive
  sandbox tuning with no identified Berthly use case (spike: #80). Revisit
  once upstream stabilizes the flags.
- **`cluster`** (formerly `k8s`) — local Kubernetes cluster management, added
  in 1.2.1 ([apple/container#2044](https://github.com/apple/container/pull/2044))
  as an explicitly experimental plugin and renamed in 1.6.1
  ([apple/container#2427](https://github.com/apple/container/pull/2427)). Not
  a parity gap Berthly intends to close: the entire post-`create` workflow is
  `kubectl`, leaving no meaningful GUI surface to add, and the command is
  still `EXPERIMENTAL`. Driving `create` natively is also blocked for the
  default CNI: `loadKindnetManifest` locates the bundled kindnet manifest via
  `pluginLoader.findPlugin(forExecutable: CommandLine.executablePath)`, which
  fails for Berthly's own binary since it isn't a registered plugin. 1.5.0's
  `--cni <path>` ([apple/container#2254](https://github.com/apple/container/pull/2254))
  and `--cni none` ([#2277](https://github.com/apple/container/pull/2277),
  1.6.0) skip that lookup, but only by making the user supply or install the
  CNI themselves. 1.5.0 also removed `k8s start`
  ([#2290](https://github.com/apple/container/pull/2290)), and 1.6.0 added
  worker nodes (`--workers`, [#2276](https://github.com/apple/container/pull/2276)).
  1.7.1 replaced `load-image` with `cluster run --shared-image-store`
  ([#2437](https://github.com/apple/container/pull/2437)), made `cluster ls`
  one row per cluster with `--nodes` for the old view
  ([#2451](https://github.com/apple/container/pull/2451)), and added per-worker
  cpus/memory ([#2448](https://github.com/apple/container/pull/2448)).
  Berthly treats cluster node containers as infrastructure (hidden from the
  Compute list, protected from prune) so they don't get caught by unrelated
  container-management actions; it recognizes both the 1.6.1 `plugin=cluster`
  label and the earlier `plugin=k8s` (#204). Since 1.7.1 the CLI also skips
  cluster nodes in `ls`, `start`, `stop`, `kill`, `delete` and `prune`
  ([#2462](https://github.com/apple/container/pull/2462)). Revisit only if
  upstream both drops EXPERIMENTAL and exposes cluster operations over the XPC
  API. 1.7.1 adds a `container-core-clusters` XPC service (`ClusterClient`),
  but it only creates, gets, lists and deletes cluster records; it doesn't
  provision nodes, and the command is still EXPERIMENTAL.
- **`--scheme http` on run/machine create against an internal registry** — 1.3.0
  ([apple/container#2100](https://github.com/apple/container/pull/2100)) removed
  the `auto` scheme and its localhost/private-IP detection. Berthly restores that
  detection for the single-host pull/push/recreate/login paths
  (`RegistrySchemeResolver`), but run/create pass one scheme that also covers the
  init-image fetch, so plain HTTP there needs the "Allow insecure registry"
  toggle. `pull` then `run` the local image for the same result without it.
  Since 1.3.1 (containerization 0.42.0, CVE-2026-65388) `RegistryClient` also
  refuses the token exchange whenever an http registry answers with a
  `WWW-Authenticate` challenge — credentials or not — so the restored `http`
  detection only carries a registry that never asks for auth; one that does
  (htpasswd, token) is unreachable over plain HTTP, sign-in included
  (`signInRegistry` maps that to a clear message; #139).
- **Output formatting** (`--format json|yaml|toml`, `--quiet`, `--cidfile`,
  `--debug`) — scripting conveniences with no GUI meaning.
- **`stats` as a fleet-wide table** — Berthly shows richer per-container
  charts instead; an all-containers dashboard would be a new feature, not a
  parity item.
- **`kernel set`** — Berthly installs the default kernel on first daemon
  start, so switching to a non-default kernel binary or archive is left to the
  CLI (#249).
