# Galileo Alpine

**A RAM-only Alpine Linux ISO for the Open Blockchain Development Kit.**
Boots offline, keeps nothing, and carries the bankonOS Chomsky build line: Bitcoin Core and Foundry on musl.

[Releases](https://github.com/openbdk/galileo-alpine/releases) ·
[openbdk/builder](https://github.com/openbdk/builder) ·
[bankonOS](https://github.com/cryptoAGI/bankonOS) Build G, "Galileo" ·
GPL-3.0-or-later

---

| | |
|---|---|
| **Runs from** | RAM. The root filesystem is a tmpfs. Nothing is written to any disk unless you run `lbu commit`, or `openbdk-bootstrap` puts the apk cache on a writable boot medium |
| **Boots** | BIOS (syslinux) and UEFI (GRUB), on screen and on the serial console `ttyS0` at 115200 |
| **Needs no network** | The core set and the complete set install from the ISO. Only the opt-in extras fetch: `galileo-complete --foundry`, `--oppenheimer`, and openbdk/builder |
| **Forgets** | `init_on_free=1` zeroes every freed page; at shutdown the RAM vault is shredded and zram reset |
| **Is built** | the way Alpine builds its own ISOs, with aports' `mkimage.sh` and a `galileo` profile. It is not a remaster |
| **Is checked** | by a boot test under KVM with no network device, whose result ships with each release |

## Two ways to boot: core and complete

The ISO carries everything; the boot decides how much of it goes into RAM.

| | core (default) | complete |
|---|---|---|
| How | boot as is | add `galileo=complete` to the kernel line, or run `galileo-complete` once booted |
| What | bash, doas, git, curl, jq, Tor and torsocks, cryptsetup, nftables, zram, zstd, Python, and the Galileo tools | core, plus Bitcoin Core, aria2, the benchmark, network and compression tools (`/etc/galileo/complete.world`) |
| Network | none | none. `--foundry` adds Foundry's pinned musl build, and that needs the network |
| Measured, 0.2.0 | see [Measured](#measured) | see [Measured](#measured) |

`galileo-complete --oppenheimer DIR` goes one step further. It hands over to
[bankonOS](https://github.com/cryptoAGI/bankonOS) Build O, **Oppenheimer**, which installs every
component of every bankonOS build that runs on Alpine. bankonOS is private, so the ISO does not carry
it: clone the `oppenheimer` branch with your credentials, then point `DIR` at the checkout.

## Ignition: Oppenheimer from the key

The boot menu also offers **Ignition**, bankonOS's codename for its installation programs. Ignition
installs bankonOS Build O, Oppenheimer, with AION and openBDK, from **the key**: a drive (any
filesystem, FAT included) that holds a `bankonOS/deploy` folder made by bankonOS's
`oppenheimer/make-deploy.sh`. Keep the key plugged in and pick:

| Label (BIOS prompt) | UEFI menu | Kernel word | What happens |
|---|---|---|---|
| `lts` (default) | Galileo (core) | — | the RAM system |
| `complete` | Galileo complete | `galileo=complete` | the complete set from the ISO, offline |
| `ignition` | Ignition: Oppenheimer complete | `ignition=complete` | finds the key; every module Alpine can run, in the background (`/var/log/ignition.log`) |
| `choose` | Ignition: choose modules | `ignition=choose` | finds the key; the chooser opens at root's console login |
| `plan` | Ignition: plan | `ignition=plan` | finds the key; the plan goes to `/var/log/ignition.log` |

`ignition-key` finds the key: it mounts each attached filesystem read-only, waiting up to 15 s for USB
storage, and keeps the one with `bankonOS/deploy/ignition.sh`. Ignition checks the key against its
`SHA256SUMS` before it unpacks anything. The modules fetch their packages over the network, and what
they install lands in RAM. The BIOS prompt waits 5 s and the UEFI menu 5 s.

## Boot sequence

```
firmware ─▶ syslinux (BIOS) / GRUB (EFI)      console on screen and serial ttyS0 115200
        ─▶ linux-lts + initramfs              init_on_free=1 slab_nomerge page_alloc.shuffle=1
        ─▶ Alpine init: modloop, root = tmpfs (diskless)
        ─▶ galileo.apkovl.tar.gz applied      overlay/ (this repository), with /etc/apk/world
        ─▶ the core set from the ISO into RAM (/etc/apk/world), no network needed
        ─▶ OpenRC, services started in parallel
             sysinit   devfs dmesg mdev hwdrivers modloop
             boot      … sysctl (galileo.conf hardening) bankon-amnesia (zram swap, RAM vault, no core dumps)
             default   networking (DHCP) galileo-firstboot
                         galileo=complete → galileo-complete
                         openbdk=1        → openbdk-bootstrap
        ─▶ login: root (tty1–6, ttyS0)
   shutdown ─▶ bankon-amnesia stop             shred the RAM vault, reset zram, drop caches
```

## On the ISO

| Tool | What it does |
|---|---|
| `bankon-ram` | RAM status, zram, compression and squashfs tests, CPU and memory benchmarks, network checks in the manner of Tails, the chronos clock, shred and wipe. The squashfs, lz4/lzop/xz and stress-ng/sysbench tests need the complete set |
| `bankon-amnesia` | amnesia as an OpenRC service: zram swap, a RAM vault at `/run/bankon-vault`, no core dumps, the wipe at shutdown |
| `bankon-share` | share by THOT / CID over BitTorrent, IPFS, Tor or Arweave, verified on arrival |
| `galileo-complete` | the complete set, offline; then Foundry or Oppenheimer if asked |
| `openbdk-bootstrap` | prepares the machine for openbdk/builder: bash, doas, the apk cache |
| `/opt/bankonme/builds` | the Chomsky build line (`chomsky.build`) and `hume.check`, which records what is installed |

Runtime hardening, from `/etc/sysctl.d/galileo.conf`: unprivileged BPF off and the BPF JIT hardened,
ptrace scoped to descendants, kexec disabled, kernel pointers and dmesg restricted, protected links,
FIFOs and regular files, reverse-path filtering, and no ICMP redirects or source routing.

## openBDK

`basher.sh` prepares an Alpine machine for `openbdk.install`, but it needs doas or sudo before it can
install them and it ends in an interactive bash, so it cannot run from init. `openbdk-bootstrap` does
the same work unattended, and with `openbdk=1` on the kernel line it runs at boot. bash and doas are
already on the ISO with a `wheel` rule, and the apk cache goes on the boot medium when that is
writable, so it survives a diskless reboot. `openbdk.install` then runs unchanged, with two notes:

- Its Foundry step uses `foundryup`, which fetches glibc binaries that do not run on Alpine. Use
  `galileo-complete --foundry` (or `chomsky.build foundry`), which installs Foundry's musl build, pinned by sha256.
- openbdk/builder is private, so the ISO does not carry it. Clone it with your credentials.

## Write it to a USB stick

```sh
sha256sum -c galileo-alpine-0.2.0-x86_64.iso.sha256
dd if=galileo-alpine-0.2.0-x86_64.iso of=/dev/sdX bs=4M conv=fsync status=progress
```

## Build and test

```sh
./sync-overlay.sh /path/to/bankonOS     # refresh the vendored parts; writes vendor.lock
./build.sh 0.2.0                        # podman or docker; → dist/*.iso and release/0.2.0/
./test/run-boot-test.sh dist/galileo-alpine-0.2.0-x86_64.iso | tee release/0.2.0/BOOT-TEST.txt
```

The boot test starts the ISO under KVM with **no network device**, logs in on the serial console and
checks the diskless root, amnesia, zram, bankon-ram, openbdk-bootstrap, an offline install of
bitcoind, `init_on_free`, the sysctl hardening, parallel OpenRC, and `galileo-complete`. It also
measures the boot and the memory, which is where the figures below come from.

## Measured

MEASURED_TABLE

## Releases

Each release is a GitHub Release with the ISO attached, and a folder in [`release/`](release/) with
its fingerprints: the sha256 and sha512 of the ISO, `MANIFEST.json` (the Alpine branch, the pinned
aports commit, this repository's commit and every apk on the ISO), `vendor.lock` (the bankonOS commit the
vendored tools came from, with a hash for each of those files) and `BOOT-TEST.txt`.

## License

The scripts and overlay in this repository are GPL-3.0-or-later, per openBDK's rule for its
Alpine-based infrastructure. The ISO redistributes Alpine Linux packages under their own licenses;
their sources are in [aports](https://gitlab.alpinelinux.org/alpine/aports), at the commit recorded
in each release's `MANIFEST.json`.
