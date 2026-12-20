#!/usr/bin/env bash
# Keep trying to launch the A1.Flex instance until capacity opens.
# Free-tier A1 capacity in ap-sydney-1 is a lottery — this polls until it wins.
# Alternates between 2 OCPU/12 GB (full Always Free allowance) and 1 OCPU/6 GB
# (smaller requests can fit into smaller capacity gaps).
# Writes the resulting instance OCID + public IP to /tmp/mova-vm.json when done.

set -uo pipefail

COMP="ocid1.compartment.oc1..aaaaaaaa6ob6qe3u5gsc35jamf2oij5crhxdtsdmzrcme2xwkksibcwhkpca"
SUBNET="ocid1.subnet.oc1.ap-sydney-1.aaaaaaaavljptpgqprvpsrpkf7klhqajygur3v66ceeawofsqb63c5zbeela"
IMAGE="ocid1.image.oc1.ap-sydney-1.aaaaaaaaqco55d6aberb4roybhqetfg5tamqjepe5z2j7wf7enqj5mkypjlq"
AD="erlh:AP-SYDNEY-1-AD-1"
KEYS="/tmp/mova_ssh_keys.pub"
CLOUDINIT="$(cd "$(dirname "$0")" && pwd)/cloud-init.yaml"
OUT="/tmp/mova-vm.json"
LOG="/tmp/mova-launch.log"

# already launched?
if [[ -f "$OUT" ]] && jq -e '.instance_id' "$OUT" >/dev/null 2>&1; then
  echo "already done: $(cat "$OUT")" && exit 0
fi

attempt=0
while true; do
  attempt=$((attempt + 1))
  # alternate 2/12 (odd attempts) and 1/6 (even attempts)
  if (( attempt % 2 == 1 )); then SHAPECFG='{"ocpus":2,"memoryInGBs":12}'; else SHAPECFG='{"ocpus":1,"memoryInGBs":6}'; fi

  result=$(oci compute instance launch \
    --availability-domain "$AD" \
    --compartment-id "$COMP" \
    --shape "VM.Standard.A1.Flex" \
    --shape-config "$SHAPECFG" \
    --subnet-id "$SUBNET" \
    --image-id "$IMAGE" \
    --display-name "mova-sync" \
    --assign-public-ip true \
    --ssh-authorized-keys-file "$KEYS" \
    --user-data-file "$CLOUDINIT" \
    --query 'data.id' --raw-output 2>&1)

  if [[ "$result" == ocid1.instance.* ]]; then
    echo "$(date -u +%T) SUCCESS attempt $attempt ($SHAPECFG) -> $result" | tee -a "$LOG"
    # fetch public IP once VNIC attaches
    sleep 20
    ip=$(oci compute instance list-vnics --instance-id "$result" \
      --query 'data[0]."public-ip"' --raw-output 2>/dev/null || echo "")
    jq -n --arg id "$result" --arg ip "$ip" --arg shape "$SHAPECFG" \
      '{instance_id:$id, public_ip:$ip, shape:$shape}' > "$OUT"
    echo "IP: $ip" | tee -a "$LOG"
    exit 0
  fi

  echo "$(date -u +%T) attempt $attempt ($SHAPECFG): ${result:0:120}" >> "$LOG"
  sleep $((45 + RANDOM % 45))
done
