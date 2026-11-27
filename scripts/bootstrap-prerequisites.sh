#!/bin/sh
set -eu

if [ "$(uname -s)" = Darwin ] && ! xcrun --find clang >/dev/null 2>&1; then
  echo 'Install Xcode Command Line Tools with xcode-select --install, then rerun ./install.sh.' >&2
  exit 1
fi
