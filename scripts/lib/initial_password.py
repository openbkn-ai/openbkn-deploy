# Copyright openbkn.ai
# Licensed under the OpenBKN License. See LICENSE-OPENBKN.txt in the project root.
"""Initialize console credentials only during a fresh application installation."""
import argparse
import getpass
import os
from pathlib import Path
import secrets
import sys
import tempfile

import yaml


def configure(path, yes=False):
    path = Path(path).expanduser().resolve()
    config = yaml.safe_load(path.read_text()) or {}
    safe = config.setdefault('bknSafe', {})
    if safe.get('initialPassword'):
        print('Administrator initial password already configured in bknSafe.initialPassword; retaining it without prompting.')
        return
    password = os.environ.get('BKN_SAFE_INITIAL_PASSWORD', '')
    if not password and sys.stdin.isatty() and not yes:
        while True:
            password = getpass.getpass('Console admin initial password [Enter = generate random]: ')
            if not password or password == getpass.getpass('Confirm password: '):
                break
            print('Passwords do not match; enter them again.', file=sys.stderr)
    password = password or secrets.token_urlsafe(18)
    if any(c in password for c in ('\r', '\n', '\x00')):
        raise ValueError('Administrator initial password must not contain line breaks or NUL')
    safe['initialPassword'] = password
    temporary = None
    try:
        with tempfile.NamedTemporaryFile(mode='w', dir=path.parent, prefix='.openbkn-config-', delete=False) as stream:
            temporary = Path(stream.name)
            os.fchmod(stream.fileno(), 0o600)
            stat = path.stat()
            if os.geteuid() == 0:
                os.fchown(stream.fileno(), stat.st_uid, stat.st_gid)
            yaml.safe_dump(config, stream, allow_unicode=True, sort_keys=False)
            stream.flush()
            os.fsync(stream.fileno())
        os.replace(temporary, path)
    finally:
        if temporary and temporary.exists():
            temporary.unlink()
    print('Administrator initial password saved in bknSafe.initialPassword (mode 0600); value is not displayed.')


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('config')
    parser.add_argument('--yes', action='store_true')
    args = parser.parse_args()
    try:
        configure(args.config, args.yes)
    except (OSError, ValueError, yaml.YAMLError):
        sys.exit('Cannot prepare administrator initial password; check the configuration file and password format.')
