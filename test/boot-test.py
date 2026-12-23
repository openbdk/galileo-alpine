#!/usr/bin/env python3
"""boot-test.py ISO — boot Galileo Alpine under QEMU/KVM, log in on the serial
console, and check the running system. Exit 0 only if every check passes.

Checks (each is a command whose output must match):
  diskless        root filesystem is a tmpfs (Alpine diskless mode)
  amnesia         bankon-amnesia service started (RAM vault mounted, core dumps off)
  zram            compressed swap in RAM is active
  bankon-ram      the toolkit runs
  bootstrap       openbdk-bootstrap completes (bash, doas, apk cache)
  offline-apk     bitcoind installs from the ISO with networking unplugged
  init_on_free    the kernel zeroes freed pages
  hardening       /etc/sysctl.d/galileo.conf is applied (unprivileged BPF off, ptrace scoped)
  parallel        OpenRC starts services in parallel
  complete        galileo-complete installs the complete set from the ISO, offline

Measured (printed; save the output as release/VERSION/BOOT-TEST.txt): seconds from
power-on to the login prompt, memory in use and packages in RAM after login, and the
same with the complete set.
Checks that an older ISO does not have fail; the measurements still print.
"""
import os, re, socket, subprocess, sys, time

iso = sys.argv[1]
NODE = sys.argv[sys.argv.index("--node") + 1] if "--node" in sys.argv else ""
SELF = "--self" in sys.argv   # images from galileo-alpine 0.3.0 on carry their source (openbdk-image)
sock_path = "/tmp/galileo-serial.sock"
if os.path.exists(sock_path):
    os.unlink(sock_path)

qemu = subprocess.Popen([
    "qemu-system-x86_64", "-enable-kvm", "-cpu", "host", "-m", "1536", "-smp", "2",
    "-cdrom", iso, "-boot", "d", "-display", "none",
    "-chardev", f"socket,id=s0,path={sock_path},server=on,wait=off", "-serial", "chardev:s0",
    # no network device: everything must come from the ISO
    "-nic", "none", "-no-reboot",
], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)

t0 = time.time()
for _ in range(50):
    if os.path.exists(sock_path):
        break
    time.sleep(0.2)
s = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
s.connect(sock_path)
s.settimeout(1)
log = open("/tmp/galileo-boot.log", "w")
buf = ""

def read_until(pattern, timeout):
    global buf
    end = time.time() + timeout
    while time.time() < end:
        try:
            chunk = s.recv(4096).decode(errors="replace")
            buf += chunk
            log.write(chunk); log.flush()
        except socket.timeout:
            pass
        m = re.search(pattern, buf)
        if m:
            out = buf[:m.end()]
            buf = buf[m.end():]
            return out
    raise TimeoutError(f"waited {timeout}s for {pattern!r}")

def run(cmd, timeout=120):
    s.sendall((f"{cmd}; echo __RC=$?__\n").encode())
    out = read_until(r"__RC=\d+__", timeout)
    rc = int(re.search(r"__RC=(\d+)__", out).group(1))
    read_until(r"# $", 10)
    return rc, out

def resync():
    """After a timeout the shell may still be busy: interrupt it, then wait for a
    marker that only a fresh command can print (the echoed line does not match)."""
    global buf
    s.sendall(b"\x03")
    time.sleep(1)
    tag = f"__SYNC{len(results) + len(metrics)}"
    s.sendall(f"echo {tag}_$((1+1))__\n".encode())
    read_until(re.escape(tag) + r"_2__", 30)
    read_until(r"# $", 10)

results = []
metrics = []
def measure(name, cmd, unit=""):
    # the value is wrapped in a marker: bash writes bracketed-paste escapes and \r
    # around output on a serial tty, so a bare number cannot be matched reliably
    try:
        rc, out = run(f"echo __V=$({cmd})__")
        m = re.findall(r"__V=\s*(\d+(?:\.\d+)?)\s*__", out)
        value = m[-1] if rc == 0 and m else "n/a"
    except TimeoutError:
        value = "n/a"
        resync()
    metrics.append((name, value, unit))
    print(f"  {name:<28} {value} {unit}")

def check(name, cmd, must, timeout=120):
    try:
        rc, out = run(cmd, timeout)
        ok = rc == 0 and re.search(must, out) is not None
    except TimeoutError as e:
        ok, out = False, str(e)
        resync()
    results.append((name, ok))
    print(f"  {'PASS' if ok else 'FAIL'}  {name}")
    if not ok:
        print("        " + out.strip().replace("\n", "\n        ")[-600:])

try:
    read_until(r"login: ", 240)
    boot_s = time.time() - t0
    s.sendall(b"root\n")
    read_until(r"# $", 30)
    run("stty cols 200; export PS1='# '")
    metrics.append(("boot to login", f"{boot_s:.1f}", "s"))
    print(f"  {'boot to login':<28} {boot_s:.1f} s")
    measure("memory in use after login", "free -m | awk '/^Mem:/ {print $3}'", "MB")
    measure("packages in RAM after login", "apk info | wc -l")
    check("diskless", "awk '$2==\"/\"{print $3}' /proc/mounts", r"tmpfs")
    check("amnesia", "bankon-amnesia status", r"RAM vault mounted\s+yes[\s\S]*core dumps off\s+yes")
    check("zram", "grep zram /proc/swaps", r"/dev/zram")
    check("bankon-ram", "bankon-ram status | head -20", r"diskless\s+yes")
    check("bootstrap", "openbdk-bootstrap root", r"ready for openbdk/builder")
    if NODE:   # an openBDK node image: its default boot entry brings the node up (galileo-firstboot → openbdk-node)
        check("node-listed", "openbdk-node list", NODE)
        rc, cmdline = run("cat /proc/cmdline")
        if "node.mode=usb" in cmdline:
            # a role RAM cannot hold boots to its USB entry; with no OPENBDK-DATA partition attached it must say so
            check("node-entry", "cat /proc/cmdline", rf"node={NODE} node\.mode=usb")
            check("node-needs-data", "for i in $(seq 40); do grep -q OPENBDK-DATA /var/log/openbdk-node.log 2>/dev/null && break; sleep 3; done; cat /var/log/openbdk-node.log", r"no partition labelled OPENBDK-DATA", 200)
            check("node-plan", f"openbdk-node plan {NODE} --usb", rf"role\s+{NODE}")
        else:
            check("node-entry", "cat /proc/cmdline", rf"node={NODE} node\.mode=ram")
            check("node-up", f"for i in $(seq 80); do openbdk-node status | grep -q 'process  running' && break; sleep 3; done; openbdk-node status; tail -n 8 /var/log/openbdk-node.log /var/log/openbdk-{NODE}.log 2>/dev/null",
                  rf"role\s+{NODE}[\s\S]*mode\s+ram[\s\S]*process\s+running", 300)
    if SELF:   # the image carries its own source and can build bankon.iso and node images from it (openbdk-image)
        check("carries-source", "openbdk-image source", r"galileo-alpine [0-9a-f]{40}")
        check("plans-bankon", "openbdk-image plan bankon 2026.11.09", r"builds\s+bankon-2026\.11\.09\.iso")
        check("plans-bdk6", "openbdk-image plan node bdk6-devnet", r"builds\s+openbdk-bdk6-devnet-")
    check("offline-apk", "for i in $(seq 60); do apk add -q bitcoin bitcoin-cli 2>/dev/null && break; sleep 2; done; bitcoind -version | head -1", r"Bitcoin Core", 300)
    check("init_on_free", "cat /proc/cmdline", r"init_on_free=1")
    if SELF:
        check("podman-offline", "for i in $(seq 60); do apk add -q podman 2>/dev/null && break; sleep 2; done; podman --version", r"podman version", 300)
    # keys only galileo.conf changes from the kernel's defaults, with their exact values
    check("hardening", "echo $(sysctl -n kernel.unprivileged_bpf_disabled kernel.kexec_load_disabled fs.protected_regular kernel.yama.ptrace_scope)",
          r"(?:^|[^\d ])1 1 2 1(?:[^\d ]|$)")
    check("parallel", "grep '^rc_parallel=' /etc/rc.conf", r'rc_parallel="YES"')
    check("complete", "galileo-complete && command -v stress-ng sysbench tcpdump aria2c", r"complete set: (\d+) of \1 installed", 300)
    measure("memory in use with complete", "free -m | awk '/^Mem:/ {print $3}'", "MB")
    measure("packages in RAM with complete", "apk info | wc -l")
finally:
    try:
        s.sendall(b"poweroff\n")
        time.sleep(5)
    except OSError:
        pass
    qemu.kill()

failed = [n for n, ok in results if not ok]
print(f"\n{len(results) - len(failed)}/{len(results)} passed" + (f" — failed: {', '.join(failed)}" if failed else ""))
sys.exit(1 if failed or not results else 0)
