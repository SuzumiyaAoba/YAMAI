#!/bin/sh
set -eu

src=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

cp "$src"/*.v "$src/_CoqProject" "$work/"
node "$src/vector_cases.mts" > "$work/VectorCases.v"
cd "$work"
rocq --version
rocq makefile -f _CoqProject VectorCases.v -o Makefile
make -s

set --
for source in *.v; do
  set -- "$@" "YAMAI.${source%.v}"
done
if ! rocq check -silent -o -Q . YAMAI "$@" > kernel.log 2>&1; then
  cat kernel.log >&2
  exit 1
fi
cat kernel.log
# check は公理を一覧に出す。検証用の定理を公理で置き換えた場合も失敗にする。
for category in 'Axioms' 'Constants/Inductives relying on type-in-type' \
    'Constants/Inductives relying on unsafe (co)fixpoints' 'Inductives whose positivity is assumed'; do
  grep -Fxq "* $category: <none>" kernel.log
done
