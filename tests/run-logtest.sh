#!/usr/bin/env bash
# Load the decoders and rules into a throwaway wazuh-manager container and check
# every line of tests/samples.tsv (expected_rule_id <TAB> expected_level <TAB> log).
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
repo="$(dirname "$here")"
image="${WAZUH_IMAGE:-wazuh/wazuh-manager:4.14.11}"
name="wazuh-lkrg-test-$$"
docker run -d --rm --platform linux/amd64 --name "$name" "$image" >/dev/null
trap 'docker rm -f "$name" >/dev/null 2>&1 || true' EXIT
for _ in $(seq 1 60); do
  docker exec "$name" test -S /var/ossec/queue/sockets/logtest 2>/dev/null && break
  sleep 3
done
docker cp "$repo/lkrg_decoders.xml" "$name:/var/ossec/etc/decoders/lkrg_decoders.xml"
docker cp "$repo/lkrg_rules.xml" "$name:/var/ossec/etc/rules/lkrg_rules.xml"
docker exec "$name" chown wazuh:wazuh /var/ossec/etc/decoders/lkrg_decoders.xml /var/ossec/etc/rules/lkrg_rules.xml
docker exec "$name" /var/ossec/bin/wazuh-control restart >/dev/null 2>&1
for _ in $(seq 1 60); do
  docker exec "$name" test -S /var/ossec/queue/sockets/logtest 2>/dev/null && break
  sleep 2
done
if docker exec "$name" grep -E "lkrg_(rules|decoders)\.xml|ERROR|CRITICAL" /var/ossec/logs/ossec.log | grep -iE "error|critical"; then
  echo "FAIL: analysisd reported errors"; exit 1
fi
pass=0; fail=0
while IFS=$'\t' read -r rule level log; do
  [ -z "$rule" ] && continue
  out="$(printf '%s\n' "$log" | docker exec -i "$name" /var/ossec/bin/wazuh-logtest 2>&1)"
  got_id="$(printf '%s\n' "$out" | sed -n "/Phase 3/,\$p" | sed -n "s/.*id: '\([0-9]*\)'.*/\1/p" | head -1)"
  got_level="$(printf '%s\n' "$out" | sed -n "/Phase 3/,\$p" | sed -n "s/.*level: '\([0-9]*\)'.*/\1/p" | head -1)"
  if [ "$got_id" = "$rule" ] && [ "$got_level" = "$level" ]; then
    pass=$((pass + 1))
  else
    fail=$((fail + 1)); echo "FAIL want $rule/$level got ${got_id:-none}/${got_level:-none}: $log"
  fi
done < "$here/samples.tsv"
echo "pass=$pass fail=$fail"
[ "$fail" -eq 0 ]
