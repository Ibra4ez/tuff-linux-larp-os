#!/usr/bin/env python3
"""Boot the image from an emulated USB stick, type on an emulated USB keyboard,
and check fastfetch, memory use and shutdown. Usage: test.py uefi|bios RAM_MB"""
import glob, os, re, socket, subprocess, sys, time

mode, ram = sys.argv[1], sys.argv[2]
sock, log = f"/tmp/{mode}.sock", f"out/{mode}-serial.log"
cmd = ["qemu-system-x86_64", "-m", ram, "-smp", "4", "-net", "none",
       "-display", "none", "-serial", "stdio",
       "-monitor", f"unix:{sock},server,nowait",
       "-device", "qemu-xhci", "-device", "usb-kbd",
       "-drive", "if=none,id=stick,format=raw,readonly=on,file=out/tuff-linux-larp-os.img",
       "-device", "usb-storage,drive=stick,bootindex=0"]
if os.access("/dev/kvm", os.W_OK):
    cmd += ["-enable-kvm", "-cpu", "host"]
if mode == "uefi":  # a high-resolution laptop panel
    cmd += ["-vga", "none", "-device", "VGA,xres=2880,yres=1800,vgamem_mb=64"]
    cmd += ["-drive", "if=pflash,format=raw,readonly=on,file=/usr/share/OVMF/OVMF_CODE_4M.fd",
            "-drive", "if=pflash,format=raw,snapshot=on,file=/usr/share/OVMF/OVMF_VARS_4M.fd"]

with open(log, "wb") as f:
    vm = subprocess.Popen(cmd, stdin=subprocess.PIPE, stdout=f)

def output():
    text = open(log, "rb").read().decode("utf-8", "replace")
    return re.sub(r"\x1b\[[0-9;?]*[A-Za-z]", "", text)

def fail(why):
    vm.kill()
    print(output()[-6000:])
    sys.exit(f"{mode}: FAILED: {why}")

def wait(pattern, secs, film=None):
    end = time.time() + secs
    while time.time() < end:
        if film:
            frame(film)
        m = re.search(pattern, output(), re.S)
        if m:
            return m
        if vm.poll() is not None:
            fail(f"VM exited while waiting for {pattern!r}")
        time.sleep(0.3)
    fail(f"timed out waiting for {pattern!r}")

def monitor(line):
    with socket.socket(socket.AF_UNIX) as s:
        s.connect(sock)
        s.sendall(line.encode() + b"\n")
        time.sleep(0.3)
        s.recv(65536)

def usb_type(text):
    for ch in text:
        monitor("sendkey " + {" ": "spc", "\n": "ret", "/": "slash", ">": "shift-dot"}.get(ch, ch))

def screenshot(name):
    monitor(f"screendump {os.getcwd()}/out/{mode}-{name}.png -f png")

def frame(name):
    """One picture of the running show; the last few become a film strip."""
    try:
        screenshot(f"{name}{int(time.time() * 10) % 1000000:06d}")
    except OSError:
        pass  # the VM has just switched off
    time.sleep(0.4)

def film_strip(name, count):
    shots = [s for s in sorted(glob.glob(f"out/{mode}-{name}[0-9]*.png"))
             if b"IEND" in open(s, "rb").read()[-12:]]  # skip any cut short by power off
    if len(shots) < count:
        fail(f"only {len(shots)} pictures of power {name}")
    subprocess.run(["montage", *shots[-count:], "-resize", "1100x", "-tile", "2x",
                    "-geometry", "+6+6", f"out/{mode}-power-{name}.png"], check=True)
    for shot in shots:
        os.remove(shot)

wait(r"OS: tuff linux larp os.*Memory: .*Type 'cmds'", 180, film="on")
film_strip("on", 6)
time.sleep(2)
screenshot("boot")

vm.stdin.write(b"free -k; echo RAMTEST-$((40+2))\n"); vm.stdin.flush()
free = wait(r"Mem:\s+(\d+)\s+(\d+)\s+(\d+)\s+(\d+)\s+(\d+)\s+(\d+).*RAMTEST-42", 20)
total, avail = int(free[1]), int(free[6])

# The real keyboard path: USB keyboard -> tty1.
usb_type("clear\nfastfetch > /tmp/kbd\nfastfetch\n")
time.sleep(3)
screenshot("typed")
vm.stdin.write(b"grep -c Kernel /tmp/kbd; echo KBD-$((40+2))\n"); vm.stdin.flush()
wait(r"\n1\r?\nKBD-42", 20)

# What the shows print, checked over the serial port.
vm.stdin.write(b"larp on; larp off; echo LARP-$((40+2))\n"); vm.stdin.flush()
wait(r"  CC\S* +\S+/\S+\.o.*bzImage is ready.*  RM\S* +\S+/\S+\.o.*un-compiled.*LARP-42", 40)

usb_type("poweroff\n")
start = time.time()
while vm.poll() is None:
    if time.time() - start > 40:
        fail("poweroff did not shut the machine down")
    frame("off")
film_strip("off", 6)

line = f"{mode}: OK with {ram} MB RAM: {(total - avail) / 1024:.1f} MB in use, {avail / 1024:.1f} MB available"
print(output()); print(line)
if os.environ.get("GITHUB_STEP_SUMMARY"):
    open(os.environ["GITHUB_STEP_SUMMARY"], "a").write(line + "\n\n")
