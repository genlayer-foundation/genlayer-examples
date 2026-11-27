// Shows where a GenLayer transaction is: status, votes, and the messages it sends.
//   npm run status -- 0x<GenLayer transaction id>
import { createClient } from "genlayer-js";
import { testnetBradbury } from "genlayer-js/chains";

const hash = process.argv[2];
if (!/^0x[0-9a-fA-F]{64}$/.test(hash ?? "")) throw new Error("usage: npm run status -- 0x<transaction id>");

const tx = await createClient({ chain: testnetBradbury }).getTransaction({ hash });
const json = (v) => JSON.stringify(v, (_, x) => (typeof x === "bigint" ? x.toString() : x), 2);
console.log(json({
  status: tx.statusName ?? tx.status,
  result: tx.resultName ?? tx.result,
  recipient: tx.recipient,
  votesRevealed: tx.lastRound?.votesRevealed,
  messages: tx.messages,
}));
