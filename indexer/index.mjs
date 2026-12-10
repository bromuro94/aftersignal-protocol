#!/usr/bin/env node
// AfterSignal v2 indexer-lite: polls vault events via JSON-RPC eth_getLogs
// (zero dependencies, Node >= 18 global fetch), folds them into state.json
// and serves the state over a tiny HTTP server.
//
// Env:
//   RPC_URL          JSON-RPC endpoint   (default https://sepolia.base.org)
//   VAULT_ADDRESSES  comma-separated vault addresses (required to index)
//   FROM_BLOCK       first block to scan (default: latest block at startup;
//                    ignored when resuming from an existing state.json)
//   POLL_MS          poll interval ms    (default 15000)
//   PORT             HTTP port           (default 8787)
//   STATE_FILE       state file path     (default ./state.json next to script)
//
// Endpoints: GET /state -> full state JSON, GET /health -> {ok,...}

import { createServer } from 'node:http';
import { readFileSync, writeFileSync, renameSync, existsSync } from 'node:fs';
import { dirname, join } from 'node:path';
import { fileURLToPath, pathToFileURL } from 'node:url';
import { createState, decodeLog, reduceEvent, EVENT_TOPICS } from './lib.mjs';

export async function rpc(fetchImpl, rpcUrl, method, params) {
  const res = await fetchImpl(rpcUrl, {
    method: 'POST',
    headers: { 'content-type': 'application/json' },
    body: JSON.stringify({ jsonrpc: '2.0', id: 1, method, params }),
  });
  if (!res.ok) throw new Error(`RPC ${method} HTTP ${res.status}`);
  const body = await res.json();
  if (body.error) throw new Error(`RPC ${method} error: ${JSON.stringify(body.error)}`);
  return body.result;
}

/**
 * One poll: fetch logs in [fromBlock, latest] for the vaults and reduce them
 * (sorted by block/logIndex). Returns { state, nextFromBlock, logCount }.
 * nextFromBlock re-scans the last block on the next poll; the reducer dedupes.
 */
export async function pollOnce({ fetchImpl = fetch, rpcUrl, addresses, fromBlock, state }) {
  const latest = Number(BigInt(await rpc(fetchImpl, rpcUrl, 'eth_blockNumber', [])));
  const start = fromBlock ?? latest;
  if (start > latest) return { state, nextFromBlock: start, logCount: 0, latest };
  const logs = await rpc(fetchImpl, rpcUrl, 'eth_getLogs', [{
    address: addresses,
    topics: [EVENT_TOPICS],
    fromBlock: '0x' + start.toString(16),
    toBlock: '0x' + latest.toString(16),
  }]);
  const events = logs
    .map(decodeLog)
    .filter(Boolean)
    .sort((a, b) => (a.blockNumber - b.blockNumber) || (a.logIndex - b.logIndex));
  for (const evt of events) reduceEvent(state, evt);
  state.lastProcessedBlock = Math.max(state.lastProcessedBlock ?? 0, latest);
  state.updatedAt = new Date().toISOString();
  return { state, nextFromBlock: latest, logCount: events.length, latest };
}

export function createHttpServer(getState) {
  return createServer((req, res) => {
    const send = (code, obj) => {
      res.writeHead(code, { 'content-type': 'application/json' });
      res.end(JSON.stringify(obj));
    };
    if (req.method !== 'GET') return send(405, { error: 'method not allowed' });
    if (req.url === '/health') {
      const s = getState();
      return send(200, {
        ok: true,
        vaults: Object.keys(s.vaults).length,
        lastProcessedBlock: s.lastProcessedBlock,
        updatedAt: s.updatedAt,
      });
    }
    if (req.url === '/state') return send(200, getState());
    return send(404, { error: 'not found', endpoints: ['/state', '/health'] });
  });
}

function loadState(stateFile, addresses) {
  if (existsSync(stateFile)) {
    try {
      const parsed = JSON.parse(readFileSync(stateFile, 'utf8'));
      if (parsed && typeof parsed === 'object' && parsed.vaults) {
        for (const a of addresses) {
          parsed.vaults[a.toLowerCase()] ??= createState([a]).vaults[a.toLowerCase()];
        }
        return parsed;
      }
    } catch { /* fall through to fresh state */ }
  }
  return createState(addresses);
}

function saveState(stateFile, state) {
  const tmp = stateFile + '.tmp';
  writeFileSync(tmp, JSON.stringify(state, null, 2));
  renameSync(tmp, stateFile); // atomic replace
}

async function main() {
  const rpcUrl = process.env.RPC_URL || 'https://sepolia.base.org';
  const addresses = (process.env.VAULT_ADDRESSES || '')
    .split(',').map((s) => s.trim()).filter(Boolean);
  const port = Number(process.env.PORT || 8787);
  const pollMs = Number(process.env.POLL_MS || 15000);
  const here = dirname(fileURLToPath(import.meta.url));
  const stateFile = process.env.STATE_FILE || join(here, 'state.json');

  if (addresses.length === 0) {
    console.warn('[indexer] VAULT_ADDRESSES is empty: serving empty state, nothing to poll');
  }
  const state = loadState(stateFile, addresses);
  let fromBlock = state.lastProcessedBlock != null
    ? state.lastProcessedBlock
    : (process.env.FROM_BLOCK ? Number(process.env.FROM_BLOCK) : null);

  const server = createHttpServer(() => state);
  server.listen(port, () => console.log(`[indexer] http://localhost:${port}/state  /health`));
  console.log(`[indexer] rpc=${rpcUrl} vaults=${addresses.join(',') || '(none)'} fromBlock=${fromBlock ?? 'latest'}`);

  const tick = async () => {
    if (addresses.length === 0) return;
    try {
      const r = await pollOnce({ rpcUrl, addresses, fromBlock, state });
      fromBlock = r.nextFromBlock;
      saveState(stateFile, state);
      if (r.logCount > 0) console.log(`[indexer] block ${r.latest}: +${r.logCount} event(s) -> ${stateFile}`);
    } catch (err) {
      console.error('[indexer] poll failed:', err.message);
    }
  };
  await tick();
  setInterval(tick, pollMs);
}

if (process.argv[1] && import.meta.url === pathToFileURL(process.argv[1]).href) {
  main().catch((err) => { console.error(err); process.exit(1); });
}
