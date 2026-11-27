#!/usr/bin/env bash
# Runs one escrow end to end and follows it across both chains.
#   PRIVATE_KEY=0x... ESCROW=0x... INBOX=0x... SELLER=0x... \
#   TERMS="Pay when https://github.com/org/repo/pull/12 is merged" scripts/demo.sh
# The key pays as the buyer on Base Sepolia. It needs a little Base Sepolia ETH.
set -euo pipefail
cd "$(dirname "$0")/.."

base=https://sepolia.base.org
genlayer=https://rpc.testnet-chain.genlayer.com
amount=${AMOUNT:-0.0001ether}
deadline=$(( $(date +%s) + ${DEADLINE_DAYS:-3} * 86400 ))
: "${ESCROW:?}" "${INBOX:?}" "${SELLER:?}" "${TERMS:?}" "${PRIVATE_KEY:?}"

event_topic() { cast keccak "$1"; }

echo "1. Opening an escrow of $amount for $SELLER on Base Sepolia"
receipt=$(cast send "$ESCROW" 'open(address,uint64,string)' "$SELLER" "$deadline" "$TERMS" \
  --value "$amount" --private-key "$PRIVATE_KEY" --rpc-url $base --json)
opened=$(event_topic 'Opened(uint256,address,address,uint256,uint64,string)')
id=$(echo "$receipt" | jq -r --arg t "$opened" '.logs[] | select(.topics[0] == $t) | .topics[1]' | xargs cast to-dec)
echo "   escrow $id, transaction $(echo "$receipt" | jq -r .transactionHash)"

echo "2. Asking for a ruling"
fee=$(cast call "$ESCROW" 'rulingRequest(uint256)(bytes,uint256)' "$id" --rpc-url $base | tail -1 | cut -d' ' -f1)
receipt=$(cast send "$ESCROW" 'requestRuling(uint256)' "$id" --value "$fee" \
  --private-key "$PRIVATE_KEY" --rpc-url $base --json)
requested=$(event_topic 'RulingRequested(uint256,uint32,address,bytes32)')
message=0x$(echo "$receipt" | jq -r --arg t "$requested" '.logs[] | select(.topics[0] == $t) | .data' | cut -c67-130)
echo "   Hyperlane message https://explorer.hyperlane.xyz/message/$message"
from_base=$(echo "$receipt" | jq -r .blockNumber | xargs cast to-dec)
from_genlayer=$(cast block-number --rpc-url $genlayer)

echo "3. Waiting for the message to reach GenLayerInbox on GenLayer Chain Testnet (a few minutes)"
forwarded=$(event_topic 'Forwarded(bytes32,bytes32,uint256)')
escrow_topic=0x000000000000000000000000$(echo "${ESCROW#0x}" | tr 'A-F' 'a-f')
until gl_tx=$(cast logs --address "$INBOX" --from-block "$from_genlayer" "$forwarded" "$escrow_topic" \
    --rpc-url $genlayer --json | jq -er '.[-1].topics[2]'); do sleep 20; done
echo "   GenLayer transaction $gl_tx (npm run status -- $gl_tx)"

echo "4. Waiting for the ruling to be finalized and delivered to Base Sepolia (finalization takes a while)"
released=$(event_topic 'Released(uint256,address,uint256,string)')
not_met=$(event_topic 'NotMet(uint256,string)')
refunded=$(event_topic 'Refunded(uint256,address,uint256)')
stale=$(event_topic 'StaleRulingIgnored(uint256,uint32,bool,string)')
id_topic=$(cast to-uint256 "$id")
cursor=$from_base
while true; do
  # sepolia.base.org answers eth_getLogs for at most 200 blocks at a time.
  latest=$(cast block-number --rpc-url $base)
  from=$(( cursor > latest - 199 ? cursor : latest - 199 ))
  logs=$(cast logs --address "$ESCROW" --from-block "$from" --to-block "$latest" --rpc-url $base --json \
    | jq -c --arg id "$id_topic" '[.[] | select(.topics[1] == $id)]')
  cursor=$(( latest + 1 ))
  for row in $(echo "$logs" | jq -r '.[] | @base64'); do
    log=$(echo "$row" | base64 --decode)
    topic=$(echo "$log" | jq -r '.topics[0]'); data=$(echo "$log" | jq -r .data)
    case "$topic" in
      "$released") echo "   Released to $SELLER: $(cast abi-decode --input 'f(uint256,string)' "$data" | tail -1)"; exit 0 ;;
      "$not_met")  echo "   Not met, the escrow is open again: $(cast abi-decode --input 'f(string)' "$data")"; exit 0 ;;
      "$refunded") echo "   The buyer reclaimed the escrow before a ruling arrived"; exit 0 ;;
      "$stale")    echo "   An answer to an earlier question arrived and was ignored" ;;
    esac
  done
  sleep 30
done
