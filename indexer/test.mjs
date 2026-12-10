#!/usr/bin/env node
// Mock test for indexer-lite: stubs fetch (JSON-RPC), crafts raw logs and
// asserts keccak vectors, decoding, reducer behaviour, pollOnce and the
// HTTP endpoints. Run: node test.mjs
import assert from 'node:assert/strict';
import { keccak256, decodeLog, createState, reduceLog, EVENT_TOPICS, TOPIC_TO_EVENT } from './lib.mjs';
import { pollOnce, createHttpServer } from './index.mjs';

let passed = 0;
const check = (name, fn) => { fn(); passed++; console.log(`ok - ${name}`); };
const acheck = async (name, fn) => { await fn(); passed++; console.log(`ok - ${name}`); };

// ---- keccak256 known vectors ----
check('keccak256("") vector', () =>
  assert.equal(keccak256(''), '0xc5d2460186f7233c927e7db2dcc703c0e500b653ca82273b7bfad8045d85a470'));
check('keccak256 Transfer topic vector', () =>
  assert.equal(
    keccak256('Transfer(address,address,uint256)'),
    '0xddf252ad1be2c89b69c2b068fc378daa952ba7f163c4a11628f55a4df523b3ef'));
check('all 9 vault event topics are distinct', () =>
  assert.equal(new Set(EVENT_TOPICS).size, 9));

// ---- raw log crafting helpers ----
const VAULT = '0x1111111111111111111111111111111111111111';
const OWNER = '0x2222222222222222222222222222222222222222';
const BEN = '0x3333333333333333333333333333333333333333';
const GUARDIAN = '0x4444444444444444444444444444444444444444';
const topicFor = (name) =>
  Object.entries(TOPIC_TO_EVENT).find(([, n]) => n === name)[0];
const word = (v) => BigInt(v).toString(16).padStart(64, '0');
const addrTopic = (a) => '0x' + a.slice(2).padStart(64, '0');
let txCounter = 0;
const mkLog = (name, { indexed = null, words = [], block = 100, logIndex = 0 } = {}) => ({
  address: VAULT,
  topics: indexed ? [topicFor(name), addrTopic(indexed)] : [topicFor(name)],
  data: '0x' + words.map(word).join(''),
  blockNumber: '0x' + block.toString(16),
  transactionHash: '0x' + (++txCounter).toString(16).padStart(64, '0'),
  logIndex: '0x' + logIndex.toString(16),
});

// Heartbeat at t=1000, deadline 2000, graceEnd 2500
const heartbeat = mkLog('Heartbeat', { indexed: OWNER, words: [1000, 2000, 2500], block: 100 });
const deposit = mkLog('Deposited', { words: [500000000000000000n, 1100, 2100, 2600], block: 101 });
const attest = mkLog('GuardianAttested', { indexed: GUARDIAN, words: [1, 2], block: 102 });
const veto = mkLog('GuardianVetoed', { indexed: GUARDIAN, words: [1, 2], block: 103 });
const cancel = mkLog('ReleaseCancelled', { indexed: OWNER, words: [2200, 3200, 3700], block: 104 });
const released = mkLog('Released', { words: [500000000000000000n, 4000], block: 105 });
const claimed = mkLog('Claimed', { indexed: BEN, words: [300000000000000000n], block: 106 });
const unknown = { ...heartbeat, topics: ['0x' + 'ab'.repeat(32)], transactionHash: '0x' + 'ff'.repeat(32) };

check('decodeLog Heartbeat', () => {
  const e = decodeLog(heartbeat);
  assert.equal(e.event, 'Heartbeat');
  assert.equal(e.args.actor, OWNER);
  assert.equal(e.args.timestamp, 1000);
  assert.equal(e.args.deadline, 2000);
  assert.equal(e.args.graceEnd, 2500);
  assert.equal(e.blockNumber, 100);
});
check('decodeLog unknown topic -> null', () => assert.equal(decodeLog(unknown), null));

check('reducer folds full lifecycle', () => {
  const state = createState([VAULT]);
  for (const log of [heartbeat, deposit, attest, veto, cancel, released, claimed, unknown]) {
    reduceLog(state, log);
  }
  const v = state.vaults[VAULT];
  assert.equal(v.lastHeartbeat, 2200); // ReleaseCancelled resets the clock
  assert.equal(v.deadline, 3200);
  assert.equal(v.graceEnd, 3700);
  assert.equal(v.totalDepositedWei, '500000000000000000');
  assert.equal(v.guardianAttestations, 1);
  assert.equal(v.guardianVetoes, 1);
  assert.equal(v.releaseCancellations, 1);
  assert.equal(v.released, true);
  assert.equal(v.releasedAt, 4000);
  assert.equal(v.totalEthReleased, '500000000000000000');
  assert.equal(v.claims[BEN], '300000000000000000');
  assert.equal(v.feed.length, 7); // unknown topic ignored
  assert.equal(state.lastProcessedBlock, 106);
  JSON.stringify(state); // must be JSON-serializable (no BigInts)
});

check('reducer dedupes re-polled logs', () => {
  const state = createState([VAULT]);
  reduceLog(state, deposit);
  reduceLog(state, deposit); // same txHash + logIndex
  assert.equal(state.vaults[VAULT].totalDepositedWei, '500000000000000000');
  assert.equal(state.vaults[VAULT].feed.length, 1);
});

// ---- pollOnce with stubbed fetch ----
await acheck('pollOnce via stubbed JSON-RPC fetch', async () => {
  const calls = [];
  const stubFetch = async (url, opts) => {
    const body = JSON.parse(opts.body);
    calls.push(body);
    const result =
      body.method === 'eth_blockNumber' ? '0x6a' // 106
      : body.method === 'eth_getLogs' ? [claimed, heartbeat, deposit] // unsorted on purpose
      : (() => { throw new Error('unexpected ' + body.method); })();
    return { ok: true, status: 200, json: async () => ({ jsonrpc: '2.0', id: body.id, result }) };
  };
  const state = createState([VAULT]);
  const r = await pollOnce({
    fetchImpl: stubFetch, rpcUrl: 'http://stub.invalid',
    addresses: [VAULT], fromBlock: 100, state,
  });
  assert.equal(r.latest, 106);
  assert.equal(r.nextFromBlock, 106);
  assert.equal(r.logCount, 3);
  const v = state.vaults[VAULT];
  assert.deepEqual(v.feed.map((f) => f.event), ['Heartbeat', 'Deposited', 'Claimed']); // sorted
  assert.equal(v.deadline, 2100);
  assert.equal(v.claims[BEN], '300000000000000000');
  const getLogs = calls.find((c) => c.method === 'eth_getLogs');
  assert.equal(getLogs.params[0].fromBlock, '0x64');
  assert.equal(getLogs.params[0].toBlock, '0x6a');
  assert.equal(getLogs.params[0].topics[0].length, 9);
});

// ---- HTTP server ----
await acheck('HTTP /health, /state, 404', async () => {
  const state = createState([VAULT]);
  reduceLog(state, heartbeat);
  const server = createHttpServer(() => state);
  await new Promise((res) => server.listen(0, '127.0.0.1', res));
  try {
    const base = `http://127.0.0.1:${server.address().port}`;
    const health = await (await fetch(base + '/health')).json();
    assert.equal(health.ok, true);
    assert.equal(health.vaults, 1);
    assert.equal(health.lastProcessedBlock, 100);
    const served = await (await fetch(base + '/state')).json();
    assert.equal(served.vaults[VAULT].deadline, 2000);
    assert.equal((await fetch(base + '/nope')).status, 404);
  } finally {
    server.close();
  }
});

console.log(`\nAll ${passed} checks passed.`);
