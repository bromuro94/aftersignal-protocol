#!/usr/bin/env node
/**
 * AfterSignal load-test / live-activity engine (TESTNET ONLY by default).
 *
 * Drives ActivityEmitter mega-batches on Base Sepolia (or Arbitrum Sepolia):
 * 1 origin tx -> N vault Heartbeat + GuardianAttested + feed AnswerUpdated
 * events -> RSC fleet reactions on Reactive Lasna -> AlertHub callbacks.
 *
 * Honest framing: this is a documented load test + live protocol activity
 * generator for demos/hackathons. It is NOT organic user activity.
 *
 * Env:
 *   RPC_URL          origin RPC (default https://sepolia.base.org)
 *   PRIVATE_KEY      emitter owner key (testnet deployer; never mainnet here)
 *   EMITTER          ActivityEmitter address
 *   VAULTS           comma-separated demo vault addresses (hook+guardian set)
 *   FEEDS            comma-separated mock feed addresses (optional)
 *   BATCHES          number of mega-batch txs (default 10)
 *   INTERVAL_MS      delay between batches (default 2000, rate control)
 *   STATE_FILE       resumable state (default script/.load-state.json)
 *   DRY_RUN=1        estimate only, send nothing
 *
 * Reactive-tx estimate per mega-batch with V vaults + F feeds:
 *   reactions ≈ V*(2 heartbeat watchers + 1 guardian mirror) + F price watcher
 *   callbacks ≈ V*(aggregator alert + guardian alert) + F price alerts (if band)
 */
import { createPublicClient, createWalletClient, http, parseAbi } from "../sdk/node_modules/viem/_esm/index.js";
import { privateKeyToAccount } from "../sdk/node_modules/viem/_esm/accounts/index.js";
import { readFileSync, writeFileSync, existsSync } from "node:fs";

const env = process.env;
const RPC_URL = env.RPC_URL || "https://sepolia.base.org";
const BATCHES = Number(env.BATCHES || 10);
const INTERVAL_MS = Number(env.INTERVAL_MS || 2000);
const STATE_FILE = env.STATE_FILE || new URL(".load-state.json", import.meta.url).pathname;
const DRY_RUN = env.DRY_RUN === "1";

const emitter = env.EMITTER;
const vaults = (env.VAULTS || "").split(",").map((s) => s.trim()).filter(Boolean);
const feeds = (env.FEEDS || "").split(",").map((s) => s.trim()).filter(Boolean);
if (!emitter || vaults.length === 0) {
  console.error("Set EMITTER and VAULTS env vars. See docs/LOAD_TEST.md");
  process.exit(1);
}
if (!DRY_RUN && !env.PRIVATE_KEY) {
  console.error("Set PRIVATE_KEY (testnet only) or DRY_RUN=1");
  process.exit(1);
}

const abi = parseAbi([
  "function megaBatch(address[] vaults, address[] feeds, int256[] answers)",
  "function totalBatches() view returns (uint256)",
  "function totalEventsEmitted() view returns (uint256)",
]);

const publicClient = createPublicClient({ transport: http(RPC_URL) });
const answers = feeds.map((_, i) => BigInt(140e8 + i * 1e8)); // beyond 5% band vs $130 ref

const reactionsPerBatch = vaults.length * 3 + feeds.length;
const callbacksPerBatch = vaults.length * 2 + feeds.length;
console.log(`Emitter ${emitter} | vaults=${vaults.length} feeds=${feeds.length}`);
console.log(`Per batch: ~${reactionsPerBatch} reactive txs, ~${callbacksPerBatch} callbacks`);
console.log(`Plan: ${BATCHES} batches => ~${reactionsPerBatch * BATCHES} reactive txs, ~${callbacksPerBatch * BATCHES} callbacks`);

let state = { done: 0, hashes: [], gasUsed: "0" };
if (existsSync(STATE_FILE)) {
  state = JSON.parse(readFileSync(STATE_FILE, "utf8"));
  console.log(`Resuming: ${state.done} batches already done`);
}

if (DRY_RUN) {
  const account = privateKeyToAccount(env.PRIVATE_KEY || "0xac0974bec39a17e36ba4a6b4d238ff944bacb478cbed5efcae784d7bf4f2ff80");
  const gas = await publicClient.estimateContractGas({
    address: emitter, abi, functionName: "megaBatch", args: [vaults, feeds, answers], account,
  }).catch((e) => { console.log("estimate failed (emitter/vaults not set up?):", e.shortMessage || e.message); return 0n; });
  console.log(`Estimated gas per mega-batch: ${gas}`);
  if (gas > 0n) {
    const per1000 = (gas * 1000n) / BigInt(reactionsPerBatch);
    console.log(`Gas per 1,000 reactive txs: ~${per1000}`);
    for (const gwei of [0.001, 0.01, 0.1, 1]) {
      console.log(`  at ${gwei} gwei: ~${(Number(per1000) * gwei / 1e9).toFixed(6)} ETH per 1,000 reactive txs`);
    }
  }
  process.exit(0);
}

const account = privateKeyToAccount(env.PRIVATE_KEY);
const wallet = createWalletClient({ account, transport: http(RPC_URL) });
const balance = await publicClient.getBalance({ address: account.address });
console.log(`Sender ${account.address} balance ${balance} wei`);

for (let i = state.done; i < BATCHES; i++) {
  const hash = await wallet.writeContract({
    address: emitter, abi, functionName: "megaBatch", args: [vaults, feeds, answers],
  });
  const receipt = await publicClient.waitForTransactionReceipt({ hash });
  state.done = i + 1;
  state.hashes.push(hash);
  state.gasUsed = (BigInt(state.gasUsed) + receipt.gasUsed).toString();
  writeFileSync(STATE_FILE, JSON.stringify(state, null, 2));
  console.log(`batch ${i + 1}/${BATCHES} tx=${hash} gas=${receipt.gasUsed} cumulativeReactive≈${reactionsPerBatch * state.done}`);
  if (i + 1 < BATCHES) await new Promise((r) => setTimeout(r, INTERVAL_MS));
}

const [totalBatches, totalEvents] = await Promise.all([
  publicClient.readContract({ address: emitter, abi, functionName: "totalBatches" }),
  publicClient.readContract({ address: emitter, abi, functionName: "totalEventsEmitted" }),
]);
console.log(`Done. On-chain counters: totalBatches=${totalBatches} totalEventsEmitted=${totalEvents}`);
console.log(`Origin gas used this run: ${state.gasUsed}`);
console.log("Verify RSC reactions on https://lasna.reactscan.net (RSC contract pages) and AlertHub events on origin explorer.");
