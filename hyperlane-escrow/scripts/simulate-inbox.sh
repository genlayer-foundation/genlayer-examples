#!/usr/bin/env bash
# Checks, without sending anything, that GenLayerInbox.handle can create a transaction on Testnet
# Bradbury: runs it on the real chain with eth_call and state overrides (a funded inbox at a made-up
# address, its judge set to an intelligent contract that already exists), then prints the gas.
# Local forks cannot do this: GenLayer consensus calls Arbitrum precompiles that anvil lacks.
set -euo pipefail
cd "$(dirname "$0")/.."

rpc=https://rpc.testnet-chain.genlayer.com
mailbox=0x6Ee210B4c78D03cE422da56ccfA7f89e7bCfDc38
inbox=0x00000000000000000000000000000000000E5C40
judge=${JUDGE:-0xc2b76403ca9587e3efde4d810cea72187a8cf3e4}
code=$(forge script script/InboxRuntimeCode.s.sol 2>/dev/null | grep -o '0x[0-9a-f]\{100,\}')
sender=0x000000000000000000000000000000000000000000000000000000000000beef
body=$(cast abi-encode 'f(uint256,uint32,string)' 1 1 'Pay when https://github.com/org/repo/pull/12 is merged')
data=$(cast calldata 'handle(uint32,bytes32,bytes)' 84532 $sender "$body")
judge_slot=0x000000000000000000000000$(echo "${judge#0x}" | tr 'A-F' 'a-f')
allowed_slot=$(cast index bytes32 $sender 1)  # allowedSenders[sender]: the mapping is slot 1

request=$(jq -n --arg from $mailbox --arg to $inbox --arg data "$data" --arg code "$code" --arg judge "$judge_slot" --arg allowed "$allowed_slot" '{
  jsonrpc: "2.0", id: 1, method: "eth_estimateGas",
  params: [{from: $from, to: $to, data: $data, gasPrice: "0x989680"}, "latest", {
    ($to): {code: $code, balance: "0xde0b6b3a7640000", stateDiff: {("0x" + "0" * 64): $judge, ($allowed): ("0x" + "0" * 63 + "1")}},
    ($from): {balance: "0xde0b6b3a7640000"}}]}')
result=$(curl -s $rpc -H 'content-type: application/json' -d "$request")
gas=$(echo "$result" | jq -r '.result // empty')
[ -n "$gas" ] || { echo "handle would fail: $result" >&2; exit 1; }
echo "handle succeeds on Testnet Bradbury; gas $(cast to-dec "$gas")"
