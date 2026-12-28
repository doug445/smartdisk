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
# Test the man pages: complete, readable, true to the code, and installed by install.sh.
# Needs groff and lexgrog (man-db). Touches no drives and needs no root.
cd "$(dirname "$0")/.." || exit 1
fails=0 count=0
ok() {   # ok DESCRIPTION COMMAND...: the command must succeed
    local what=$1; shift; count=$((count + 1))
    "$@" >/dev/null 2>&1 || { fails=$((fails + 1)); echo "FAIL: $what"; }
}
for c in groff lexgrog; do command -v $c >/dev/null || { echo "missing: $c (packages groff and man-db)"; exit 1; }; done

plain() { sed 's/\\f[BIR]//g; s/\\-/-/g; s/\\&//g; s/^\.[A-Z]* //; s/"//g' "$1"; }
version=$(bash smartdisk.sh --version); version=${version#smartdisk }
ok "version is a number: $version" grep -qxE '[0-9]+\.[0-9]+\.[0-9]+' <<< "$version"

for page in man/*; do
    name=${page#man/}; section=${name##*.}; name=${name%.*}
    out=$(groff -man -ww -Tutf8 -z "$page" 2>&1)
    ok "$page: groff says: $out"                 test -z "$out"
    ok "$page: whatis can read the NAME line"    grep -qF "\"$name - " <(lexgrog "$page" 2>&1)
    ok "$page: title, section and version"       grep -q "^\.TH ${name^^} $section .*smartdisk $version" <(sed 's/\\-/-/g; s/"//g' "$page")
    ok "$page: license"                          grep -q 'SPDX-License-Identifier: MIT' "$page"
    ok "$page: install.sh installs it"           grep -q "^MAN_PAGES=.*man${section}/${name}\.${section}[ ']" install.sh
    # Pages of ours that it refers to
    while read -r ref; do ok "$page refers to $ref" test -e "man/$ref"
    done < <(plain "$page" | grep -oE '^smartdisk[a-z-]* \([0-9]\)' | tr -d ' )' | tr '(' . | sort -u)
done
ok "install.sh installs only pages that exist" test "$(sed -n "s/^MAN_PAGES='\(.*\)'/\1/p" install.sh | wc -w)" = "$(find man -type f | wc -l)"

# Every option in the code, and nothing but those
options() { grep -oE -- '(^|[^[:alnum:]_-])--?[a-zA-Z][a-z]*' | grep -oE -- '--?[a-zA-Z][a-z]*' | sort -u; }
code=$(sed -n '/^    while (( \$# )); do$/,/^    done$/p' smartdisk.sh | grep -oE '^ +-[-a-zA-Z|=?*]+\)' | options)
page=$(sed -n '/^\.SH OPTIONS/,/^\.SH USB/p' man/smartdisk.8 | grep -A1 '^\.TP' | plain /dev/stdin | options)
ok "options of the code: ${code//$'\n'/ }, of the page: ${page//$'\n'/ }" test "$code" = "$page"
for o in $code; do ok "--help has $o" grep -qE -- "(^|[ ,|\[])$o([], ]|\$)" <(bash smartdisk.sh --help); done

# Every line of smartdisk -p has an entry, and every limit in the code is in it
health=$(plain man/smartdisk-health.7)
entry() { sed -n "/^$1\$/,/^\.[TS][PH]*\$/p" <<< "$health"; }
titles=0
while IFS='|' read -r title warn bad; do
    titles=$((titles + 1)); text=$(entry "$title")
    ok "smartdisk-health(7) has an entry for: $title" test -n "$text"
    ok "$title: yellow from $warn" grep -qE "from $warn\b" <<< "${text//,/}"
    [[ $bad == infinite ]] || ok "$title: red from $bad" grep -qE "red from $bad\b" <<< "$text"
done < <(sed -nE 's/.*counted\("([^"]+)"; .*; ([0-9]+); ([0-9]+|infinite); ".*/\1|\2|\3/p' smartdisk.sh)
while read -r title; do
    titles=$((titles + 1)); ok "smartdisk-health(7) has an entry for: $title" test -n "$(entry "$title")"
done < <(sed -n '/--- severity/,/def tripped/p; /def nvme_errors/,/def scsi_errors/p' smartdisk.sh |
         grep -oE '"[A-Z][A-Za-z]*[ -][A-Za-z -]+",' | tr -d '",' | cat - <(echo Temperature) | sort -u)
ok "the titles were found in the code: $titles" test "$titles" -ge 15
for word in HEALTHY WARNING CRITICAL FAILING UNKNOWN; do ok "smartdisk-health(7) explains $word" test -n "$(entry $word)"; done

echo "$((count - fails)) of $count checks passed"
exit $((fails > 0))
