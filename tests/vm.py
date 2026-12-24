#!/usr/bin/env python3
"""Boots a disk in a virtual machine and runs tests/session.sh inside.

    tests/vm.py <disk> <output folder> [--timeout seconds] [--memory MiB] [--cpus n]

The disk is not modified, and the image holds nothing from the test: the units and the script go in as
systemd credentials through the firmware of the virtual machine. Results come out through a serial
port, and QEMU itself takes the screenshots when the script asks for them.
"""

import argparse
import base64
import json
import re
import shutil
import socket
import subprocess
import sys
import tempfile
import time
from pathlib import Path

TESTS = Path(__file__).resolve().parent
UNITS = ("merlon-test-setup.service", "merlon-test.service")


def firmware() -> tuple[Path, Path]:
    for code, variables in (
        ("/usr/share/edk2/ovmf/OVMF_CODE.fd", "/usr/share/edk2/ovmf/OVMF_VARS.fd"),
        ("/usr/share/OVMF/OVMF_CODE_4M.fd", "/usr/share/OVMF/OVMF_VARS_4M.fd"),
    ):
        if Path(code).exists():
            return Path(code), Path(variables)
    sys.exit("The UEFI firmware is missing: edk2-ovmf on Fedora, ovmf on Ubuntu")


class Monitor:
    """The control console of QEMU (QMP)."""

    def __init__(self, path: Path, process: subprocess.Popen):
        for _ in range(100):
            if process.poll() is not None:
                sys.exit("QEMU does not start")
            self.socket = socket.socket(socket.AF_UNIX)
            try:
                self.socket.connect(str(path))
                break
            except OSError:
                time.sleep(0.1)
        self.socket.settimeout(20)
        self.stream = self.socket.makefile("rw")
        self.stream.readline()
        self.run("qmp_capabilities")

    def run(self, command: str, **arguments):
        self.stream.write(json.dumps({"execute": command, "arguments": arguments}) + "\n")
        self.stream.flush()
        while True:
            answer = json.loads(self.stream.readline())
            if "return" in answer or "error" in answer:
                return answer


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("disk", type=Path)
    parser.add_argument("output", type=Path)
    parser.add_argument("--timeout", type=int, default=600)
    parser.add_argument("--memory", type=int, default=4096)
    parser.add_argument("--cpus", type=int, default=2)
    options = parser.parse_args()

    output = options.output.resolve()
    output.mkdir(parents=True, exist_ok=True)
    for old in [*output.glob("*.png"), *output.glob("*.txt")]:
        old.unlink()
    results = output / "results.txt"
    results.touch()

    with tempfile.TemporaryDirectory(dir=output) as folder:
        work = Path(folder)
        code, variables = firmware()
        shutil.copy(variables, work / "vars.fd")
        disk = options.disk.resolve()
        subprocess.run(
            ["qemu-img", "create", "-q", "-f", "qcow2", "-F", "raw", "-b", str(disk), str(work / "disk.qcow2")], check=True
        )
        credentials = [(f"systemd.extra-unit.{unit}", TESTS / unit) for unit in UNITS]
        credentials.append(("merlon.test", TESTS / "session.sh"))
        wants = work / "wants.conf"
        wants.write_text(f"[Unit]\nWants={' '.join(UNITS)}\n")
        credentials.append(("systemd.unit-dropin.graphical.target~merlon", wants))
        command = [
            "qemu-system-x86_64", "-machine", "q35,accel=kvm", "-cpu", "host", "-nodefaults", "-display", "none",
            "-smp", str(options.cpus), "-m", str(options.memory),
            "-drive", f"if=pflash,format=raw,readonly=on,file={code}",
            "-drive", f"if=pflash,format=raw,file={work / 'vars.fd'}",
            "-drive", f"if=virtio,format=qcow2,discard=unmap,cache=unsafe,file={work / 'disk.qcow2'}",
            "-device", "virtio-vga,xres=1600,yres=900", "-device", "virtio-rng-pci",
            "-device", "virtio-tablet-pci", "-device", "virtio-keyboard-pci",
            "-nic", "user,model=virtio-net-pci,restrict=on",
            "-chardev", f"file,id=console,path={output / 'console.txt'}", "-serial", "chardev:console",
            "-device", "virtio-serial-pci", "-chardev", f"file,id=results,path={results}",
            "-device", "virtserialport,chardev=results,name=merlon.test",
            "-chardev", f"file,id=journal,path={output / 'journal.txt'}",
            "-device", "virtserialport,chardev=journal,name=merlon.journal",
            "-qmp", f"unix:{work / 'qmp'},server=on,wait=off", "-no-reboot",
        ]  # fmt: skip
        for name, path in credentials:
            encoded = base64.b64encode(path.read_bytes()).decode()
            entry = work / f"credential-{name}"
            entry.write_text(f"io.systemd.credential.binary:{name}={encoded}")
            command += ["-smbios", f"type=11,path={entry}"]

        start = time.monotonic()
        process = subprocess.Popen(command)
        monitor = Monitor(work / "qmp", process)
        shown = 0
        try:
            while process.poll() is None:
                if time.monotonic() - start > options.timeout:
                    print(f"FAIL   the test has not finished in {options.timeout} s")
                    monitor.run("screendump", filename=str(output / "timeout.png"), format="png")
                    break
                lines = results.read_text(errors="replace").split("\n")[:-1]
                for line in lines[shown:]:
                    if shot := re.fullmatch(r"screenshot (\w+)", line):
                        monitor.run("screendump", filename=str(output / f"{shot[1]}.png"), format="png")
                    else:
                        print(f"{time.monotonic() - start:4.0f} s  {line}", flush=True)
                shown = len(lines)
                time.sleep(0.2)
        except (OSError, json.JSONDecodeError):
            pass  # QEMU closed while we were talking to it
        finally:
            if process.poll() is None:
                process.kill()
            process.wait()

    lines = results.read_text(errors="replace").splitlines()
    for line in lines[shown:]:
        print(f"{time.monotonic() - start:4.0f} s  {line}")
    good = sum(line.startswith("ok ") for line in lines)
    bad = sum(line.startswith("FAIL ") for line in lines)
    print(f"{good} checks passed and {bad} failed in {time.monotonic() - start:.0f} s")
    # Without the last line, the machine has shut down or hung before finishing.
    return 0 if lines and lines[-1] == "done" and good and not bad else 1


if __name__ == "__main__":
    sys.exit(main())
