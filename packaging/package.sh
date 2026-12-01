#!/bin/sh
set -eu

target=$1
binary=$2
out=$3
here=$(cd -- "$(dirname -- "$0")/.." && pwd)
stage=$(mktemp -d)
pkg=$stage/rex-workspaces

exe=
case $target in *windows*) exe=.exe ;; esac

mkdir -p "$pkg/bin" "$pkg/examples" "$out"
cp "$binary" "$pkg/bin/rex-workspaces$exe"
cp -R "$here/init.lua" "$here/lib" "$here/schema.json" "$here/README.md" "$pkg/"
cp -R "$here/examples/workspaces.json" "$here/examples/my-project" "$pkg/examples/"
rm -f "$pkg/examples/my-project/.last-start" "$pkg/examples/my-project/.last-stop" "$pkg/examples/my-project/.history"
if [ -n "$exe" ]; then
  archive=$(cd "$out" && pwd)/rex-workspaces-$target.zip
  (cd "$stage" && 7z a -tzip -bso0 "$archive" rex-workspaces)
else
  archive=$out/rex-workspaces-$target.tar.gz
  tar -czf "$archive" -C "$stage" rex-workspaces
fi
rm -rf "$stage"
echo "$archive"
