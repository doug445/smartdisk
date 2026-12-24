#!/usr/bin/env bash
# Test smartdisk.sh with a fake smartctl, in every supported shell that is installed.
# Touches no real drives and needs no root.
cd "$(dirname "$0")" || exit 1
tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT
fails=0 count=0

cat > "$tmp/smartctl" <<EOF
#!/usr/bin/env bash
echo "\$*" >> "$tmp/calls"
fx=$PWD/fixtures
case "\$*" in
    --version) echo "smartctl 7.5 2025-04-30 fake" ;;
    --scan-open)
        for d in hdd ssd hdd-failing sas; do echo "/dev/fake-\$d -d sat # fake"; done
        echo "/dev/fake-nvme -d nvme # fake"
        echo "/dev/fake-nvme-failing -d nvme # fake"
        echo "# /dev/fake-broken -d scsi # open failed" ;;
    *-i*-j*/dev/fake-*|*-x*-j*/dev/fake-*) last=\${!#}; cat "\$fx/\${last#/dev/fake-}.json" ;;
    *-x*/dev/fake-*) echo "RAW REPORT \$*"; exit 4 ;;
    *) echo '{"smartctl":{"exit_status":2},"device":{"type":"scsi","protocol":"SCSI"}}'; exit 2 ;;
esac
EOF
printf '#!/bin/sh\nexec "$@"\n' > "$tmp/sudo"
chmod +x "$tmp/smartctl" "$tmp/sudo"
export PATH="$tmp:$PATH"

has() {   # has NAME TEXT: $out must contain TEXT
    count=$((count + 1))
    [[ $out == *"$2"* ]] || { fails=$((fails + 1)); printf 'FAIL [%s] %s: missing "%s"\n' "$sh" "$1" "$2"; }
}
is() {
    count=$((count + 1))
    [[ $2 == "$3" ]] || { fails=$((fails + 1)); printf 'FAIL [%s] %s: got "%s", wanted "%s"\n' "$sh" "$1" "$2" "$3"; }
}

hostile='alias cat=oops printf=oops local=oops echo=oops command=oops read=oops sudo=oops;'

# Loading the file must leave the user's own aliases working
for sh in bash zsh; do
    command -v $sh >/dev/null || continue
    [[ $sh == bash ]] && opts=(--norc -O expand_aliases) || opts=(-f)
    is "aliases still work after loading" "$($sh "${opts[@]}" -c 'alias hi="echo hello"
. ../smartdisk.sh
smartdisk --help >/dev/null
eval hi' 2>&1)" hello
done

for sh in bash zsh direct; do
    case $sh in
        # Loaded with hostile aliases in place, like a real interactive shell might have.
        bash)   sd() { bash --norc -O expand_aliases -c "$hostile"' alias smartdisk=oops
                       . ../smartdisk.sh
                       smartdisk "$@"' bash "$@"; } ;;
        zsh)    command -v zsh >/dev/null || { echo "zsh not installed, skipped"; continue; }
                sd() { zsh -fc "$hostile"' alias smartdisk=oops; alias -g C="| oops" G="| oops" H=oops DRIVE=oops
                       . ../smartdisk.sh
                       smartdisk "$@"' zsh "$@"; } ;;
        direct) sd() { bash ../smartdisk.sh "$@"; } ;;
    esac

    out=$(sd -p 2>&1); is "pretty exit code" $? 0
    is  "no colour codes in a pipe" "$(grep -c $'\e' <<< "$out")" 0
    has "hdd"           "✔ WDC WD10JPVX-60JC3T0  HEALTHY"
    has "hdd type"      'SATA HDD, 5400 rpm, 2.5"'
    has "hdd parks"     "about 62 per hour"
    has "ssd type"      'SATA SSD, 2.5"'
    has "ssd written"   "985 GB"
    has "failing hdd"   "✖ FAKE HDD FAILING  FAILING"
    has "reallocated"   "✖ Reallocated sectors    1,975"
    has "pending"       "▲ Pending sectors        8"
    has "nvme"          "✔ FAKE NVMe 1TB  HEALTHY"
    has "nvme life"     "████████░░ 84%"
    has "nvme written"  "58.2 TB"
    has "nvme failing"  "FAILED  spare blocks low, reliability degraded"
    has "nvme hot"      "too hot, limit 85 °C"
    has "sas"           "▲ FAKE SAS 4TB  WARNING"
    has "sas defects"   "Grown defects          3"
    has "sas age"       "5 years"

    out=$(sd -l 2>&1); is "list exit code" $? 0
    has "list header" "DRIVE"
    has "list nvme"   "/dev/fake-nvme NVMe SSD         nvme         1.02 TB   FAKE NVMe 1TB"
    is  "list drives" "$(grep -c '^/dev/fake-' <<< "$out")" 6

    out=$(sd 2>&1); is "full report passes on smartctl's exit code" $? 4
    has "full report" "RAW REPORT -d nvme -x /dev/fake-nvme"
    has "full heading" "━━━ /dev/fake-hdd · WDC WD10JPVX-60JC3T0 ━━━"

    out=$(sd -h);              is "help" $? 0;              has "help text" "Usage: smartdisk"
    out=$(sd --bogus 2>&1);    is "unknown option" $? 1;    has "unknown option" "unknown option --bogus"
    out=$(sd -d 2>&1);         is "-d alone" $? 1;          has "-d alone" "needs a type"
    out=$(sd -d sat 2>&1);     is "-d, no drive" $? 1;      has "-d, no drive" "needs a drive"
    out=$(sd nope 2>&1);       is "missing drive" $? 1;     has "missing drive" "no such drive: /dev/nope"
    out=$(sd -p -- -H 2>&1);   is "-p with --" $? 1;        has "-p with --" "can't be combined"
    : > "$tmp/calls"
    out=$(sd -d sat null 2>&1); is "drive without SMART" $? 1; has "drive without SMART" "No SMART data from: /dev/null"
    is  "-d tries only that type" "$(grep -- '-i -H' "$tmp/calls")" "-d sat -i -H -j /dev/null"
done
echo "$((count - fails)) of $count checks passed"
exit $((fails > 0))
