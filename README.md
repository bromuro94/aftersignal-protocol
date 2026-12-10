# AfterSignal v2 — Inheritance that triggers itself

**A dead man's switch for ETH and tokenized stocks, automated by Reactive Smart Contracts.**
Deposit, name your heirs and their shares, keep proving you're alive — and if you go silent
past your deadline *and* a grace period, the vault releases itself. No executor, no keeper
bot you have to trust, no family member who needs your seed phrase.

> ⚠️ **Testnet demo. Not audited. Do not use with real value.** AfterSignal v2 runs on
> Base Sepolia / Arbitrum Sepolia (vaults) and Reactive Lasna (automation). Nothing here
> is financial or legal advice, and no hackathon outcome is guaranteed.

## The problem

Crypto inheritance is broken in both directions:

- **Self-custody:** if the owner dies or is incapacitated, assets are usually lost forever.
  An estimated multi-billion-dollar pool of crypto is stranded in wallets nobody can open.
- **Sharing keys:** giving family a seed phrase today means giving them full, immediate,
  irrevocable access — and a single point of compromise.
- **Tokenized stocks make it worse:** holdings like tokenized NVDA/AAPL are exactly the
  long-term, "hold for decades" assets people want to pass on, yet there is no native
  succession mechanism for them on-chain.
- **Existing dead man's switches** typically rely on a centralized server or a keeper bot
  someone must run and fund forever. If the operator disappears, so does the trigger.

AfterSignal replaces the trusted operator with a **Reactive Smart Contract (RSC)** that
watches the vault's events and the clock, and fires the release callback itself.

## How it works

1. **Create your vault** through `VaultFactory` (CREATE2, one deterministic vault per user,
   registered on-chain). Configure:
   - up to **10 beneficiaries** with percentage splits in basis points (must sum to 10,000),
   - an **inactivity interval** (e.g. 90 days) and a **grace period** (e.g. 14 days),
   - up to **10 guardians** with an **M-of-N threshold**,
   - optionally, a **KYC-claim hash commitment** per beneficiary (see below).
2. **Deposit** ETH and ERC-20 tokenized stocks (demo: `MockStock`, `MockUSDC`).
3. **Stay alive on-chain.** Any of these resets the deadline:
   - an explicit `heartbeat()`,
   - activity through an **owner-authorized hook contract** (e.g. your trading/DEX activity
     can double as a liveness signal),
   - a **guardian quorum** attesting the owner is alive (M-of-N).
4. **Silence → grace.** If the deadline passes, the vault enters the grace period — nothing
   is released yet. During grace, an owner heartbeat/cancel, or an **M-of-N guardian veto**,
   cancels the release and restarts the clock.
5. **Release.** If grace expires with no sign of life, the RSC on Reactive Lasna requests a
   callback and the vault releases: each beneficiary's share of ETH and every token becomes
   claimable (**pull payment**), with a **permissionless push fallback** so anyone can push
   funds to a beneficiary who never claims.
6. **Claims.** Beneficiaries claim their own shares; if a KYC commitment was set, the claim
   must present the matching preimage (MiCA-style identity binding without storing personal
   data on-chain).

At all times the owner can partially withdraw, pause the vault (blocks deposits and the
release trigger — **never blocks claims**), and change configuration through a
**timelock**, so a compromised key cannot instantly rewrite the heir list.

### Inactivity tiers

The vault exposes a human-readable status so UIs, guardians and heirs always know where
things stand:

| Tier | Meaning |
|---|---|
| `Safe` | Deadline far away; owner recently active |
| `Watch` | Deadline approaching |
| `Warning` | Deadline imminent — heartbeat soon |
| `Grace` | Deadline passed; grace period running, release cancellable |
| `Releasable` | Grace expired; release can execute / has executed |

## Architecture

```mermaid
flowchart LR
    subgraph Base["Base Sepolia / Arbitrum Sepolia"]
        F[VaultFactory<br/>CREATE2 + registry + protocol fee]
        V[AfterSignalVaultV2<br/>splits · guardians · grace · claims]
        O[PriceOracle adapter<br/>Chainlink AggregatorV3 + mock]
        T[MockStock / MockUSDC<br/>tokenized stocks]
        F -->|deploys| V
        V --- T
        V -.->|valuation / premium checks| O
    end
    subgraph Lasna["Reactive Lasna"]
        R[InheritanceReactiveV2 RSC<br/>event subscriptions + Cron100]
    end
    Owner -->|heartbeat / deposit / config| V
    Guardians -->|attest alive / veto| V
    V -->|events: heartbeat, deadline, veto| R
    R -->|callback: release after grace| V
    Beneficiaries -->|pull claim| V
    Anyone -->|push fallback| V
    SDK[TypeScript SDK · viem] --> V
    IDX[indexer-lite · event poller → JSON] --> V
    UI[Frontend] --> SDK
```

```
 Owner ──heartbeat/deposit──▶ ┌──────────────────────────────┐
 Guardians ─attest/veto─────▶ │  AfterSignalVaultV2          │◀── claim ── Beneficiaries
                              │  Base Sepolia / Arb Sepolia  │◀── push ─── Anyone
 VaultFactory ─CREATE2──────▶ │  splits·grace·timelock·pause │
 PriceOracle ──valuation────▶ └──────┬───────────────▲───────┘
                                     │ events        │ callback release
                                     ▼               │
                              ┌──────────────────────────────┐
                              │ InheritanceReactiveV2 (RSC)  │
                              │ Reactive Lasna · Cron100     │
                              └──────────────────────────────┘
        SDK (viem) · indexer-lite (JSON) · frontend sit on top of the vault ABI
```

The RSC subscribes to vault events and a periodic Cron100 tick, mirrors the vault's
`deadline + graceEnd`, requests the release callback only after grace expiry, and cancels
its pending action on heartbeat or guardian veto. The vault independently re-checks every
condition on-chain, so a stale or malicious callback cannot release early
(see [docs/SECURITY.md](docs/SECURITY.md)).

## Contracts & components

| Component | Where | Purpose |
|---|---|---|
| `VaultFactory` | Base Sepolia, Arbitrum Sepolia | CREATE2 per-user vault deployment, on-chain registry, protocol fee collection |
| `AfterSignalVaultV2` | Base Sepolia, Arbitrum Sepolia | Splits, guardians, grace, heartbeat/hooks, timelocked config, pause, pull claims + push fallback, KYC-claim commitments, fee balance separated from inheritance |
| `InheritanceReactiveV2` | Reactive Lasna | RSC: event + Cron100 subscriptions, deadline/grace mirroring, release callback, cancel on heartbeat/veto |
| `PriceOracle` adapter | Base/Arb Sepolia | Chainlink `AggregatorV3Interface` adapter (+ mock feed) for portfolio valuation and tokenized-stock premium checks |
| `MockStock`, `MockUSDC` | Testnets | Demo ERC-20 tokenized stock / stablecoin |
| TypeScript SDK | `sdk/` (viem) | Typed client for factory, vault, claims, status tiers |
| indexer-lite | `indexer/` (Node) | Polls vault/factory events → JSON for dashboards and alerts |
| Frontend | `frontend/` | Static UI: create vault, heartbeat, status tiers, claim |

### v1 — already proven live (2026-12-10)

v2 is an expansion of a working v1, not a slideware concept:

| Item | Value |
|---|---|
| v1 vault (Base Sepolia) | `0x364D2d46B0B9C7b1e02c70A91dCf944344028C74` |
| v1 RSC (Reactive Lasna) | `0x364D2d46B0B9C7b1e02c70A91dCf944344028C74` |
| Automatic release tx | `0x62499578e6a084ebb10efa351c7324b6cb8a0ce4a3f079e0f7e809e0104ab91b` |
| Released | 0.005 ETH + 10 mSTOCK to the beneficiary after 300s demo inactivity — **zero human transactions** |

The same product idea also exists as a Solana watch layer (CoinGecko premium tracker +
Memo-program heartbeat) and a Gno.land realm (multi-vault, permissionless `Release`) —
see [docs/PORTING.md](docs/PORTING.md).

### v2 — live on Base Sepolia + Reactive Lasna (2026-12-10)

Full addresses, tx hashes and measured load-test numbers: [DEPLOYMENT.md](DEPLOYMENT.md).

| Item | Value |
|---|---|
| VaultFactory (Base Sepolia) | `0x8702a5085bb170853f74d232a61591dc0fff7a46` |
| DeadlineWatcher RSC (Lasna) | `0x5ec81a00e03f5c2770626a98c8ce0ec743616af7` |
| Fleet RSCs (Lasna) | GuardianMirror `0xa222a355b3e34e84457c4db1b39455a7c4c42340` · ActivityDetector `0x3f1d9c24974f263ee7cfdcb077e66297e9391ee5` · PriceWatcher `0xc19e4f09ef42694f76a1f93672b8e594e77b5f78` · HeartbeatAggregator `0xba3bd7602ac2553d60b03209530c8a90b7f1ec92` |
| AlertHub / ActivityEmitter (Base Sepolia) | `0x4c92451c3f9d278bc0bab7e81175227f80f37f2d` / `0x2965b75cce7ae8844afda98156fa1780ebc469f4` |
| Automatic release callback tx | `0x1afc5b718bd031d11ef4d56187934bf23cf8cc9892a51f7bd66f260ebb3b5c4d` — 300s silence + 120s grace, 60/30/10 splits claimed (ETH + mSTOCK) |
| Guardian veto | 2-of-3 veto during grace cancelled a second vault's release live |
| Load test (documented, not organic) | 96 reactive txs, 83 callbacks, 71 hub alerts from 5 origin batches; measured ≈0.013–0.016 lREACT/reaction — thousands-scale run is funding-blocked, see DEPLOYMENT.md |

## Features

- **Multi-beneficiary splits** — up to 10 heirs, bps shares summing to exactly 10,000,
  applied uniformly to ETH and every ERC-20 in the vault.
- **Grace period** — release is never instant at the deadline; owner heartbeat/cancel or
  M-of-N guardian veto during grace aborts it.
- **Guardians (M-of-N, max 10)** — can attest the owner is alive (quorum extends the
  deadline; useful if the owner is travelling or temporarily keyless) or veto during grace.
  Guardians can never move funds.
- **Heartbeat, three ways** — explicit call, owner-authorized activity hooks, guardian quorum.
- **Partial withdrawals** — owner can withdraw part of the ETH/tokens at any time pre-release.
- **Pull claims + permissionless push fallback** — a reverting or absent beneficiary cannot
  block anyone else; anyone can push a share to its rightful owner.
- **KYC-claim hash commitment (MiCA-oriented)** — optional per-beneficiary hash; claiming
  requires the preimage, binding the payout to an off-chain-verified identity without
  putting personal data on-chain.
- **Timelocked config changes** — beneficiary/guardian/interval changes take effect after a
  delay, giving guardians and heirs a window to react to a compromised owner key.
- **Owner pause** — blocks deposits and the release trigger; **never** blocks claims, so
  pause cannot be used to trap an inheritance after release.
- **Price oracle** — Chainlink AggregatorV3 adapter (mock on testnet) for portfolio
  valuation and premium/discount checks on tokenized stocks.
- **Factory + registry** — CREATE2 deterministic vault addresses, discoverable registry,
  protocol fee kept in a balance **separated from inheritance funds**.
- **Reentrancy guard** on all value-moving paths; checks-effects-interactions throughout.
- **SDK + indexer-lite + frontend** — viem TypeScript client, Node event poller emitting
  JSON, static demo UI.
- **Multi-chain deploy scripts** — Base Sepolia, Arbitrum Sepolia, Reactive Lasna, plus an
  anvil full-flow proof that runs the entire lifecycle locally.

## How this maps to judging criteria

| Criterion | Where it shows up |
|---|---|
| Technical depth | Cross-chain reactive automation (RSC + Cron100 + callbacks), CREATE2 factory, M-of-N guardians, timelock, KYC commitments, oracle adapter, reentrancy-safe pull/push claims |
| Completeness | Full lifecycle: create → deposit → heartbeat → grace → veto/attest → release → claim; SDK, indexer, frontend, deploy scripts for 3 networks, anvil end-to-end proof |
| Demo quality | v1 already released live with zero human txs; v2 demo shows splits, grace veto, guardian attest, and claim in ~3 minutes ([demo/VIDEO_SCRIPT.md](demo/VIDEO_SCRIPT.md)) |
| Documentation | This README, [PITCH.md](PITCH.md), [docs/SECURITY.md](docs/SECURITY.md), [docs/PORTING.md](docs/PORTING.md), [JUDGING.md](JUDGING.md), [ROADMAP.md](ROADMAP.md) |
| Usefulness | Real, unsolved problem (stranded crypto, tokenized-stock succession) with a mechanism that removes the trusted operator instead of adding one |

Per-hackathon mapping: [JUDGING.md](JUDGING.md).

## Quickstart

```bash
# Contracts: build + test (Foundry)
forge build
forge test -vvv

# Local full-flow proof on anvil (create → deposit → silence → grace → release → claim)
anvil &   # separate terminal
bash script/anvil-proof.sh

# Frontend (static, no build step)
python3 -m http.server 8000 --directory frontend
# open http://localhost:8000

# Indexer-lite
node indexer/index.mjs  # polls events, writes JSON snapshots
```

### Deploy (testnets)

Copy `.env.example` to `.env` and fill in your own values — **never commit real keys**:

```bash
BASE_SEPOLIA_RPC_URL=        # e.g. https://sepolia.base.org
ARBITRUM_SEPOLIA_RPC_URL=    # e.g. https://sepolia-rollup.arbitrum.io/rpc
REACTIVE_LASNA_RPC_URL=      # Reactive Lasna testnet RPC
PRIVATE_KEY=                 # deployer key (testnet only)
ETHERSCAN_API_KEY=           # optional, for verification
PROTOCOL_FEE_BPS=            # factory protocol fee, basis points
FEE_RECIPIENT=               # protocol fee recipient address
```

```bash
forge script script/DeployV2.s.sol:DeployFactory --rpc-url $BASE_SEPOLIA_RPC_URL --broadcast  # + DeployHubEmitter, CreateDemoVault
forge script script/DeployV2.s.sol:DeployFactory --rpc-url $ARBITRUM_SEPOLIA_RPC_URL --broadcast
forge script script/DeployV2.s.sol:DeployRSC --rpc-url $REACTIVE_LASNA_RPC_URL --broadcast  # + DeployFleet, WatchVault
```

## Security summary

- The vault re-validates deadline, grace, pause and state on every release attempt — the
  RSC is a trigger, not a trusted authority. A stale, duplicated or forged callback cannot
  release early or twice.
- Guardians can only attest/veto; beneficiaries can only claim their own share; the owner
  pause can never block claims; protocol fees are accounted separately from inheritance.
- Timelocked config changes + grace period + guardian veto are three independent chances
  to stop a wrongful release.
- Full threat model, invariants and residual risks: [docs/SECURITY.md](docs/SECURITY.md).
- **Not audited.** Run Slither and a professional audit before any mainnet use.

## Roadmap

See [ROADMAP.md](ROADMAP.md). Short version: audit + formal invariant testing → mainnet
pilot with capped vaults → real tokenized-stock integrations → Solana-native Anchor program
and Gno v2 parity → guardian notifications and legal-wrapper partnerships.

## Honest limitations

- **Testnet only, unaudited.** Mock tokens, mock price feed; no real tokenized stocks yet.
- **Liveness ≠ death.** The switch measures on-chain silence, not legal death. False
  positives (lost key, long coma, prison, travel) are mitigated by grace + guardians, not
  eliminated. This complements a will; it does not replace one.
- **RSC/chain downtime** delays release; the permissionless push/claim path and manual
  trigger remain as fallbacks, but automation is only as live as Reactive + the origin chain.
- **Token quirks:** fee-on-transfer and rebasing ERC-20s are out of scope for v2 accounting.
- **KYC commitment** binds a claim to a secret/identity hash; it is not by itself MiCA
  compliance — that requires a regulated partner and legal review.
- Guardian collusion and owner-key compromise are reduced (M-of-N, timelock, grace), not
  made impossible. See [docs/SECURITY.md](docs/SECURITY.md) for residual risks.

## License

MIT (demo code). Built by Ivan Ghisleni.

## Reactive fleet + load engine

Reactive Network is the core engine, not an add-on: a fleet of five RSCs
(DeadlineWatcher, GuardianMirror, ActivityDetector cross-chain, PriceWatcher,
HeartbeatAggregator) reacts to every vault event and calls back — no keepers,
no bots. See [docs/REACTIVE_FLEET.md](docs/REACTIVE_FLEET.md). The
`ActivityEmitter` load engine turns 1 origin tx into ~33 reactive txs +
23 callbacks for documented testnet load testing
([docs/LOAD_TEST.md](docs/LOAD_TEST.md)) — load-test activity, never claimed
as organic usage. On-chain counters (`reactions`, `callbacksRequested`,
`totalAlerts`, `totalEventsEmitted`) feed the dashboard "Reactive activity"
panel and are verifiable on lasna.reactscan.net.
