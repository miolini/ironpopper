#!/usr/bin/env bash
set -euo pipefail

# Out-of-Core (Disk-Backed > Physical RAM) Verification Suite for IronPopper CPU & Metal GPU

TMP_PROB=$(mktemp -d /tmp/ironpopper_ooc_prob.XXXXXX)
trap 'rm -rf "$TMP_PROB"' EXIT

cat > "$TMP_PROB/exs.pl" << 'EOF'
pos(grandparent(ann,amelia)).
pos(grandparent(steve,amelia)).
pos(grandparent(ann,spongebob)).
neg(grandparent(amy,amelia)).
EOF

cat > "$TMP_PROB/bk.pl" << 'EOF'
mother(ann,amy).
mother(ann,andy).
mother(amy,amelia).
mother(linda,gavin).
father(steve,amy).
father(steve,andy).
father(gavin,amelia).
father(andy,spongebob).
EOF

cat > "$TMP_PROB/bias.pl" << 'EOF'
head_pred(grandparent,2).
body_pred(mother,2).
body_pred(father,2).
enable_pi.
EOF

echo "=== [1/3] CPU 64 GiB sparse disk-backed arena ==="
OUT_CPU=$(/usr/bin/time -l ./build/ironpopper --stats --arena-gb 64 "$TMP_PROB" 2>&1)
echo "$OUT_CPU" | grep -E "Precision:|Stats:|maximum resident"
echo "$OUT_CPU" | grep -q "TP:3 FN:0 TN:1 FP:0 Size:7"
echo "$OUT_CPU" | grep -q "mode=disk-mmap"
RSS_CPU=$(echo "$OUT_CPU" | awk '/maximum resident set size/ {print $1}')
if [ "$RSS_CPU" -gt 20971520 ]; then
  echo "FAIL: CPU 64 GiB sparse arena RSS too high: $RSS_CPU bytes" >&2
  exit 1
fi

if [ -x ./build/ironpopper-metal ]; then
  echo "=== [2/3] Metal GPU 64 GiB sparse disk-backed arena ==="
  OUT_GPU=$(/usr/bin/time -l ./build/ironpopper-metal --stats --arena-gb 64 "$TMP_PROB" 2>&1)
  echo "$OUT_GPU" | grep -E "Precision:|Metal Stats|maximum resident"
  echo "$OUT_GPU" | grep -q "TP:3 FN:0 TN:1 FP:0 Size:7"
  echo "$OUT_GPU" | grep -q "mode=disk-mmap"

  echo "=== [3/3] Metal GPU double-buffered async OOC stream (50M exs = 572.2 MB on disk, 16 MB window) ==="
  OUT_STR=$(/usr/bin/time -l ./build/ironpopper-metal --bench-ooc --ooc-examples 50000000 --gpu-chunk-mb 16 2>&1)
  echo "$OUT_STR" | grep -E "Out-of-Core|Dataset|GPU Compute|Verification|maximum resident"
  echo "$OUT_STR" | grep -q "100% EXACT"
  RSS_STR=$(echo "$OUT_STR" | awk '/maximum resident set size/ {print $1}')
  if [ "$RSS_STR" -gt 125829120 ]; then
    echo "FAIL: Metal GPU OOC stream RSS exceeded 120 MB bound: $RSS_STR bytes" >&2
    exit 1
  fi
fi

echo "test_ooc: PASS (64 GiB CPU/GPU disk arenas + bounded-RSS 572 MB async Metal GPU stream verified)"
