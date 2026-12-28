#!/usr/bin/env bash
#
# smartdisk - SMART reports for every drive in a Linux machine
# https://github.com/doug445/smartdisk
#
# Copyright (c) 2026 William MacKinnon <spilled-bowline0j@icloud.com>
# SPDX-License-Identifier: MIT
#
# Permission is hereby granted, free of charge, to any person obtaining a copy
# of this software and associated documentation files (the "Software"), to deal
# in the Software without restriction, including without limitation the rights
# to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
# copies of the Software, and to permit persons to whom the Software is
# furnished to do so, subject to the following conditions:
#
# The above copyright notice and this permission notice shall be included in all
# copies or substantial portions of the Software.
#
# THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
# IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
# FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
# AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
# LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
# OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
# SOFTWARE.
#
# smartdisk: SMART reports for every drive (HDD, SATA SSD, NVMe, SAS, USB, RAID).
# Finds the right smartctl -d type by itself. See: smartdisk --help
#
# Source this from bash (4+) or zsh to get the smartdisk function, or run it directly.
# Needs smartctl 7.0+ and jq 1.6+.
unalias smartdisk 2>/dev/null || true   # an alias of the same name would hide the function

# The user's aliases get expanded inside functions as they are read, and zsh global aliases
# (alias -g C=...) even match case labels. Turn them off for this file; restored at the end.
_smartdisk_aliases=''
if [ -n "${ZSH_VERSION-}" ]; then
    [[ -o aliases ]] && _smartdisk_aliases=on
    unsetopt aliases
elif shopt -q expand_aliases; then
    _smartdisk_aliases=on
    shopt -u expand_aliases
fi

_smartdisk_ctl() {
    if (( EUID == 0 )); then "$sd_smartctl" "$@"
    elif command -v sudo >/dev/null 2>&1; then command sudo "$sd_smartctl" "$@"
    elif command -v doas >/dev/null 2>&1; then command doas "$sd_smartctl" "$@"
    else echo "smartdisk: needs root: install sudo or doas, or run as root" >&2; return 1; fi
}

# Reads smartctl JSON on stdin. $1 is "probe" (one summary row) or "pretty"
# (H/S/C rows for _smartdisk_pretty). Fields are separated by \x1f.
# $2 to $5 are what the kernel says: usb, rotational, pcie, bytes.
_smartdisk_jq() {
    command jq -r --arg mode "$1" --arg usb "$2" --arg rota "$3" --arg pcie "$4" --arg bytes "$5" '
    def clean: tostring | gsub("[[:cntrl:]]"; " ") | gsub(" +"; " ") | sub("^ "; "") | sub(" $"; "");
    def row: map(. // "" | clean) | join("\u001f");
    def commas: tostring | [while(length > 0; .[:-3]) | .[-3:]] | reverse | join(",");
    def plural($unit): "\(commas) \($unit)\(if . == 1 then "" else "s" end)";
    def bytes:
        [., 0] | until(.[0] < 1000 or .[1] == 5; [.[0] / 1000, .[1] + 1])
        | (if .[0] < 10 then 100 elif .[0] < 100 then 10 else 1 end) as $p
        | "\(.[0] * $p | round / $p) \(["B", "KB", "MB", "GB", "TB", "PB"][.[1]])";
    def age:
        if . < 48 then plural("hour")
        elif . < 1440 then (. / 24 | round | plural("day"))
        elif . < 17520 then (. / 730.5 | round | plural("month"))
        else "\(. / 876.6 | round / 10) years" end;

    def named($re): [.ata_smart_attributes.table[]? | select(.name | test($re))][0];
    # Leading number of the raw string: some vendors pack extra counters into raw.value.
    def rawnum: if . == null then null else [.raw.string | capture("^(?<n>[0-9]+)").n | tonumber][0] end;
    def attr($id): [.ata_smart_attributes.table[]? | select(.id == $id)][0] | rawnum;
    def devstat($n): [.ata_device_statistics.pages[]?.table[]? | select(.name == $n and .flags.valid) | .value][0];

    def is_nvme: .device.protocol == "NVMe";
    def is_scsi: .device.protocol == "SCSI";
    def is_hdd:
        if is_nvme or .rotation_rate == 0 or .trim.supported == true then false
        elif (.rotation_rate // 0) > 0 then true
        else $rota != "0" end;
    def kind:
        if is_nvme then "NVMe SSD"
        else (if is_scsi then (.scsi_transport_protocol.name // "SCSI" | if test("SAS") then "SAS" else "SCSI" end) else "SATA" end)
             + (if is_hdd then " HDD" else " SSD" end) end;
    def model: .model_name // .scsi_model_name // ([.vendor // .scsi_vendor, .product // .scsi_product] | map(values) | join(" ") | select(. != "")) // "unknown model";
    # With several namespaces (every Apple SSD) smartctl gives no size for the NVMe controller.
    # Not for other drives: behind a RAID controller the kernel only knows the size of the volume.
    def capacity: .user_capacity.bytes // .nvme_total_capacity // .nvme_namespaces[0].size.bytes
        // (if is_nvme and $bytes != "" and $bytes != "0" then ($bytes | tonumber) else null end);
    def reports:
        if .smart_support.available != null then .smart_support.available
        else .smart_status.passed != null or .nvme_smart_health_information_log != null end;

    # --- severity: 0 good, 1 warning, 2 critical, "-" plain information ---
    def sev($warn; $bad): if . >= $bad then 2 elif . >= $warn then 1 else 0 end;
    def counted($title; $n; $warn; $bad; $note):
        if $n == null then empty
        else ($n | sev($warn; $bad)) as $s
        | [$s, $title, (if $n == 0 then "none" else ($n | commas) end), (if $s != 0 then $note else "" end)] end;

    def self_check:
        if .smart_status.passed == true then [0, "SMART self-check", "passed", ""]
        elif .smart_status.passed == false then
            [2, "SMART self-check", "FAILED",
             ((.nvme_smart_health_information_log.critical_warning // 0) as $w
              | [ (if ($w | . % 2) == 1 then "spare blocks low" else empty end),
                  (if ($w / 2 | floor % 2) == 1 then "temperature out of range" else empty end),
                  (if ($w / 4 | floor % 2) == 1 then "reliability degraded" else empty end),
                  (if ($w / 8 | floor % 2) == 1 then "drive is read-only" else empty end),
                  (if ($w / 16 | floor % 2) == 1 then "power-loss backup failed" else empty end) ]
              | if length > 0 then join(", ") else "back up now and replace this drive" end)]
        else ["-", "SMART self-check", "not reported", ""] end;

    def temp:
        (.temperature // {}) as $t | ($t.current // 0) as $c
        | (if is_nvme then [70, 80] elif is_hdd then [50, 60] else [60, 70] end) as [$warn, $dflt]
        | ($t.critical_limit_max // $t.op_limit_max // $t.drive_trip // 0) as $lim
        | (if $lim > $warn then $lim else $dflt end) as $bad
        | if $c <= 0 then empty
          else ($c | sev($warn; $bad)) as $s
          | [$s, "Temperature", "\($c) °C (\($c * 1.8 + 32 | round) °F)",
             ([ (if $s == 2 then "too hot" elif $s == 1 then "running hot" else empty end),
                (if ($t.lifetime_max // 0) > 0 then "hottest ever \($t.lifetime_max) °C" else empty end),
                (if $lim > $warn then "limit \($lim) °C" else empty end) ] | join(", "))] end;

    # Percent of rated endurance used; sources from most to least standardised.
    def wear:
        if is_hdd then null
        else .nvme_smart_health_information_log.percentage_used
          // .endurance_used.current_percent
          // .scsi_percentage_used_endurance_indicator
          // devstat("Percentage Used Endurance Indicator")
          // (named("^(SSD_Life_Left|Media_Wearout_Indicator|Wear_Leveling_Count|Percent_Lifetime_Remain|Remaining_Lifetime_Perc)$")
              | if . != null and .value <= 100 then 100 - .value else null end) end;
    def life:
        wear as $u | if $u == null then empty
        else ([100 - $u, 0] | max) as $left | ($left / 10 | round) as $n
        | [($u | sev(85; 100)), "Life left",
           "\("█" * $n // "")\("░" * (10 - $n) // "") \($left)%",
           (if $u >= 100 then "past its rated endurance" elif $u >= 85 then "plan a replacement" else "" end)] end;

    def written:
        (.logical_block_size // 512) as $lbs
        | (if is_nvme then .nvme_smart_health_information_log.data_units_written | values * 512000
           else (devstat("Logical Sectors Written") | values * $lbs)
             # Drives missing from the smartctl database may use other units here
             // (select(.in_smartctl_database != false) | named("^(Total_LBAs_Written|Host_Writes_32MiB|(Host|Lifetime|Total)_Writes_GiB)$") | values
                 | rawnum * (if .name == "Total_LBAs_Written" then $lbs
                             elif .name == "Host_Writes_32MiB" then 33554432 else 1073741824 end)) end)
        // null | if . == null then empty else ["-", "Data written", bytes, ""] end;

    def power_on:
        .power_on_time.hours as $h
        | if $h == null then empty
          else ["-", "Powered on", ($h | age), (if $h < 48 then "" else "\($h | commas) hours" end)] end;

    def head_parks:
        (named("^Load_Cycle_Count$") | rawnum) as $n | (.power_on_time.hours // 0) as $h
        | if $n == null or (is_hdd | not) then empty
          else [($n | sev(300000; infinite)), "Head parks", ($n | commas),
                ([ (if $h > 0 and $n / $h >= 1 then "about \($n / $h | round | commas) per hour" else empty end),
                   (if $n >= 300000 then "past the 300,000 many drives are rated for" else empty end) ] | join(", "))] end;

    def self_test:
        # ATA logs the hour in 16 bits, so it wraps on old drives
        (if is_nvme then 1e12 else 65536 end) as $wrap |
        (.power_on_time.hours // 0) as $now
        | (if is_nvme then
              [.nvme_self_test_log.table[]? | (.self_test_result.value) as $r
               | select($r == 0 or ($r >= 5 and $r <= 7))
               | {name: .self_test_code.string, ok: ($r == 0), at: .power_on_hours}]
           else
              [(.ata_smart_self_test_log // {} | .extended // .standard // {}).table[]?
               | select(.status.passed != null)
               | {name: .type.string, ok: .status.passed, at: .lifetime_hours}] end)[0]
        | if . == null then empty
          else [(if .ok then 0 else 2 end), "Last self-test",
                "\(.name // "test" | ascii_downcase | sub(" offline"; "")) \(if .ok then "passed" else "FAILED" end)",
                (if .at != null and $now >= .at then "\(($now - .at) % $wrap | age) of use ago" else "" end)] end;

    # Any attribute at or below the limit its maker set.
    def tripped:
        .ata_smart_attributes.table[]?
        | select((.when_failed // "") | . == "now" or . == "past")
        | (.name | gsub("_"; " ")) as $n
        | if .when_failed == "now" then [2, $n, "FAILING NOW", "scored \(.value), minimum is \(.thresh)"]
          else [1, $n, "failed earlier", "dropped to \(.worst), minimum is \(.thresh)"] end;

    def ata_errors:
        counted("Reallocated sectors"; attr(5); 1; 50; "bad spots already swapped for spares"),
        (if named("^Current_Pending_ECC") then empty
         else counted("Pending sectors"; attr(197); 1; 10; "unreadable spots waiting to be remapped") end),
        counted("Uncorrectable sectors"; attr(198); 1; 10; "data in these spots is lost"),
        counted("Uncorrected errors"; attr(187); 1; 10; "reads or writes the drive could not recover"),
        (if is_hdd then counted("Spin-up retries"; attr(10); 1; 10; "motor or power trouble") else empty end),
        counted("Link (CRC) errors"; attr(199); 1; infinite; "usually the cable; this count never resets");

    def nvme_errors:
        .nvme_smart_health_information_log as $l | if $l == null then empty else
        (if $l.available_spare == null then empty
         else ($l.available_spare_threshold // 10) as $t | $l.available_spare as $a
         | [(if $a < $t then 2 elif $a < 100 and $a < $t + 10 then 1 else 0 end),
            "Spare blocks", "\($a)% left", "minimum \($t)%"] end),
        counted("Media errors"; $l.media_errors; 1; 10; "data the drive could not recover") end;

    def scsi_errors:
        counted("Grown defects"; .scsi_grown_defect_list; 1; 50; "bad spots already swapped for spares"),
        ([.scsi_error_counter_log[]?.total_uncorrected_errors | values] as $e
         | if ($e | length) == 0 then empty
           else counted("Uncorrected errors"; ($e | add); 1; 10; "reads or writes the drive could not recover") end);

    def checks:
        [ self_check, temp, life, tripped,
          (if is_nvme then nvme_errors elif is_scsi then scsi_errors else ata_errors end),
          self_test, head_parks, power_on, written ];

    def specs:
        ["Type", kind + (if (.rotation_rate // 0) > 0 then ", \(.rotation_rate) rpm" else "" end)
                 + (if .form_factor.name then ", \(.form_factor.name | sub(" inches"; "\""))" else "" end)],
        (capacity | values | ["Capacity", bytes]),
        ([ (if $usb == "1" then "USB" else empty end),
           (if $pcie != "" then $pcie
            elif .interface_speed.current.string then
                "SATA \(.interface_speed.current.string)"
                + (if (.interface_speed.max.string // .interface_speed.current.string) != .interface_speed.current.string
                   then " (drive can do \(.interface_speed.max.string))" else "" end)
            elif is_scsi then .scsi_transport_protocol.name // empty
            else empty end) ] | select(length > 0) | ["Connection", join(", ")]);

    if $mode == "probe" then
        [ (if reports then 1 else 0 end), .device.type, kind + (if $usb == "1" then " (USB)" else "" end),
          (capacity // null | if . then bytes else "?" end), model,
          (if .smart_support.enabled == false then "SMART off"
           elif .smart_status.passed == true then "passed"
           elif .smart_status.passed == false then "FAILED" else "unknown" end),
          ([.smartctl.messages[]?.string][0]) ] | row
    else
        [checks] as [$c]
        | ([$c[][0] | numbers] | max // "-") as $worst
        | (["H", (if .smart_status.passed == false then 2 else $worst end), model, (.model_family // ""),
            (if .smart_status.passed == false then "FAILING"
             else {"0": "HEALTHY", "1": "WARNING", "2": "CRITICAL"}["\($worst)"] // "UNKNOWN" end)] | row),
          (specs | ["S"] + . | row),
          ($c[] | ["C"] + map(tostring) | row)
    end'
}

# Print the disk behind $1, which may be a partition or a link such as /dev/disk/by-id/...
_smartdisk_disk() {
    local dev=$1 name sys
    [[ $dev == /dev/bus/* ]] || dev=$(command readlink -f -- "$1" 2>/dev/null)
    dev=${dev:-$1}; name=${dev##*/}
    if [[ -e /sys/class/block/$name/partition ]]; then
        sys=$(command readlink -f "/sys/class/block/$name")
        sys=${sys%/*}; dev=/dev/${sys##*/}
    fi
    printf '%s\n' "$dev"
}

# Find the -d type a drive answers to: $1 device, $2 type to try first, $3 non-empty = only try $2.
# Prints: device, type, usb, rotational, pcie, bytes, then the probe row, separated by \x1f.
_smartdisk_probe() {
    local dev=$1 name sys ctrl speed width try json row best='' usb=0 rota='' pcie='' bytes='' fixed=0 s=$'\x1f'
    local -a tries

    name=${dev##*/}
    ctrl=$name
    case $name in
        nvme*n[0-9]*) ctrl=${name%n*} ;;
        nvme*)        name=${name}n1 ;;
    esac
    sys=$(command readlink -f "/sys/class/block/$name" 2>/dev/null)
    if [[ -n $sys && -d $sys ]]; then
        [[ $sys == */usb[0-9]*/* ]] && usb=1
        read -r rota 2>/dev/null < "$sys/queue/rotational"
        read -r fixed 2>/dev/null < "$sys/removable"
        [[ $fixed == 0 ]] && fixed=1 || fixed=0
        read -r bytes 2>/dev/null < "$sys/size"
        [[ -n $bytes ]] && bytes=$(( bytes * 512 ))   # always counted in 512, whatever the sector size
    fi

    ctrl=/sys/class/nvme/$ctrl/device
    if [[ -r $ctrl/current_link_speed && -r $ctrl/current_link_width ]]; then
        read -r speed row < "$ctrl/current_link_speed"
        read -r width < "$ctrl/current_link_width"
        case $speed in
            2.5) pcie=1.0 ;; 5.0) pcie=2.0 ;; 8.0) pcie=3.0 ;;
            16.0) pcie=4.0 ;; 32.0) pcie=5.0 ;; 64.0) pcie=6.0 ;;
        esac
        [[ -n $pcie ]] && pcie="PCIe $pcie x$width"
    fi

    # USB adapters smartctl doesn't know by ID. Only types that are safe to guess:
    # usbcypress and jmb39x can damage data on the wrong hardware, so those need -d.
    tries=("$2")
    if [[ -z $3 && $usb == 1 ]]; then
        tries+=(sat "sat,12")
        [[ $fixed == 1 ]] && tries+=(sntasmedia sntjmicron sntrealtek)
    fi

    for try in "${tries[@]}"; do
        json=$(_smartdisk_ctl ${try:+-d "$try"} -i -H -j "$dev" 2>/dev/null)
        row=$(printf '%s\n' "$json" | _smartdisk_jq probe "$usb" "$rota" "$pcie" "$bytes" 2>/dev/null)
        [[ -n $row ]] || continue
        [[ -z $best || $row == 1* ]] && best=$try$s$usb$s$rota$s$pcie$s$bytes$s$row
        [[ $row == 1* ]] && break
    done
    printf '%s\n' "$dev$s${best:-$s$s$s$s${s}0$s$s$s$s$s$s}"
}

# Every drive as "device type", from smartctl's scan plus any real disk the scan missed.
_smartdisk_scan() {
    local dev flag kind rest name size seen=' ' list
    list=$(_smartdisk_ctl --scan-open 2>/dev/null)
    while read -r dev flag kind rest; do
        [[ $dev == /dev/* && $flag == -d ]] || continue
        seen="$seen$dev "
        printf '%s %s\n' "$dev" "$kind"
    done <<< "$list"
    for name in /sys/block/*; do
        [[ -e $name && $(command readlink -f "$name") != */virtual/* ]] || continue
        size=0; read -r size 2>/dev/null < "$name/size"
        [[ $size == 0 ]] && continue   # empty card reader
        name=${name##*/}
        case $name in
            sr[0-9]*|fd[0-9]*|*boot[0-9]*) continue ;;
            nvme*n[0-9]*) name=${name%n*} ;;
        esac
        [[ $seen == *" /dev/$name "* ]] || printf '/dev/%s \n' "$name"   # no type yet
        seen="$seen/dev/$name "
    done
}

_smartdisk_pretty() {   # $1 device; rows from _smartdisk_jq pretty on stdin
    local tag a b txt note hue mark checks='' bold=$'\e[1m' dim=$'\e[2m' off=$'\e[0m'
    [[ -n $sd_plain ]] && bold='' dim='' off=''
    while IFS=$'\x1f' read -r tag a b txt note; do
        case $a in
            0) mark=✔ hue=$'\e[32m' ;;
            1) mark=▲ hue=$'\e[33m' ;;
            2) mark=✖ hue=$'\e[1;31m' ;;
            *) mark=· hue=$'\e[36m' ;;
        esac
        [[ -n $sd_plain ]] && hue=''
        case $tag in
            H)  printf '\n%s %s  %s\n' "$hue$mark$off" "$bold$b$off" "$hue$bold$note$off"
                printf '  %s\n\n' "$dim${txt:+$txt · }$1$off" ;;
            S)  printf '    %s%-22s%s %s\n' "$dim" "$a" "$off" "$b" ;;
            C)  [[ -n $checks ]] || { checks=1; echo; }
                printf '  %s %-22s %s%s\n' "$hue$mark$off" "$b" "$hue$txt$off" "${note:+  $dim$note$off}" ;;
        esac
    done
}

_smartdisk_help() {
    command cat <<'EOF'
Usage: smartdisk [-p | -l] [-d TYPE] [DRIVE...] [-- SMARTCTL-OPTIONS]

  smartdisk                   list the drives, then a full report (smartctl -x) for each
  smartdisk sda nvme0         full report for just these drives
  smartdisk -p, --pretty      short colour summary: model, specs, health
  smartdisk -l, --list        only list the drives that can report
  smartdisk -d TYPE DRIVE     skip detection and use this smartctl type
                              (sat, scsi, nvme, sntjmicron, megaraid,0 ...);
                              --device TYPE is the same
  smartdisk sda -- -t short   run smartctl with your own options instead of -x
  smartdisk -h, --help        this text
  smartdisk -V, --version     the version

More: man smartdisk; what the lines of -p mean: man smartdisk-health
EOF
}

# The body is a subshell, ( ) not { }, so the options set here can't leak into the user's shell,
# even after Ctrl-C. Aliases must stay off while it runs too: both shells read the code inside
# $(...) again each time.
smartdisk() (
    if [ -n "${ZSH_VERSION-}" ]; then
        emulate -L ksh   # arrays and word splitting like bash
        unsetopt aliases
    else
        shopt -u expand_aliases failglob
        set +f
    fi
    set +eu   # smartctl exits with a status bit for every problem it finds; that is no reason to stop
    IFS=$' \t\n'
    local mode=full forced='' sd_plain='' sd_smartctl='' rc=0 ver line dev rec json rows hue bold off
    local seen=' ' try usb rota pcie bytes ok shown kind size model health msg skipped=''
    local -a devs pass queue found
    devs=() pass=() queue=() found=()
    [[ -t 1 && -z ${NO_COLOR-} ]] || sd_plain=1

    while (( $# )); do
        case $1 in
            -p|--pretty) mode=pretty ;;
            -l|--list)   mode=list ;;
            -d|--device) [[ -n ${2-} ]] || { echo "smartdisk: $1 needs a type, e.g. -d sat" >&2; return 1; }
                         forced=$2; shift ;;
            --device=?*) forced=${1#*=} ;;
            --device=)   echo "smartdisk: --device= needs a type, e.g. --device=sat" >&2; return 1 ;;
            -h|--help)   _smartdisk_help; return 0 ;;
            -V|--version) echo "smartdisk 1.0.0"; return 0 ;;
            --)          shift; pass=("$@"); break ;;
            -*)          echo "smartdisk: unknown option $1 (smartctl options go after --; see --help)" >&2; return 1 ;;
            '')          echo "smartdisk: empty drive name" >&2; return 1 ;;
            *)           devs+=("$1") ;;
        esac
        shift
    done
    if [[ ${#pass[@]} -gt 0 && $mode != full ]]; then
        echo "smartdisk: options after -- can't be combined with --$mode" >&2; return 1
    fi
    if [[ -n $forced && ${#devs[@]} -eq 0 ]]; then
        echo "smartdisk: -d needs a drive, e.g. smartdisk -d $forced sda" >&2; return 1
    fi

    # Debian and others keep smartctl in sbin, which normal users don't have in PATH
    # Only the program will do: "command -v" also finds an alias or a function of that name.
    sd_smartctl=$(PATH="$PATH:/usr/local/sbin:/usr/sbin:/sbin"
        if [ -n "${ZSH_VERSION-}" ]; then whence -p smartctl; else type -P smartctl; fi)
    [[ $sd_smartctl == /* ]] || { echo "smartdisk: smartctl is not installed (package: smartmontools)" >&2; return 1; }
    command -v jq >/dev/null 2>&1 || { echo "smartdisk: jq is not installed" >&2; return 1; }
    # Asks for the password once, up front
    ver=$(_smartdisk_ctl --version) || return 1
    ver=${ver#smartctl }
    case $ver in
        [1-6].*) echo "smartdisk: needs smartctl 7.0 or newer, this is ${ver%% *}" >&2; return 1 ;;
    esac

    # --- find drives ---
    if [[ ${#devs[@]} -gt 0 ]]; then
        for dev in "${devs[@]}"; do
            [[ $dev == /* ]] || dev=/dev/$dev
            [[ -e $dev || $dev == /dev/bus/* ]] || { echo "smartdisk: no such drive: $dev" >&2; rc=1; continue; }
            dev=$(_smartdisk_disk "$dev")
            [[ $seen == *" $dev "* ]] && continue   # named twice, or two partitions of one disk
            seen="$seen$dev "
            queue+=("$dev $forced")
        done
    else
        while IFS= read -r line; do
            [[ -n $line ]] && queue+=("$line")
        done <<< "$(_smartdisk_scan)"
    fi
    for line in "${queue[@]}"; do
        rec=$(_smartdisk_probe "${line%% *}" "${line#* }" "$forced")
        IFS=$'\x1f' read -r dev try usb rota pcie bytes ok shown kind size model health msg <<< "$rec"
        if [[ $ok == 1 ]]; then
            found+=("$rec")
        else
            [[ $model == "unknown model" ]] && model=''
            skipped="$skipped${skipped:+, }$dev${model:+ ($model)}${msg:+: $msg}"
        fi
    done

    # --- list ---
    if [[ ${#found[@]} -gt 0 ]] && [[ $mode == list || ( $mode == full && ${#devs[@]} -eq 0 ) ]]; then
        bold=$'\e[1m' off=$'\e[0m'
        [[ -n $sd_plain ]] && bold='' off=''
        printf '%s%-14s %-16s %-12s %-9s %-30s %s%s\n' "$bold" DRIVE KIND "-d TYPE" SIZE MODEL HEALTH "$off"
        for rec in "${found[@]}"; do
            IFS=$'\x1f' read -r dev try usb rota pcie bytes ok shown kind size model health msg <<< "$rec"
            case $health in passed) hue=$'\e[32m' ;; FAILED) hue=$'\e[1;31m' ;; *) hue=$'\e[33m' ;; esac
            [[ -n $sd_plain ]] && hue=''
            printf '%-14s %-16s %-12s %-9s %-30s %s\n' "$dev" "$kind" "${try:-$shown}" "$size" "$model" "$hue$health$off"
        done
    fi
    if [[ -n $skipped ]] && [[ $mode != pretty || ${#devs[@]} -gt 0 || ${#found[@]} -eq 0 ]]; then
        echo "No SMART data from: $skipped" >&2
        [[ ${#devs[@]} -gt 0 ]] && rc=1
    fi
    [[ ${#found[@]} -gt 0 ]] || { echo "smartdisk: no drives that can report SMART data" >&2; return 1; }
    [[ $mode == list ]] && return $rc

    # --- report ---
    [[ ${#pass[@]} -gt 0 ]] || pass=(-x)
    for rec in "${found[@]}"; do
        IFS=$'\x1f' read -r dev try usb rota pcie bytes ok shown kind size model health msg <<< "$rec"
        if [[ $mode == pretty ]]; then
            json=$(_smartdisk_ctl ${try:+-d "$try"} -x -j "$dev" 2>/dev/null)
            if rows=$(printf '%s\n' "$json" | _smartdisk_jq pretty "$usb" "$rota" "$pcie" "$bytes") && [[ -n $rows ]]; then
                printf '%s\n' "$rows" | _smartdisk_pretty "$dev"
            else
                echo "smartdisk: could not read $dev" >&2; rc=1
            fi
        else
            [[ ${#found[@]} -gt 1 || ${#devs[@]} -eq 0 ]] && printf '\n━━━ %s · %s ━━━\n' "$dev" "$model"
            _smartdisk_ctl ${try:+-d "$try"} "${pass[@]}" "$dev" || (( rc |= $? ))
        fi
    done
    [[ $mode == pretty ]] && echo
    return $rc
)

if [ -n "$_smartdisk_aliases" ]; then
    if [ -n "${ZSH_VERSION-}" ]; then setopt aliases; else shopt -s expand_aliases; fi
fi
unset _smartdisk_aliases

# Run directly (the fish function does this): act as a command
if [ -n "${BASH_VERSION-}" ] && [ "${BASH_SOURCE[0]}" = "$0" ]; then
    smartdisk "$@"
    exit
fi
