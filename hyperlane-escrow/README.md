# Hyperlane escrow: an escrow released by a GenLayer intelligent contract

This is an escrow on Base Sepolia, written in Solidity. It pays out when a GenLayer intelligent contract says its terms are met. The terms are plain words, for example:

> Pay when https://github.com/org/repo/pull/12 is merged

Either party can ask for a ruling. The question goes over Hyperlane to GenLayer Chain Testnet. There the intelligent contract reads the web page, an LLM decides, and five validators check the decision. The answer comes back to Base Sepolia as an external message, which GenLayer sends only once the transaction is finalized.

```
Base Sepolia                     GenLayer Chain Testnet (Testnet Bradbury)
────────────                     ─────────────────────────────────────────
Escrow.requestRuling(id)
  └─ Mailbox.dispatch ──Hyperlane──▶ GenLayerInbox.handle
                                       └─ ConsensusMain.addTransaction
                                            └─ EscrowJudge.rule(escrow, (id, terms))
                                                 reads the page, LLM decides,
                                                 validators agree on met / not met
                                                 on finalization:
Escrow.handle(id, met, reason) ◀──Hyperlane── Mailbox.dispatch (external message)
  met:     pays the seller
  not met: the escrow is open again
```

## The contracts

- [`src/Escrow.sol`](src/Escrow.sol) runs on Base Sepolia.
  - `open(seller, deadline, terms)` locks the ETH sent with it.
  - `requestRuling(id)` asks the judge. Only one question is open at a time. Each question has a round number, and only the answer to the latest round counts.
  - `handle` accepts rulings only from the Mailbox, from GenLayer Chain Testnet, sent by the judge.
  - An answer can fail to arrive, for example when validators can't agree. After a day either party can ask again.
  - After the deadline the buyer can `reclaim(id)`, so the money never depends on an answer arriving. A question still open at the deadline gets its full day first.
- [`src/GenLayerInbox.sol`](src/GenLayerInbox.sol) runs on GenLayer Chain Testnet.
  - It turns a Hyperlane message into a GenLayer transaction: `rule(sender, body)`.
  - It pays the consensus fee (about 0.04 GEN, mostly a budget that is refunded when unused) from GEN sent to it beforehand.
  - It reserves gas for the judge's reply.
  - It serves only the Base Sepolia contracts its deployer allows. Each question holds about 0.04 GEN until it is finalized, so an open inbox could be drained.
  - The judge replies to whichever contract asked.
  - The deployer can `sweep` the GEN back out.
- [`src/GenVMCalldata.sol`](src/GenVMCalldata.sol) builds GenLayer calldata in Solidity. Its tests check it byte for byte against genlayer-js.
- [`judge/escrow_judge.py`](judge/escrow_judge.py) is the intelligent contract.
  - It takes the first web address in the terms.
  - A GitHub pull request is read through GitHub's API. The LLM sees only its state, merge status, merge time, base branch and title, never the description the seller wrote.
  - Validators check the verdict, not the wording of the reason.
    - Each validator must see "met" for itself before money moves.
    - "Not met" is always accepted, since it only reopens the escrow. This keeps a validator that couldn't read the page (GitHub rate-limits) from blocking agreement.
  - Every question gets an answer: an unreadable page or an unclear answer is "not met", so the escrow can ask again later.

Addresses of the Mailboxes, security modules and consensus contracts are in [`script/Addresses.sol`](script/Addresses.sol).

## Who is trusted

- **The escrow** trusts the judge's address on GenLayer Chain Testnet and the Hyperlane security module that checks messages from there.
- **The judge** trusts the inbox to report honestly which Base Sepolia contract asked.
- **The inbox** trusts Hyperlane's Base Sepolia validator, which signs every message (one of one on testnet), and serves only the senders it allows.
- **The verdict** is only as good as the page and the prompt.
  - For GitHub pull requests the judge passes the LLM only fields the seller can't write freely.
  - Any other page is passed as rendered text, and the page can contain text written to sway the LLM.

This is a testnet example. It has not been audited.

## Tests

```bash
forge test
```

```bash
cd judge && python3 -m venv .venv && .venv/bin/pip install -r requirements.txt
GENVM_VERSION=v0.6.0-rc17 .venv/bin/pytest tests
```

The `pytest` command runs the judge in GenVM locally with the web and the LLM mocked. It checks the reply byte for byte: Mailbox address, `dispatch` selector, destination, recipient and body.

`scripts/simulate-inbox.sh` checks the one thing local tests can't: that `GenLayerInbox.handle` creates a transaction on the live Testnet Bradbury contracts. It runs the call with `eth_call` and state overrides, so nothing is sent. Anvil forks can't do this, because GenLayer's consensus contracts call Arbitrum precompiles.

## Deploying

Run these from this folder. You need a key with a little ETH on Base Sepolia and GEN on GenLayer Chain Testnet. Run `npm ci` and `git submodule update --init` first.

1. Deploy the inbox on GenLayer Chain Testnet:
   ```bash
   forge script script/Deploy.s.sol:DeployInbox --rpc-url genlayer_testnet --broadcast --private-key $PRIVATE_KEY
   ```
2. Deploy the judge on Testnet Bradbury, pointing at the inbox:
   ```bash
   INBOX=0x... npm run deploy-judge
   ```
3. Tell the inbox where the judge is, and give it GEN for fees (unused fees come back to it):
   ```bash
   cast send $INBOX 'setJudge(address)' $JUDGE --rpc-url genlayer_testnet --private-key $PRIVATE_KEY
   ```
   ```bash
   cast send $INBOX --value 1ether --rpc-url genlayer_testnet --private-key $PRIVATE_KEY
   ```
4. Deploy the escrow on Base Sepolia:
   ```bash
   INBOX=0x... JUDGE=0x... forge script script/Deploy.s.sol:DeployEscrow --rpc-url base_sepolia --broadcast --private-key $PRIVATE_KEY
   ```
5. Let the inbox serve the escrow:
   ```bash
   cast send $INBOX 'allowSender(address,bool)' $ESCROW true --rpc-url genlayer_testnet --private-key $PRIVATE_KEY
   ```
6. Run one escrow end to end. The key pays as the buyer:
   ```bash
   PRIVATE_KEY=0x... ESCROW=0x... INBOX=0x... SELLER=0x... TERMS="Pay when https://github.com/org/repo/pull/12 is merged" scripts/demo.sh
   ```

`npm run status -- <GenLayer transaction id>` shows a ruling's progress: status, votes and the message it sends.

## Timing and cost

- **Hyperlane** delivers in a few minutes each way and charges nothing on these testnet routes today.
- **The ruling** arrives once the GenLayer transaction is finalized, which includes the appeal window.
- **Unanswered questions** can be asked again after a day.
- **On GenLayer** the inbox pays the fee from its GEN, and unspent fee budget comes back to it.
- **Reply gas:** 500,000 gas is reserved for the reply (`Mailbox.dispatch` uses about 150,000).

## Known limits

- **Reading results:** the public GenLayer Chain Testnet RPC has no `gen_call`, so the example reads results from events on both chains, not from intelligent-contract state.
- **GitHub rate limit:** GitHub's API allows 60 unauthenticated requests an hour per address. Each validator fetches the page once per ruling.
- **Not yet run end to end on testnet:** that needs a funded key. The local tests and the live simulation cover each hop separately.
