#!/usr/bin/env bash
# Variables in single-quoted commands expand on DSM.
# shellcheck disable=SC2016
set -euo pipefail
if [[ -z ${1:-} || $# -gt 2 || ( $# == 2 && $2 != --stage ) ]]; then
    echo 'Usage: install.sh <dsm-admin> [--stage]' >&2
    exit 2
fi
mode=${2:---sync}
cd "$(dirname "$0")"
umask 077
client=(kubectl -n synology)
target=storage.ducknet.io
local_tmp=$(mktemp -d /tmp/cert-client.XXXXXXXX)
ssh_cmd=(ssh -l "$1" -p 932 -o ForwardAgent=no -o ClearAllForwardings=yes
    -o ControlMaster=auto -o ControlPath="$local_tmp/socket" -o ControlPersist=60)
remote=
cleanup() {
    if [[ -n $remote ]]; then
        "${ssh_cmd[@]}" -T "$target" "rm -rf '$remote'" ||
            echo "Check temporary directory $remote on DSM" >&2
    fi
    "${ssh_cmd[@]}" -O exit "$target" 2>/dev/null || true
    rm -rf "$local_tmp"
}
trap cleanup EXIT

# Validate the path before using it in cleanup or sending any credentials.
upload=$("${ssh_cmd[@]}" -T "$target" '
    awk '\''$2 == "/tmp" && $3 == "tmpfs" {ok=1} END {exit !ok}'\'' /proc/mounts &&
    mktemp -d /tmp/cert-upload.XXXXXXXX')
[[ $upload =~ ^/tmp/cert-upload\.[a-zA-Z0-9]{8}$ ]] || { echo "Unexpected SSH output" >&2; exit 1; }
remote=$upload
ca=$("${client[@]}" get configmap kube-root-ca.crt -o 'jsonpath={.data.ca\.crt}' | openssl base64 -A)
test -n "$ca"
token=$("${client[@]}" get secret dsm-certificate-reader -o 'jsonpath={.data.token}' |
    openssl base64 -d -A)
test -n "$token"
digest=$({
    printf '%s' "$ca" | openssl base64 -d -A
    printf 'Authorization: Bearer %s\n' "$token"
    cat cert-sync.sh
} | openssl dgst -sha256 | awk '{print $NF}')

# A broken SSH stream can look like a clean EOF to cat. Keep remote cleanup
# armed until the complete upload verifies, even if we cannot reconnect.
{
    printf '%s\n' "$ca"
    printf 'Authorization: Bearer %s\n' "$token"
    cat cert-sync.sh
} | "${ssh_cmd[@]}" -T "$target" "
    set -eu
    umask 077
    trap 'rm -rf $remote' EXIT
    trap 'exit 1' HUP INT TERM
    cd '$remote'
    IFS= read -r ca
    printf '%s\n' \"\$ca\" | base64 -d > ca.crt
    IFS= read -r header
    printf '%s\n' \"\$header\" > header
    cat > cert-sync.sh
    actual=\$(cat ca.crt header cert-sync.sh | openssl dgst -sha256)
    test \"\${actual##* }\" = '$digest'
    trap - EXIT"
unset token

# Copy into a root-only directory before verifying and executing the script.
"${ssh_cmd[@]}" -t "$target" "sudo /bin/sh -c '
    set -eu
    umask 077
    dir=\$(mktemp -d /tmp/cert-install.XXXXXXXX)
    trap \"rm -rf \$dir\" EXIT
    cd \"\$dir\"
    cp $remote/ca.crt $remote/header $remote/cert-sync.sh .
    actual=\$(cat ca.crt header cert-sync.sh | openssl dgst -sha256)
    test \"\${actual##* }\" = $digest
    config=/usr/local/etc/cert-sync
    script=/usr/local/sbin/cert-sync.sh
    mkdir -p /usr/local/etc /usr/local/sbin
    test ! -L \$config
    mkdir -p \$config
    test \"\$(stat -c %u \$config)\" = 0
    chmod 700 \$config
    for file in ca.crt header; do
        cp \"\$file\" \"\$config/\$file.new\"
        chmod 600 \"\$config/\$file.new\"
        mv -f \"\$config/\$file.new\" \"\$config/\$file\"
    done
    cp cert-sync.sh \$script.new
    chmod 700 \$script.new
    mv -f \$script.new \$script
    /bin/sh \$script $mode
'"
