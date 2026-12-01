#!/usr/bin/env bash
set -euo pipefail
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
supers() { local s="" i; for ((i = 0; i < $1; i++)); do s+="${2//@/$i}${3:- + }"; done; printf '%s' "${s%"${3:- + }"}"; }
run() {
  printf '%s\n' "$3" '    /// Documented.' "    ${4:-fn method(&self);}" '}' >"$tmp/lib.rs"
  status=0; python3 "$(dirname "$0")/check-comments.py" "$tmp" >"$tmp/out" 2>&1 || status=$?
  [[ "$status" -eq "$2" ]] || { cat "$tmp/out" >&2; echo "FAIL comments long-path $1: exit ${status}" >&2; exit 1; }
  echo "PASS comments long-path $1 exit ${status}"
}
for n in 5 6 12 41; do
  run "plain-$n" 0 "pub trait Long: $(supers "$n" 'crate::traits::T@') {"
  run "generic-$n" 0 "pub trait Long: $(supers "$n" 'crate::traits::T@<A::B>') {"
  run "root-$n" 0 "pub trait Long: $(supers "$n" '::crate::traits::T@<A::B>') {"
  run "tuple-where-$n" 0 "pub trait Long where Self: $(supers "$n" 'crate::traits::T@<(A, B)>') {"
  run "arrow-$n" 0 "pub trait Long: $(supers "$n" 'Fn() -> crate::traits::T@<A::B>') {"
  run "multiline-$n" 0 "pub trait Long:"$'\n'"$(supers "$n" '    crate::traits::T@<A::B>' $'\n    + ') {"
  run "semicolon-$n" 0 "struct Hidden; pub static S: $(supers "$n" 'crate::traits::T@<A::B>') = S {" 'pub x: u8,'
  run "private-$n" 1 "struct Long<T: $(supers "$n" 'crate::traits::T@<A::B>')> {" 'pub x: T,'
done
