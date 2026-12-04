# store-cut.awk - x64ref's store lines (build/x64-ref-store.fth)
# split at one slot (private TASK_X64_FIRST_LEAF 18c, owner
# 2026-12-03: the split comes from one source). A line group
# runs from XS0 to XSA, the number before XSA being 70 + the
# slot (hex); slots below CUT (decimal, the Makefile's
# X64_STORE_CUT, the same number that splits the program
# lists) go to LO, the rest to HI; lines outside a group go to
# both. Refuses (exit 1) on a group that does not end in XSA,
# a second XS0 inside one, or text after XSA.
# awk -v cut=31 -v lo=FILE -v hi=FILE -f tools/store-cut.awk IN
function hex(s,  i, n) { n = 0; s = toupper(s)
  for (i = 1; i <= length(s); i++)
    n = n * 16 + index("0123456789ABCDEF", substr(s, i, 1)) - 1
  return n }
function fail(m) { print "store-cut: line " NR ": " m > "/dev/stderr"
  bad = 1; exit 1 }
$1 == "XS0" { if (buf != "") fail("XS0 inside a group")
  buf = $0; toks = $0; if ($NF == "XSA") flush(); next }
buf != "" { if ($0 ~ /(^| )XS0( |$)/) fail("XS0 inside a group")
  buf = buf "\n" $0; toks = toks " " $0
  if ($NF == "XSA") flush()
  else if ($0 ~ /(^| )XSA( |$)/) fail("text after XSA")
  next }
{ print > lo; print > hi }
function flush(  n, t, s) { n = split(toks, t, " ")
  s = hex(t[n - 1]) - 112
  if (s < 0) fail("group " t[n - 1] " below 70")
  if (s < cut) { print buf > lo; nl++ } else { print buf > hi; nh++ }
  buf = "" }
END { if (bad) exit 1; if (buf != "") fail("a group never ends")
  printf "store-cut: %d groups below slot %d, %d at or above\n",
    nl, cut, nh > "/dev/stderr" }
