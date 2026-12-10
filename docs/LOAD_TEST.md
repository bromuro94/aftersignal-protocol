# Load test / live-activity engine — honest framing

**What this is:** a documented load test that generates real protocol events on
testnet so the Reactive fleet's throughput, counters and callbacks can be
demonstrated and measured. **What this is not:** organic user activity. Never
present these numbers as users, adoption, or mainnet usage.

## How 1 origin tx becomes dozens of reactive txs

`ActivityEmitter.megaBatch(vaults[10], feeds[3], answers)` on Base Sepolia:

| Origin event | Count | RSC reactions on Lasna | Callbacks |
|---|---|---|---|
| Vault `Heartbeat` | 10 | DeadlineWatcher + HeartbeatAggregator = 20 | Aggregator → AlertHub ×10 |
| Vault `GuardianAttested` | 10 | GuardianMirror = 10 | Mirror → AlertHub ×10 |
| Feed `AnswerUpdated` | 3 | PriceWatcher = 3 | Price alert → AlertHub ×3 (beyond band) |
| **Total per origin tx** | **23 events** | **33 reactive txs** | **23 callbacks** |

100 mega-batches ≈ **3,300 reactive txs + 2,300 callbacks** on Lasna.
1,000 mega-batches ≈ 33,000 reactive txs.

Setup per demo vault: `vault.setHook(emitter, true)` and emitter listed as a
guardian (1-of-N or part of quorum). Fleet RSCs must watch the vaults/feeds
(`watchVault` / `watchFeed` / `watchSource`).

## Cost estimate (measured, Foundry)

- `batchHeartbeat(10 vaults)`: 318,213 gas ≈ **31.8k gas / vault heartbeat**
- `megaBatch(10 vaults, 3 feeds)`: ~1.45M gas (first-run, cold storage;
  steady-state lower) for 33 reactive txs ≈ **~44k origin gas / reactive tx**
- Per 1,000 reactive txs: ~44M origin gas.
  - Base Sepolia at 0.001 gwei → ~0.000044 ETH
  - at 0.01 gwei → ~0.00044 ETH
  - at 0.1 gwei → ~0.0044 ETH
  - at 1 gwei → ~0.044 ETH
- Deployer holds ~0.02 ETH Base Sepolia: enough for thousands of reactive
  txs at typical testnet gas prices, but top up via faucet before a big run
  (also needed: lREACT on Lasna to fund RSC reaction/callback debt, and
  callback-fee ETH in AlertHub/vaults on the destination chain).
- Lasna side: reactive txs + callbacks are paid from RSC balances in lREACT
  (testnet, faucet: send Sepolia ETH to the Reactive faucet, 1 ETH → 100
  lREACT). Budget ~1 lREACT per RSC per demo run and monitor `debt`.

Run `DRY_RUN=1 node script/load-test.mjs` for a live gas estimate.

## Run it

```bash
EMITTER=0x... VAULTS=0x..,0x.. FEEDS=0x.. \
PRIVATE_KEY=<testnet deployer> BATCHES=100 INTERVAL_MS=2000 \
node script/load-test.mjs
```

Resumable via `script/.load-state.json`; logs every origin tx hash + counts.
Rate control via `INTERVAL_MS` (respect RPC limits; 1 batch / 2s is gentle).

## Verify counts

- Origin: emitter `totalBatches()` / `totalEventsEmitted()`; AlertHub
  `totalAlerts()` / `alertsByKind(kind)` on Base Sepolia explorer.
- Reactive: each RSC exposes `reactions()` and `callbacksRequested()`;
  cross-check on https://lasna.reactscan.net — open each RSC contract page,
  reactive transactions and resulting callbacks are listed per contract.
- Vault: `reactiveCallbacksReceived()` for activity-detector heartbeats.
- Dashboard "Reactive activity" panel reads these counters (demo mode shows
  labeled simulated numbers until addresses are configured).

## Mainnet — design only, explicit decision required

Thousands of mainnet reactive txs cost real REACT (reaction + callback fees)
plus Base/Arbitrum One gas. No mainnet load test runs without Ivan's explicit
funding decision and a budget cap. For hackathons, Lasna testnet activity +
the v1 mainnet-style proof-of-loop is the honest, sufficient evidence.
