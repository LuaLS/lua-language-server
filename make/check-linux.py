import os
import re
import subprocess
import sys

platform, executable = sys.argv[1:]
elf = subprocess.check_output(
    ['readelf', '--wide', '--program-headers', '--dynamic', '--version-info', executable],
    env=dict(os.environ, LC_ALL='C'), text=True,
)
interpreter = re.search(r'Requesting program interpreter: ([^\]]+)', elf)
libraries = re.findall(r'\(NEEDED\).*?\[([^\]]+)\]', elf)

if platform.endswith('-musl'):
    if interpreter or libraries:
        sys.exit(f'{platform} must be static, found an interpreter or shared libraries: {libraries}')
    print(f'{platform}: static executable')
else:
    if not interpreter or 'ld-linux-' not in interpreter[1] or 'libc.so.6' not in libraries:
        sys.exit(f'{platform} must use the glibc loader and libc.so.6')
    versions = []
    unexpected = []
    for name in re.findall(r'\bName: (\S+)', elf):
        match = re.fullmatch(r'GLIBC_(\d+\.\d+(?:\.\d+)?)', name)
        if match:
            versions.append(tuple(map(int, match[1].split('.'))))
        else:
            unexpected.append(name)
    if not versions:
        sys.exit(f'{platform}: missing glibc version requirements')
    highest = max(versions)
    required = 'GLIBC_' + '.'.join(map(str, highest))
    if highest > (2, 17, 0):
        sys.exit(f'{platform} requires {required}, exceeding GLIBC_2.17')
    if unexpected:
        sys.exit(f'{platform}: unexpected runtime requirements: {unexpected}')
    print(f'{platform}: {required} ({", ".join(libraries)})')
