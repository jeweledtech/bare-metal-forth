# flag-cut.awk - one width's -t flagforms output split into two
# suites at one kind (private TASK_X64_FIRST_LEAF 18c, owner
# 2026-12-03: a suite under the runner's 8,192 B margin is split,
# and the split comes from one source). One pass writes both
# parts, so they cannot disagree where the line falls: kinds
# below CUT go to LO (the suite named in the input), the rest
# to HI (the same suite, B after its name). Each part's table
# holds only its own rows, and XFC-N counts them (in hex, with
# a leading 0). Refuses (exit 1) when a row's kind is not its
# word's, or the parts do not add up to the input's XFC-N.
# awk -v cut=6 -v lo=FILE -v hi=FILE -f tools/flag-cut.awk IN
function hex(s,  i, n) { n = 0; s = toupper(s)
  for (i = 1; i <= length(s); i++)
    n = n * 16 + index("0123456789ABCDEF", substr(s, i, 1)) - 1
  return n }
function both(s) { print s > lo; print s > hi }
function kind(w) { split(w, f, "-"); return f[2] + 0 }
/^SUITE / { print $0 > lo; print $0 "B" > hi
  print "\\ This part: kinds " (cut > 0 ? "0-" cut - 1 : "none") \
    " (flag-cut.awk, cut " cut ")." > lo
  print "\\ This part: kinds " cut " and above (flag-cut.awk)." > hi
  next }
/^: XFC-/ { dst = kind($2) < cut ? lo : hi; print > dst; next }
/^  / && dst != "" { print > dst; next }
/^[0-9] , / { k = $1 + 0; x = $NF == "," ? $(NF - 1) : $NF
  if (kind(x) != k) { print "flag-cut: row kind " k " is " x \
    > "/dev/stderr"; bad = 1 }
  if (k < cut) { print > lo; nl++ } else { print > hi; nh++ }
  next }
/ CONSTANT XFC-N$/ { want = hex($1)
  printf "0%X CONSTANT XFC-N\n", nl > lo
  printf "0%X CONSTANT XFC-N\n", nh > hi; dst = ""; next }
{ dst = ""; both($0) }
END { if (nl + nh != want || bad) { printf "flag-cut: %d + %d" \
    " rows, input says %d\n", nl, nh, want > "/dev/stderr"
    exit 1 } }
