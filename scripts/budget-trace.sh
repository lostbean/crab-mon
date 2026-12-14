#!/usr/bin/env bash
# The 24 h budget trace (brief §2, Success): samples a running crab-mon every 5 minutes and checks
# the closed-dropdown budget: average CPU < 0.5% of one core, average wakeups <= 1/s, no lingering
# children, and physical footprint < 40 MB until the dropdown is first opened, < 80 MB once every
# tab has been shown. The trace can't tell whether the dropdown was opened, so it checks the peak
# against the after-every-tab figure and reports the first sample against the before-opening one,
# which holds only for a freshly launched, never-opened crab-mon. Samples taken while the popover
# is open count too, which only makes the check stricter. A sample that lands in the first 2 s after
# an opening can read about 30 MB high (brief §2: that burst is not counted); check whether the
# popover was opened at that time before calling the peak over budget.
# Usage: scripts/budget-trace.sh <pid> [hours] [csv]
set -euo pipefail
export LC_ALL=C
cd "$(dirname "$0")/.."
pid=${1:?pid of crab-mon}
hours=${2:-24}
csv=${3:-build/budget-trace.csv}
swift build -c release --product crab-probe > /dev/null
probe=.build/release/crab-probe
mkdir -p "$(dirname "$csv")"
echo "time,cpu_s,idle_wakeups,interrupt_wakeups,footprint_bytes,children" > "$csv"
end=$(($(date +%s) + hours * 3600))
while (($(date +%s) < end)); do
  "$probe" --rusage "$pid" >> "$csv" || { echo "crab-mon exited" >&2; break; }
  sleep 300
done
LC_ALL=C awk -F, 'NR == 2 { t0 = $1; c0 = $2; w0 = $3 + $4; first = $5 }
  NR > 1 { t = $1; c = $2; w = $3 + $4; if ($5 > fp) fp = $5; if ($6 > ch) ch = $6; n++ }
  END {
    span = t - t0; cpu = 100 * (c - c0) / span; wake = (w - w0) / span
    mb = fp / 1e6; first_mb = first / 1e6
    printf "samples %d over %.1f h\n", n, span / 3600
    printf "cpu %.3f%% (budget < 0.5%%): %s\n", cpu, (cpu < 0.5 ? "ok" : "OVER")
    printf "first footprint %.1f MB (budget < 40 MB if never opened): %s\n", first_mb, (first_mb < 40 ? "ok" : "OVER")
    printf "peak footprint %.1f MB (budget < 80 MB after every tab): %s\n", mb, (mb < 80 ? "ok" : "OVER")
    printf "wakeups %.2f/s (budget <= 1/s): %s\n", wake, (wake <= 1 ? "ok" : "OVER")
    printf "peak children %d\n", ch
  }' "$csv"
