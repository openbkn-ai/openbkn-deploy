# Copyright openbkn.ai
# Licensed under the OpenBKN License. See LICENSE-OPENBKN.txt in the project root.
"""Enable a registry hosts directory without replacing unrelated runtime settings."""
import re
import sys
from pathlib import Path


def configure(text):
    modern = bool(re.search(r'io\.containerd\.cri\.v1\.images', text))
    plugin = 'io.containerd.cri.v1.images' if modern else 'io.containerd.grpc.v1.cri'
    section = re.compile(r'^\s*\[plugins\.[\"\x27]' + re.escape(plugin) + r'[\"\x27]\.registry\]\s*$', re.M)
    match = section.search(text)
    default = '/etc/containerd/certs.d'
    if not match:
        return text.rstrip() + '\n\n[plugins."' + plugin + '".registry]\n  config_path = "' + default + '"\n', default
    start = match.end()
    following = re.search(r'^\s*\[', text[start:], re.M)
    end = start + following.start() if following else len(text)
    body = text[start:end]
    field = re.search(r'^\s*config_path\s*=\s*([\"\x27])(.*?)\1[^\n]*', body, re.M)
    if field and field.group(2):
        return text, field.group(2)
    if field:
        body = body[:field.start()] + '\n  config_path = "' + default + '"' + body[field.end():]
    else:
        body = '\n  config_path = "' + default + '"\n' + body
    return text[:start] + body + text[end:], default


if __name__ == '__main__':
    path = Path(sys.argv[1])
    updated, directory = configure(path.read_text())
    if updated != path.read_text():
        path.write_text(updated)
    print(directory)
