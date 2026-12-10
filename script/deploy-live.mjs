#!/usr/bin/env node
/** AfterSignal v2 live deployment orchestrator (testnet).
 * Reads deployer key from $PRIVATE_KEY or $DEPLOYER_WALLET_FILE
 * (JSON list with private_key; never prints it). Demo keys generated locally -> script/.demo-keys.json
 * (gitignored). State -> script/.deployment-state.json (resumable-ish).
 * Phases: node script/deploy-live.mjs deploy|status|veto|claims
 */
import { createPublicClient, createWalletClient, http, parseEther, formatEther, encodeFunctionData } from "../sdk/node_modules/viem/_esm/index.js";
import { privateKeyToAccount, generatePrivateKey } from "../sdk/node_modules/viem/_esm/accounts/index.js";
import { readFileSync, writeFileSync, existsSync } from "node:fs";

const BASE_RPC = "https://sepolia.base.org";
const LASNA_RPC = "https://lasna-rpc.rnk.dev/";
const PROXY = "0x476F44b11F5C942c58f4c8E3d0300E5710743585";
const STATE_FILE = new URL(".deployment-state.json", import.meta.url).pathname;
const KEYS_FILE = new URL(".demo-keys.json", import.meta.url).pathname;

const pk = process.env.PRIVATE_KEY ?? (() => { const w = JSON.parse(readFileSync(process.env.DEPLOYER_WALLET_FILE, "utf8"))[0]; return w.private_key.startsWith("0x") ? w.private_key : "0x" + w.private_key; })();
const deployer = privateKeyToAccount(pk);

const basePub = createPublicClient({ transport: http(BASE_RPC) });
const lasnaPub = createPublicClient({ transport: http(LASNA_RPC) });
const baseWal = createWalletClient({ account: deployer, transport: http(BASE_RPC) });
const lasnaWal = createWalletClient({ account: deployer, transport: http(LASNA_RPC) });

let state = existsSync(STATE_FILE) ? JSON.parse(readFileSync(STATE_FILE, "utf8")) : { txs: {} };
const save = () => writeFileSync(STATE_FILE, JSON.stringify(state, null, 2));

function artifact(name) {
  const paths = [
    `../out/${name}.sol/${name}.json`,
    `../out/ReactiveFleet.sol/${name}.json`,
    `../out/Novelty.sol/${name}.json`,
    `../out/Mocks.sol/${name}.json`,
    `../out/PriceOracle.sol/${name}.json`,
  ];
  for (const p of paths) {
    try {
      const d = JSON.parse(readFileSync(new URL(p, import.meta.url), "utf8"));
      return { abi: d.abi, bytecode: d.bytecode.object };
    } catch {}
  }
  throw new Error("artifact not found " + name);
}

async function deploy(pub, wal, name, args = [], value = 0n) {
  const { abi, bytecode } = artifact(name);
  const ov = wal === lasnaWal ? { type: "legacy", gasPrice: 100000000000n } : {};
  const hash = await wal.deployContract({ abi, bytecode, args, value, ...ov });
  const r = await pub.waitForTransactionReceipt({ hash });
  if (r.status !== "success") throw new Error(`deploy ${name} failed ${hash}`);
  console.log(`${name}: ${r.contractAddress} tx=${hash} gas=${r.gasUsed}`);
  state.txs[`deploy_${name}_${r.contractAddress}`] = hash;
  save();
  return r.contractAddress;
}

async function send(pub, wal, label, req) {
  const ov = wal === lasnaWal ? { type: "legacy", gasPrice: 100000000000n } : {};
  const hash = await wal.writeContract({ ...req, ...ov });
  const r = await pub.waitForTransactionReceipt({ hash });
  if (r.status !== "success") throw new Error(`${label} failed ${hash}`);
  console.log(`${label}: tx=${hash} gas=${r.gasUsed}`);
  state.txs[label] = hash;
  save();
  return r;
}

async function balances() {
  console.log("deployer", deployer.address);
  console.log("Base Sepolia ETH", formatEther(await basePub.getBalance({ address: deployer.address })));
  console.log("Lasna lREACT", formatEther(await lasnaPub.getBalance({ address: deployer.address })));
}

function demoKeys() {
  if (existsSync(KEYS_FILE)) return JSON.parse(readFileSync(KEYS_FILE, "utf8"));
  const keys = {};
  for (const n of ["beneficiary1", "beneficiary2", "beneficiary3", "guardian1", "guardian2"]) {
    const k = generatePrivateKey();
    keys[n] = { address: privateKeyToAccount(k).address, private_key: k };
  }
  writeFileSync(KEYS_FILE, JSON.stringify(keys, null, 2), { mode: 0o600 });
  return keys;
}

async function phaseDeploy() {
  await balances();
  const keys = demoKeys();
  for (const [n, k] of Object.entries(keys)) console.log(n, k.address);
  state.demoAddresses = Object.fromEntries(Object.entries(keys).map(([n, k]) => [n, k.address]));

  // 1. Primary RSC on Lasna
  if (!state.rsc) state.rsc = await deploy(lasnaPub, lasnaWal, "InheritanceReactiveV2", [84532n], parseEther("0.25"));
  save();

  // 2. Base Sepolia: factory, oracle, mocks, feeds, hub, emitter
  if (!state.factory) state.factory = await deploy(basePub, baseWal, "VaultFactory", [PROXY, state.rsc, 0n]);
  if (!state.mockOracle) state.mockOracle = await deploy(basePub, baseWal, "MockOracle", [3000n * 10n ** 8n]);
  if (!state.oracleAdapter) state.oracleAdapter = await deploy(basePub, baseWal, "PriceOracleAdapter", [state.mockOracle]);
  if (!state.mockStock) state.mockStock = await deploy(basePub, baseWal, "MockStock");
  if (!state.mockUsdc) state.mockUsdc = await deploy(basePub, baseWal, "MockUSDC");
  state.feeds = state.feeds || [];
  while (state.feeds.length < 3) {
    state.feeds.push(await deploy(basePub, baseWal, "MockOracle", [130n * 10n ** 8n]));
    save();
  }
  if (!state.hub) state.hub = await deploy(basePub, baseWal, "AlertHub", [PROXY, state.rsc]);
  if (!state.emitter) state.emitter = await deploy(basePub, baseWal, "ActivityEmitter");
  // fund hub for callback fees
  if (!state.txs.fund_hub) {
    const hash = await baseWal.sendTransaction({ to: state.hub, value: parseEther("0.003") });
    await basePub.waitForTransactionReceipt({ hash });
    state.txs.fund_hub = hash; console.log("fund_hub", hash); save();
  }

  // 3. Fleet RSCs on Lasna
  const fleetDefs = [
    ["guardianMirror", "GuardianMirrorReactive"],
    ["activityDetector", "ActivityDetectorReactive"],
    ["priceWatcher", "PriceWatcherReactive"],
    ["heartbeatAggregator", "HeartbeatAggregatorReactive"],
  ];
  for (const [key, name] of fleetDefs) {
    if (!state[key]) state[key] = await deploy(lasnaPub, lasnaWal, name, [84532n, state.hub], parseEther("0.15"));
    save();
  }
  // authorize fleet senders on hub
  const hubAbi = artifact("AlertHub").abi;
  for (const [key] of fleetDefs) {
    const label = `hub_setSender_${key}`;
    if (!state.txs[label]) await send(basePub, baseWal, label, { address: state.hub, abi: hubAbi, functionName: "setSender", args: [state[key], true] });
  }

  // 4. Vaults via factory
  const factoryAbi = artifact("VaultFactory").abi;
  const vaultAbi = artifact("AfterSignalVaultV2").abi;
  async function createVault(label, params, value) {
    if (state[label]) return state[label];
    const r = await send(basePub, baseWal, `create_${label}`, {
      address: state.factory, abi: factoryAbi, functionName: "createVault", args: [params], value,
    });
    // VaultCreated event: topic1 = owner? decode from logs of factory
    const { decodeEventLog } = await import("../sdk/node_modules/viem/_esm/index.js");
    for (const log of r.logs) {
      try {
        const d = decodeEventLog({ abi: factoryAbi, data: log.data, topics: log.topics });
        if (d.eventName === "VaultCreated") { state[label] = d.args.vault; }
      } catch {}
    }
    if (!state[label]) throw new Error("vault address not found " + label);
    console.log(label, state[label]);
    save();
    return state[label];
  }
  const ben3 = [
    { account: keys.beneficiary1.address, bps: 6000n },
    { account: keys.beneficiary2.address, bps: 3000n },
    { account: keys.beneficiary3.address, bps: 1000n },
  ];
  const salt = (s) => ("0x" + Buffer.from(s.padEnd(32, "\0")).toString("hex"));
  // release demo vault: 300s inactivity, 120s grace
  await createVault("releaseVault", {
    beneficiaries: ben3,
    guardians: [keys.guardian1.address, keys.guardian2.address, state.emitter],
    guardianThreshold: 2n, inactivityPeriod: 300n, gracePeriod: 120n, configTimelock: 60n,
    salt: salt("aftersignal-v2-release"),
  }, parseEther("0.002"));
  // veto demo vault: 120s inactivity, 900s grace (veto window)
  await createVault("vetoVault", {
    beneficiaries: ben3,
    guardians: [keys.guardian1.address, keys.guardian2.address, state.emitter],
    guardianThreshold: 2n, inactivityPeriod: 120n, gracePeriod: 900n, configTimelock: 60n,
    salt: salt("aftersignal-v2-veto"),
  }, parseEther("0.002"));
  // 10 load vaults: long inactivity
  state.loadVaults = state.loadVaults || [];
  for (let i = state.loadVaults.length; i < 10; i++) {
    const label = `loadVault${i}`;
    const addr = await createVault(label, {
      beneficiaries: [{ account: keys.beneficiary1.address, bps: 10000n }],
      guardians: [state.emitter, keys.guardian1.address],
      guardianThreshold: 2n, inactivityPeriod: 86400n, gracePeriod: 3600n, configTimelock: 60n,
      salt: salt(`aftersignal-v2-load-${i}`),
    }, parseEther("0.0001"));
    state.loadVaults.push(addr); save();
  }

  // novelty modules for release vault
  if (!state.proofOfLife) state.proofOfLife = await deploy(basePub, baseWal, "ProofOfLife", [state.releaseVault]);
  if (!state.encryptedWill) state.encryptedWill = await deploy(basePub, baseWal, "EncryptedWill", [state.releaseVault]);
  save();

  // 5. Fund release/veto vaults: ETH deposit + tokenized stock deposit
  const stockAbi = artifact("MockStock").abi;
  if (!state.txs.mint_stock) await send(basePub, baseWal, "mint_stock", { address: state.mockStock, abi: stockAbi, functionName: "mint", args: [deployer.address, parseEther("100")] });
  for (const [label, ethAmt, tokAmt] of [["releaseVault", "0.0008", "10"], ["vetoVault", "0.0004", "5"]]) {
    if (!state.txs[`deposit_${label}`]) await send(basePub, baseWal, `deposit_${label}`, { address: state[label], abi: vaultAbi, functionName: "deposit", args: [], value: parseEther(ethAmt) });
    if (!state.txs[`approve_${label}`]) await send(basePub, baseWal, `approve_${label}`, { address: state.mockStock, abi: stockAbi, functionName: "approve", args: [state[label], parseEther(tokAmt)] });
    if (!state.txs[`depositToken_${label}`]) await send(basePub, baseWal, `depositToken_${label}`, { address: state[label], abi: vaultAbi, functionName: "depositToken", args: [state.mockStock, parseEther(tokAmt)] });
  }
  // heartbeat release vault once (liveness proof), then silence
  if (!state.txs.heartbeat_releaseVault) await send(basePub, baseWal, "heartbeat_releaseVault", { address: state.releaseVault, abi: vaultAbi, functionName: "heartbeat", args: [] });
  state.releaseHeartbeatAt = Math.floor(Date.now() / 1000);
  // read deadlines
  for (const label of ["releaseVault", "vetoVault"]) {
    const dl = await basePub.readContract({ address: state[label], abi: vaultAbi, functionName: "deadline" });
    const ge = await basePub.readContract({ address: state[label], abi: vaultAbi, functionName: "graceEnd" });
    state[`${label}Deadline`] = Number(dl); state[`${label}GraceEnd`] = Number(ge);
    console.log(label, "deadline", Number(dl), "graceEnd", Number(ge), "now", Math.floor(Date.now() / 1000));
  }
  save();

  // 6. Hooks + authorized senders on Base
  for (let i = 0; i < state.loadVaults.length; i++) {
    const label = `setHook_load${i}`;
    if (!state.txs[label]) await send(basePub, baseWal, label, { address: state.loadVaults[i], abi: vaultAbi, functionName: "setHook", args: [state.emitter, true] });
  }
  if (!state.txs.setHook_release_proofOfLife) await send(basePub, baseWal, "setHook_release_proofOfLife", { address: state.releaseVault, abi: vaultAbi, functionName: "setHook", args: [state.proofOfLife, true] });
  // activity detector authorized on loadVault0
  if (!state.txs.authSender_load0_activity) await send(basePub, baseWal, "authSender_load0_activity", { address: state.loadVaults[0], abi: vaultAbi, functionName: "setAuthorizedReactiveSender", args: [state.activityDetector, true] });

  // fund guardians for veto txs
  for (const g of ["guardian1", "guardian2"]) {
    const label = `fund_${g}`;
    if (!state.txs[label]) {
      const hash = await baseWal.sendTransaction({ to: keys[g].address, value: parseEther("0.0002") });
      await basePub.waitForTransactionReceipt({ hash });
      state.txs[label] = hash; console.log(label, hash); save();
    }
  }

  // 7. Lasna watches
  const rscAbi = artifact("InheritanceReactiveV2").abi;
  for (const label of ["releaseVault", "vetoVault"]) {
    const l = `watch_primary_${label}`;
    if (!state.txs[l]) await send(lasnaPub, lasnaWal, l, { address: state.rsc, abi: rscAbi, functionName: "watchVault", args: [state[label], BigInt(state[`${label}Deadline`]), BigInt(state[`${label}GraceEnd`])] });
  }
  const gmAbi = artifact("GuardianMirrorReactive").abi;
  const haAbi = artifact("HeartbeatAggregatorReactive").abi;
  const allVaults = [state.releaseVault, state.vetoVault, ...state.loadVaults];
  for (let i = 0; i < allVaults.length; i++) {
    if (!state.txs[`watch_gm_${i}`]) await send(lasnaPub, lasnaWal, `watch_gm_${i}`, { address: state.guardianMirror, abi: gmAbi, functionName: "watchVault", args: [allVaults[i]] });
    if (!state.txs[`watch_ha_${i}`]) await send(lasnaPub, lasnaWal, `watch_ha_${i}`, { address: state.heartbeatAggregator, abi: haAbi, functionName: "watchVault", args: [allVaults[i], deployer.address] });
  }
  const pwAbi = artifact("PriceWatcherReactive").abi;
  for (let i = 0; i < state.feeds.length; i++) {
    if (!state.txs[`watch_feed_${i}`]) await send(lasnaPub, lasnaWal, `watch_feed_${i}`, { address: state.priceWatcher, abi: pwAbi, functionName: "watchFeed", args: [state.feeds[i], state.releaseVault, 130n * 10n ** 8n, 500n] });
  }
  const adAbi = artifact("ActivityDetectorReactive").abi;
  if (!state.txs.watch_activity_emitter) await send(lasnaPub, lasnaWal, "watch_activity_emitter", { address: state.activityDetector, abi: adAbi, functionName: "watchSource", args: [84532n, state.emitter, state.loadVaults[0]] });

  await balances();
  console.log("STATE", JSON.stringify(state, null, 2));
}

async function phaseStatus() {
  await balances();
  const vaultAbi = artifact("AfterSignalVaultV2").abi;
  for (const label of ["releaseVault", "vetoVault"]) {
    if (!state[label]) continue;
    const [released, dl, ge, inh, cb] = await Promise.all([
      basePub.readContract({ address: state[label], abi: vaultAbi, functionName: "released" }),
      basePub.readContract({ address: state[label], abi: vaultAbi, functionName: "deadline" }),
      basePub.readContract({ address: state[label], abi: vaultAbi, functionName: "graceEnd" }),
      basePub.readContract({ address: state[label], abi: vaultAbi, functionName: "inheritanceBalance" }),
      basePub.readContract({ address: state[label], abi: vaultAbi, functionName: "reactiveCallbacksReceived" }),
    ]);
    console.log(label, state[label], "released", released, "deadline", Number(dl), "graceEnd", Number(ge), "now", Math.floor(Date.now() / 1000), "inheritanceWei", inh.toString(), "callbacks", cb.toString());
  }
  const counters = [["rsc", "InheritanceReactiveV2"], ["guardianMirror", "GuardianMirrorReactive"], ["activityDetector", "ActivityDetectorReactive"], ["priceWatcher", "PriceWatcherReactive"], ["heartbeatAggregator", "HeartbeatAggregatorReactive"]];
  let totR = 0n, totC = 0n;
  for (const [key, name] of counters) {
    if (!state[key]) continue;
    const abi = artifact(name).abi;
    const [r, c, bal] = await Promise.all([
      lasnaPub.readContract({ address: state[key], abi, functionName: "reactions" }),
      lasnaPub.readContract({ address: state[key], abi, functionName: "callbacksRequested" }),
      lasnaPub.getBalance({ address: state[key] }),
    ]);
    totR += r; totC += c;
    console.log(key, state[key], "reactions", r.toString(), "callbacks", c.toString(), "lREACT", formatEther(bal));
  }
  console.log("TOTAL reactions", totR.toString(), "callbacksRequested", totC.toString());
  if (state.hub) {
    const hubAbi = artifact("AlertHub").abi;
    console.log("hub totalAlerts", (await basePub.readContract({ address: state.hub, abi: hubAbi, functionName: "totalAlerts" })).toString(),
      "hub ETH", formatEther(await basePub.getBalance({ address: state.hub })));
  }
  if (state.emitter) {
    const eAbi = artifact("ActivityEmitter").abi;
    console.log("emitter batches", (await basePub.readContract({ address: state.emitter, abi: eAbi, functionName: "totalBatches" })).toString(),
      "events", (await basePub.readContract({ address: state.emitter, abi: eAbi, functionName: "totalEventsEmitted" })).toString());
  }
}

async function phaseVeto() {
  const keys = demoKeys();
  const vaultAbi = artifact("AfterSignalVaultV2").abi;
  for (const g of ["guardian1", "guardian2"]) {
    const acct = privateKeyToAccount(keys[g].private_key);
    const wal = createWalletClient({ account: acct, transport: http(BASE_RPC) });
    const hash = await wal.writeContract({ address: state.vetoVault, abi: vaultAbi, functionName: "guardianVeto", args: [] });
    const r = await basePub.waitForTransactionReceipt({ hash });
    console.log(`veto_${g}`, hash, r.status);
    state.txs[`veto_${g}`] = hash; save();
  }
}

async function phaseClaims() {
  const keys = demoKeys();
  const vaultAbi = artifact("AfterSignalVaultV2").abi;
  const stockAbi = artifact("MockStock").abi;
  for (const b of ["beneficiary1", "beneficiary2", "beneficiary3"]) {
    const addr = keys[b].address;
    const claimable = await basePub.readContract({ address: state.releaseVault, abi: vaultAbi, functionName: "claimableEth", args: [addr] });
    const tok = await basePub.readContract({ address: state.releaseVault, abi: vaultAbi, functionName: "claimableToken", args: [addr, state.mockStock] });
    console.log(b, addr, "claimableETH", formatEther(claimable), "claimableStock", formatEther(tok),
      "balETH", formatEther(await basePub.getBalance({ address: addr })),
      "balStock", formatEther(await basePub.readContract({ address: state.mockStock, abi: stockAbi, functionName: "balanceOf", args: [addr] })));
    if (claimable > 0n || tok > 0n) {
      // push ETH claim (no gas needed by beneficiary), token claim needs beneficiary gas: fund tiny
      if (claimable > 0n && !state.txs[`push_${b}`]) {
        await send(basePub, baseWal, `push_${b}`, { address: state.releaseVault, abi: vaultAbi, functionName: "pushTo", args: [addr] });
      }
      if (tok > 0n && !state.txs[`claimToken_${b}`]) {
        if ((await basePub.getBalance({ address: addr })) < parseEther("0.00005")) {
          const fh = await baseWal.sendTransaction({ to: addr, value: parseEther("0.00001") });
          await basePub.waitForTransactionReceipt({ hash: fh });
        }
        const wal = createWalletClient({ account: privateKeyToAccount(keys[b].private_key), transport: http(BASE_RPC) });
        const hash = await wal.writeContract({ address: state.releaseVault, abi: vaultAbi, functionName: "claimToken", args: [state.mockStock] });
        await basePub.waitForTransactionReceipt({ hash });
        state.txs[`claimToken_${b}`] = hash; console.log(`claimToken_${b}`, hash); save();
      }
    }
  }
}

const phase = process.argv[2] || "status";
if (phase === "deploy") await phaseDeploy();
else if (phase === "veto") await phaseVeto();
else if (phase === "claims") await phaseClaims();
else await phaseStatus();
