# letter-hex.awk FILE...: fails (exit 1) when a generated Forth file holds a
# token, outside comments and strings, that HEX reads as a number whose first
# digit is a letter: an optional '-', A-F, then hex digits, either case, as
# the kernel's NUMBER reads them.  The interpreter looks a token up as a word
# before it reads it as a number, so such a literal runs a word of that name
# when one exists (C64 is one).  Owner ruling 2026-12-03 (private
# TASK_X64_FIRST_LEAF 13a): every numeric literal a generator emits starts
# with a digit (0C64); word names stay as they are.  Run by the test images'
# rules over each generated file they load.
FNR == 1 { until = "" }
{
    n = split($0, t, /[ \t\r]+/)
    for (i = 1; i <= n; i++) {
        w = t[i]
        if (w == "") continue
        if (until != "") { if (substr(w, length(w)) == until) until = ""; continue }
        if (w == "\\") break
        if (w == "(" || w == ".(") { until = ")"; continue }
        u = toupper(w)
        if (u == ".\"" || u == "S\"" || u == "C\"" || u == "ABORT\"") { until = "\""; continue }
        if (w ~ /^-?[A-Fa-f][0-9A-Fa-f]*$/) {
            printf "%s:%d: %s\n", FILENAME, FNR, w
            bad++
        }
    }
}
END {
    if (bad) { printf "letter-hex: FAIL: %d number(s) whose first digit is a letter\n", bad; exit 1 }
}
