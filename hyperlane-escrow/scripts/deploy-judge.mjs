// Deploys judge/escrow_judge.py to Testnet Bradbury.
//   PRIVATE_KEY=0x... INBOX=0x<GenLayerInbox> npm run deploy-judge
import { readFileSync } from "node:fs";
import { createClient, createAccount } from "genlayer-js";
import { testnetBradbury } from "genlayer-js/chains";

const inbox = process.env.INBOX;
if (!/^0x[0-9a-fA-F]{40}$/.test(inbox ?? "")) throw new Error("Set INBOX to the GenLayerInbox address");

const client = createClient({ chain: testnetBradbury, account: createAccount(process.env.PRIVATE_KEY) });
const code = readFileSync(new URL("../judge/escrow_judge.py", import.meta.url), "utf8");

const fees = await client.estimateTransactionFees({});
const hash = await client.deployContract({
  code,
  args: [inbox],
  fees: { distribution: fees.distribution, feeValue: fees.feeValue },
});
console.log(`GenLayer transaction ${hash}; waiting for consensus...`);

const receipt = await client.waitForTransactionReceipt({ hash, waitUntil: "decided", fullTransaction: true });
const judge = receipt.txDataDecoded?.contractAddress ?? receipt.recipient;
console.log(`EscrowJudge deployed at ${judge}`);
