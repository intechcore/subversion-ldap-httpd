#!/usr/bin/env bash
# Lists the Debian packages of the running server that apt can upgrade, one
# "<package> <installed> -> <candidate>" per line. Runs as root inside the
# published image. The rebuild releases when it prints anything.
#
# The running server is apache2ctl, httpd, the enabled modules and the
# libraries they link. A module enabled in the Dockerfile joins by itself.
# Tools such as svnadmin or python3 do not serve requests and do not count.
set -euo pipefail

mapfile -t modules < <(awk '$1 == "LoadModule" { print $3 }' /etc/apache2/mods-enabled/*.load)
if [[ ${#modules[@]} -eq 0 ]]; then
    echo "No enabled Apache modules found" >&2
    exit 1
fi
binaries=(/usr/sbin/apache2 "${modules[@]}")

# ldd lists every library a binary loads, directly or through another one.
mapfile -t libraries < <(for binary in "${binaries[@]}"; do ldd "$binary"; done |
    awk '$2 == "=>" && $3 ~ /^\// { print $3 }' | sort -u)

# dpkg knows a file by the path it installed. Since the merged /usr, a library
# found under /lib may be known under /usr/lib only, so ask for both.
owner() {
    dpkg -S "$1" 2> /dev/null || dpkg -S "$(readlink -f "$1")"
}
packages=$(for file in /usr/sbin/apache2ctl "${binaries[@]}" "${libraries[@]}"; do
    owner "$file"
done | cut -d: -f1 | sort -u)
echo "Packages of the running server: $(echo "$packages" | paste -sd' ' -)" >&2

# A failed download must fail the check, not look like "no updates".
apt-get update -qq --error-on=any > /dev/null
# The simulation installs nothing. It follows the full-upgrade of the Dockerfile.
# "Inst <package> [<installed>] (<candidate> ...)".
apt-get -s dist-upgrade |
    awk 'NR == FNR { watched[$1] = 1; next }
        $1 == "Inst" && ($2 in watched) && $3 ~ /^\[/ {
            gsub(/[][()]/, "")
            print $2, $3, "->", $4
        }' <(echo "$packages") -
