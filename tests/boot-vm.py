"""Diskless UEFI smoke run. Captures evidence for visual inspection, never installs."""
import argparse
import json
from pathlib import Path
import subprocess
import time
from PIL import Image

root = Path(__file__).resolve().parents[1]
qemu = root / 'tools' / 'qemu'
parser = argparse.ArgumentParser()
parser.add_argument('iso', type=Path)
parser.add_argument('--seconds', type=int, default=120)
parser.add_argument('--ram', type=int, default=4096)
parser.add_argument('--whpx', action='store_true')
parser.add_argument('--no-irqchip',action='store_true')
parser.add_argument('--wizard', action='store_true',help='Navigate Core X keyboard, storage and review in a diskless guest')
args = parser.parse_args()
accel = ('whpx,kernel-irqchip=off' if args.no_irqchip else 'whpx') if args.whpx else 'tcg,thread=multi'
out = root / 'run' / ('boot-' + time.strftime('%Y%m%d-%H%M%S'))
out.mkdir(parents=True)
print(out, flush=True)
command = [str(qemu / 'qemu-system-x86_64.exe'), '-machine', 'q35',
           '-accel', accel,
           '-cpu', 'qemu64' if args.whpx else 'max', '-smp', '4', '-m', str(args.ram),
           '-drive', 'if=pflash,format=raw,readonly=on,file=' + str(qemu / 'share/edk2-x86_64-code.fd'),
           '-cdrom',str(args.iso.resolve(strict=True)), '-boot','d','-nic','none',
           '-display','none','-qmp','stdio','-no-reboot']
with (out/'qemu.log').open('wb') as log:
    p = subprocess.Popen(command, cwd=out, stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                         stderr=log, creationflags=subprocess.CREATE_NO_WINDOW)
    def call(name, **params):
        p.stdin.write((json.dumps({'execute': name, 'arguments': params})+'\n').encode())
        p.stdin.flush()
        while True:
            line = p.stdout.readline()
            if not line:
                raise RuntimeError('QEMU stopped, see ' + str(log.name))
            message = json.loads(line)
            if 'error' in message:
                raise RuntimeError(message)
            if 'return' in message:
                return
    try:
        call('qmp_capabilities')
        for n in range(1,args.seconds+1):
            time.sleep(1)
            if n<=12:
                call('send-key', keys=[{'type':'qcode','data':'spc'}])
            if args.wizard and n in (110,114,118):
                call('send-key', keys=[{'type':'qcode','data':'ret'}])
            if n in (10,30,60,90,args.seconds) or (args.wizard and n in (108,113,117,127,140)):
                tmp=out/f'{n}.ppm'
                call('screendump',filename=str(tmp))
                with Image.open(tmp) as img:
                    img.save(tmp.with_suffix('.png'))
                tmp.unlink()
                print(f'Captured at {n}s',flush=True)
    finally:
        if p.poll() is None:
            p.terminate()
            p.wait(timeout=10)
