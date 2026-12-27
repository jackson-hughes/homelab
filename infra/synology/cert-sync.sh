#!/bin/sh
set -eu
umask 077
export LC_ALL=C
host=storage.ducknet.io
config=/usr/local/etc/cert-sync
api=https://kube.helios.ducknet.io:6443
dsm=/usr/syno/bin/synowebapi
mode=${1:---check}
fail() { echo "$*" >&2; exit 1; }
case "$mode" in
    --check|--stage|--sync) ;;
    *) fail "Usage: cert-sync.sh [--check|--stage|--sync]" ;;
esac

# Fail closed if a DSM update moves /tmp onto persistent storage.
awk '$2 == "/tmp" && $3 == "tmpfs" {found=1} END {exit !found}' /proc/mounts ||
    fail '/tmp is not tmpfs'
work=$(mktemp -d /tmp/cert-sync.XXXXXXXX)
trap 'rm -rf "$work"' EXIT
trap 'exit 1' HUP INT TERM
cd "$work"

# The header file keeps the token out of process arguments and task logs.
curl -q -fsS --max-time 30 --cacert "$config/ca.crt" -H "@$config/header" \
    "$api/api/v1/namespaces/synology/secrets/synology-tls" -o secret.json
jq -er '.data["tls.crt"]' secret.json > cert.b64
base64 -d < cert.b64 > fullchain.pem
awk '/BEGIN CERTIFICATE/ {n++} n==1 {print}' fullchain.pem > cert.pem
awk '/BEGIN CERTIFICATE/ {n++} n>1 {print}' fullchain.pem > chain.pem
openssl verify -purpose sslserver -verify_hostname "$host" -untrusted chain.pem cert.pem
openssl x509 -in cert.pem -checkend 86400 -noout
fingerprint() { openssl x509 -in "$1" -noout -sha256 -fingerprint; }
wanted=$(fingerprint cert.pem)

list_certs() {
    "$dsm" --exec-fastwebapi api=SYNO.Core.Certificate.CRT method=list version=1 > list.json
    jq -e '.success == true and (.data.certificates | type == "array")' list.json >/dev/null ||
        fail 'Cannot read DSM certificates'
    jq -r --arg host "$host" '.data.certificates | map(select(.desc == $host)) |
        if length == 0 then "" elif length == 1 then .[0].id else error("duplicate DSM description") end' list.json
}
id=$(list_certs)
case "$id" in
    '') [ "$mode" != --sync ] || fail 'Missing managed certificate. Stage it first.' ;;
    null|*[!a-zA-Z0-9]*) fail 'Unexpected DSM certificate ID' ;;
    *) [ "$mode" != --stage ] || fail 'Managed certificate already exists' ;;
esac

served_fingerprint() {
    # Bound the entire TCP/TLS exchange using only DSM's shell and sleep.
    openssl s_client -connect 127.0.0.1:5001 -servername "$host" "$@" \
        </dev/null > served.pem 2>/dev/null &
    client=$!
    (
        sleep 5 &
        timer=$!
        trap 'kill "$timer" 2>/dev/null || :; exit 0' TERM
        wait "$timer" && kill -KILL "$client"
    ) >/dev/null 2>&1 &
    watchdog=$!

    status=0
    wait "$client" 2>/dev/null || status=$?
    kill "$watchdog" 2>/dev/null || :
    wait "$watchdog" 2>/dev/null || :
    [ "$status" -eq 0 ] || return 1
    fingerprint served.pem
}

verify_live() {
    for delay in 0 2 4 8 16; do
        sleep "$delay"
        if served=$(served_fingerprint -verify_hostname "$host" -verify_return_error) &&
            [ "$served" = "$wanted" ]; then
            echo "DSM serves $wanted"
            return
        fi
    done
    fail 'DSM did not serve the expected trusted certificate on port 5001'
}

if [ -n "$id" ]; then
    current=/usr/syno/etc/certificate/_archive/$id/cert.pem
    installed=$(fingerprint "$current")
    if [ "$installed" = "$wanted" ]; then
        echo 'Certificate already installed'
        if [ "$mode" = --sync ]; then verify_live; fi
        exit 0
    fi
    # Compare UTC notAfter dates without relying on GNU date on DSM.
    expiry() {
        end=$(openssl x509 -in "$1" -noout -enddate)
        echo "$end" | awk -F '[ =:]+' '
            NF != 8 || $8 != "GMT" {exit 1}
            {m=index("JanFebMarAprMayJunJulAugSepOctNovDec",$2)
             if (!m) exit 1
             printf "%04d%02d%02d%02d%02d%02d\n",$7,(m+2)/3,$3,$4,$5,$6}'
    }
    old=$(expiry "$current")
    new=$(expiry cert.pem)
    [ "$new" -gt "$old" ] || fail 'Refusing a certificate that expires no later'
fi

jq -er '.data["tls.key"]' secret.json > key.b64
base64 -d < key.b64 > key.pem
pub=$(openssl pkey -in key.pem -passin pass: -pubout)
leaf=$(openssl x509 -in cert.pem -noout -pubkey)
[ "$pub" = "$leaf" ] || fail 'Private key mismatch'
echo "Validated $host $wanted"
if [ "$mode" = --check ]; then
    echo "Dry run only. Target ID: ${id:-new, unassigned certificate}"
    exit 0
fi

if [ "$mode" = --stage ]; then
    jq -e '[.data.certificates[] | select(.is_default == true)] | length == 1' list.json >/dev/null ||
        fail 'Expected one existing default certificate'
    cp list.json before.json
else
    # DSM's default flag and the System default service binding can differ.
    # Match the installed leaf even if it expired during a prolonged outage.
    serving=$(served_fingerprint) || fail 'Cannot inspect DSM HTTPS'
    [ "$serving" = "$installed" ] || fail 'DSM is not serving the managed certificate'
    cp list.json before.json
    echo "Renewing DSM certificate $id"
fi

# Never request a default change. Only the explicit staging mode can omit the ID.
set -- --exec-fastwebapi api=SYNO.Core.Certificate method=import version=1 \
    "key_tmp=\"$work/key.pem\"" "cert_tmp=\"$work/cert.pem\"" \
    "inter_cert_tmp=\"$work/chain.pem\"" "desc=\"$host\""
if [ -n "$id" ]; then set -- "$@" "id=\"$id\""; fi
"$dsm" "$@" > result.json
jq -e '.success == true' result.json >/dev/null ||
    fail "DSM import failed (code $(jq -r '.error.code // "unknown"' result.json))"
if [ "$mode" = --stage ]; then
    staged=$(list_certs)
    case "$staged" in
        ''|null|*[!a-zA-Z0-9]*) fail 'Could not identify newly staged certificate' ;;
    esac
    jq -es --arg id "$staged" '
        def assignments: map({id, is_default, services: ((.services // []) | sort)}) | sort_by(.id);
        .[0].data.certificates as $before | .[1].data.certificates as $after |
        ([$before[] | select(.id == $id)] | length == 0) and
        ([$after[] | select(.id == $id)] | length == 1 and
            .[0].is_default == false and (.[0].services // []) == []) and
        (($before | assignments) == ([$after[] | select(.id != $id)] | assignments))
    ' before.json list.json >/dev/null || fail 'Check DSM assignments before proceeding. Do not retry import.'
    installed=$(fingerprint "/usr/syno/etc/certificate/_archive/$staged/cert.pem")
    [ "$installed" = "$wanted" ] || fail 'Staged fingerprint mismatch'
    echo "Staged DSM certificate $staged. Fingerprint verified, default and listed services unchanged."
else
    after=$(list_certs)
    [ "$after" = "$id" ] || fail 'Managed certificate ID changed during import'
    jq -es '
        def bindings: .data.certificates | map({id, is_default, services: ((.services // []) | sort)}) | sort_by(.id);
        (.[0] | bindings) == (.[1] | bindings)
    ' before.json list.json >/dev/null || fail 'DSM service assignments changed during import'
    echo "Verified DSM certificate $id and service assignments"
    verify_live
fi
