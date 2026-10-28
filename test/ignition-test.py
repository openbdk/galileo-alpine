#!/usr/bin/env python3
"""ignition-test.py ISO KEY.img — boot Galileo Alpine with a key attached, choose the `plan` entry
at the BIOS boot prompt, and check that Ignition found the key, verified it and wrote the plan.

KEY.img is a disk image whose filesystem holds bankonOS/deploy (made by bankonOS's
oppenheimer/make-deploy.sh). There is no network device: the plan must come from the key alone.

Checks:
  menu        the boot prompt lists the Ignition entries (on the screen: ISOLINUX does not copy SAY
              lines to the serial port, so they are read from VGA text memory)
  cmdline     the kernel was started with ignition=plan
  key         ignition-key found and mounted the key read-only
  verified    Ignition checked the key against its SHA256SUMS
  plan        oppenheimer.install wrote its plan for Alpine (/var/log/ignition.log)
"""
import os, re, socket, subprocess, sys, time

iso, key = sys.argv[1], sys.argv[2]
sock_path = "/tmp/ignition-serial.sock"
mon_path = "/tmp/ignition-monitor.sock"
for p in (sock_path, mon_path):
    if os.path.exists(p):
        os.unlink(p)
qemu = subprocess.Popen([
    "qemu-system-x86_64", "-enable-kvm", "-cpu", "host", "-m", "1536", "-smp", "2",
    "-cdrom", iso, "-boot", "d", "-display", "none",
    "-drive", f"file={key},format=raw,if=virtio,readonly=on",
    "-chardev", f"socket,id=s0,path={sock_path},server=on,wait=off", "-serial", "chardev:s0",
    "-monitor", f"unix:{mon_path},server=on,wait=off",
    "-nic", "none", "-no-reboot",
], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
for _ in range(50):
    if os.path.exists(sock_path):
        break
    time.sleep(0.2)
s = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
s.connect(sock_path)
s.settimeout(1)
log = open("/tmp/ignition-boot.log", "w")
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

def run(cmd, timeout=60):
    s.sendall((f"{cmd}; echo __RC=$?__\n").encode())
    out = read_until(r"__RC=\d+__", timeout)
    rc = int(re.search(r"__RC=(\d+)__", out).group(1))
    read_until(r"# $", 10)
    return rc, out

def screen():
    """the VGA text screen (80x25 at 0xb8000), as the person at the machine sees it"""
    m = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
    m.connect(mon_path); m.settimeout(2)
    dump = "/tmp/ignition-vga.bin"
    m.sendall(f'pmemsave 0xb8000 4000 "{dump}"\n'.encode())
    for _ in range(20):
        if os.path.exists(dump) and os.path.getsize(dump) == 4000:
            break
        time.sleep(0.25)
    m.close()
    chars = open(dump, "rb").read()[0::2].decode("cp437")
    return "\n".join(chars[i:i + 80].rstrip() for i in range(0, 2000, 80))

results = []
def check(name, ok, detail=""):
    results.append((name, ok))
    print(f"  {'PASS' if ok else 'FAIL'}  {name}")
    if not ok and detail:
        print("        " + detail.strip().replace("\n", "\n        ")[-900:])

try:
    read_until(r"boot: ", 60)
    menu = screen()
    check("menu", all(w in menu for w in ("Ignition: Oppenheimer complete", "Ignition: choose modules", "Ignition: plan")), menu)
    s.sendall(b"plan\r")
    read_until(r"login: ", 240)
    s.sendall(b"root\n")
    read_until(r"# $", 30)
    run("stty cols 200; export PS1='# '")
    rc, out = run("cat /proc/cmdline")
    check("cmdline", "ignition=plan" in out, out)
    rc, out = run("grep ' /media/ignition-' /proc/mounts")
    check("key", rc == 0 and " ro," in out, out)
    # the plan runs in the background from galileo-firstboot (ignition.sh, which execs
    # oppenheimer.install under the same pid): wait for it to finish
    out = ""
    for _ in range(90):
        rc, out = run("cat /var/log/ignition.log 2>/dev/null; pgrep -f 'ignition.sh|oppenheimer.install' >/dev/null && echo __RUNNING__")
        if "__RUNNING__" not in out.replace("echo __RUNNING__", ""):
            break
        time.sleep(2)
    check("verified", "matches SHA256SUMS" in out, out)
    check("plan", re.search(r"chain-toggles", out) is not None and "Traceback" not in out, out)
except TimeoutError as e:
    print(f"  FAIL  {e}")
    results.append(("boot", False))
finally:
    qemu.kill()

passed = sum(ok for _, ok in results)
print(f"\nignition-test: {passed}/{len(results)} checks passed")
sys.exit(0 if results and passed == len(results) else 1)
