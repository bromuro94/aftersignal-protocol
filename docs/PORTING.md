# AfterSignal v2 — Porting guide (Gno.land & Solana)

AfterSignal exists in three ecosystems. The EVM + Reactive version (this repo) is the
reference implementation. This document maps every v2 feature onto the two existing ports
and estimates the work to bring them to parity.

- **Gno realm** — `~/workspace/aftersignal-gno/r/aftersignal/vault.gno`: a working
  multi-vault realm. Each owner has one vault (native `ugnot` ledger balance pooled in the
  realm account), a single beneficiary, a heartbeat interval; `Deposit` counts as a
  heartbeat, and after `lastHeartbeat + interval` anyone may call the permissionless
  `Release(owner)`. There is no automation layer on Gno, so the trigger is an explicit
  call instead of an RSC callback. Includes `vault_test.gno`.
- **Solana watch layer** — `~/workspace/aftersignal-solana/`: "AfterSignal Watch", a static
  web app tracking tokenized stocks on Solana (Backed xStocks) with live CoinGecko data,
  premium/discount vs the underlying share, threshold alerts, Phantom connect, and
  **on-chain heartbeat transactions via the Memo program** carrying beneficiary, deadline
  and a SHA-256 config hash. It deliberately does **not** custody funds on Solana; the
  release engine lives in the Base × Reactive vault. A Solana-native vault is the roadmap
  item the heartbeat format was designed for.

## Feature mapping

| v2 feature (EVM reference) | Gno realm today | Gno porting notes | Solana today | Solana porting notes |
|---|---|---|---|---|
| Per-user vault (CREATE2 factory + registry) | ✅ Multi-vault map keyed by owner; realm is the registry | Factory concept collapses into the realm; add vault enumeration/registry views | ❌ Config in localStorage + Memo hash | Anchor: `Vault` PDA seeded by owner pubkey; registry = program accounts scan |
| Multi-beneficiary bps splits (≤10, sum 10,000) | ❌ Single beneficiary | Store `[]Beneficiary{addr, bps}`; validate sum; ledger per heir on release | ❌ Single beneficiary in Memo JSON | `beneficiaries: Vec<Beneficiary>` in PDA (fixed max 10, Anchor space calc) |
| ETH + ERC-20 tokenized stocks | ⚠️ Native `ugnot` only, pooled ledger | GRC20 support via realm token interfaces; per-token ledger balances | ⚠️ Tracks xStocks prices, no custody | SPL token vault ATAs owned by vault PDA; one ATA per mint |
| Inactivity deadline + heartbeat | ✅ `Heartbeat`, deposit-as-heartbeat | Keep; add tier view function | ✅ Memo heartbeat + countdown UI | `heartbeat` instruction updates PDA `last_heartbeat`; keep Memo as audit trail |
| Grace period + cancel | ❌ Release immediately at deadline | Add `graceSeconds`, `graceEnd`; heartbeat during grace cancels | ❌ | `grace_end` in PDA; release ix checks `now > grace_end` |
| Guardians M-of-N: attest alive / veto | ❌ | Guardian set + threshold in vault struct; attestation counting with per-round tracking | ❌ | Guardian pubkeys + threshold in PDA; attest/veto instructions with signer checks; or Squads multisig as guardian authority |
| Activity hooks | ❌ | Cross-realm calls are explicit in Gno; hook = authorized realm/addr list checked in `Heartbeat`-equivalent | ❌ | Hook = authorized program CPI / delegate signer list in PDA |
| Partial withdrawals | ✅ `Withdraw` (owner) | Extend to per-token amounts | ❌ (no custody) | `withdraw` ix, owner signer, PDA/ATA transfers |
| Pull claims + permissionless push | ⚠️ `Release` pushes whole balance to the one beneficiary | Release → per-heir claimable ledger; `Claim` pull + permissionless `Push(heir)` | ❌ | `claim` ix per beneficiary (ATA transfer); `push` permissionless variant |
| Owner pause (never blocks claims) | ❌ | `paused` flag checked in deposit/release paths only | ❌ | `paused` bool in PDA; claim ix ignores it |
| Timelocked config changes | ❌ (immediate `SetBeneficiary`/`SetInterval`) | Pending-config struct + `effectiveAt`; apply/cancel functions | ❌ | Pending config fields + timelock timestamp in PDA |
| KYC-claim hash commitment | ❌ | Store hash per beneficiary; `Claim(preimage)` verifies | ⚠️ SHA-256 config hash in Memo (integrity, not KYC) | `kyc_hash: [u8;32]` per beneficiary; claim ix verifies preimage hash |
| Price oracle / premium checks | ❌ | No Chainlink on Gno; oracle realm or off-chain signed prices | ✅ CoinGecko premium engine in the app (off-chain) | Pyth/Switchboard price accounts for valuation; keep CoinGecko in UI |
| Protocol fee separated from inheritance | ❌ | Separate ledger counter + fee recipient withdrawal | ❌ | Fee lamports/token account separate from vault ATAs |
| Automation trigger | ⚠️ Permissionless `Release` (anyone, after deadline) | Keep permissionless; add keeper incentives/bounty from fee balance | ❌ Memo heartbeat only | No native cron: permissionless `release` ix + keeper network (e.g. Clockwork-style) or incentivized crank |
| Inactivity tiers Safe→Releasable | ❌ (derivable off-chain) | Pure view function over timestamps | ⚠️ Countdown UI states | View via RPC account fetch; tier logic in SDK/UI |
| SDK / indexer | ❌ gnokey CLI | TypeScript client via Gno JS libs; indexer = realm event/render polling | ⚠️ web3.js in app | Anchor TS client + event log indexer (Helius/webhooks or poller) |

## Gno realm: path to v2 parity

The existing realm is a clean base: pooled-coin ledger accounting, owner-keyed vaults,
permissionless release, tests. Gno's model actually simplifies some v2 features (no
reentrancy in the EVM sense, no CREATE2 — the realm *is* the factory+registry), and makes
others explicit (no callbacks, so release stays a permissionless call; a small keeper
bounty from the protocol-fee ledger can incentivize it).

Work items, in dependency order:

1. Beneficiary splits + per-heir claimable ledger, pull `Claim` + push fallback.
2. Grace period + cancel-on-heartbeat; tier view function.
3. Guardians M-of-N (attest/veto) with round-based vote tracking.
4. Pause flag; timelocked config (pending struct + apply/cancel).
5. GRC20 token support alongside `ugnot` (per-token ledgers).
6. KYC-claim hash per beneficiary; protocol fee ledger separation.
7. Tests for each invariant (mirror docs/SECURITY.md), demo script update.

**Effort estimate:** ~3–5 days for items 1–4 + 6 (pure realm logic, existing test
harness); +2–4 days for GRC20 support depending on token-standard maturity on the target
Gno network. No automation layer to build — that's the trade-off vs Reactive.

## Solana: Anchor program design sketch

Today Solana is the *watch* layer (prices, premium, heartbeat anchoring). A native vault
means a new Anchor program; the existing Memo heartbeat format (beneficiary, deadline,
config hash) maps directly onto PDA fields, so the UI survives the upgrade.

```rust
#[account]
pub struct Vault {
    pub owner: Pubkey,
    pub beneficiaries: Vec<Beneficiary>, // max 10: { pubkey, bps: u16, kyc_hash: [u8;32], claimed: bool }
    pub guardians: Vec<Pubkey>,          // max 10
    pub guardian_threshold: u8,          // M-of-N
    pub interval_secs: i64,
    pub grace_secs: i64,
    pub last_heartbeat: i64,
    pub released: bool,
    pub paused: bool,
    pub pending_config: Option<PendingConfig>, // timelock: { hash/fields, effective_at }
    pub bump: u8,
}
// PDAs: ["vault", owner]  ·  token custody: ATAs owned by the vault PDA, one per mint
//       ["fee"] protocol fee account, kept separate from inheritance ATAs
```

Instructions: `create_vault`, `deposit` (SOL/SPL), `heartbeat`, `attest_alive`
(guardian signer, quorum extends deadline), `veto` (guardian quorum during grace),
`withdraw_partial`, `set_config_timelocked` / `apply_config` / `cancel_config`,
`pause`/`unpause`, `release` (permissionless, checks `now > deadline + grace`, freezes
splits), `claim` (beneficiary signer + optional KYC preimage), `push` (permissionless,
pays a beneficiary's share to their ATA).

Design notes:

- **Guardians:** native signer checks in-program (simplest, mirrors EVM M-of-N), or
  delegate to a Squads multisig PDA as a single guardian authority. Native first.
- **Automation:** Solana has no RSC equivalent; `release` is permissionless and can be
  cranked by a keeper network or incentivized with a small bounty from the fee account.
  This is the honest architectural difference vs the Reactive version.
- **Oracle:** Pyth price accounts for xStock valuation/premium on-chain; CoinGecko stays
  in the Watch UI for the richer off-chain view.
- **Hooks:** authorized delegate signers / CPI from allowlisted programs calling
  `heartbeat` on the owner's behalf.
- **Rent/space:** fixed-size beneficiary/guardian arrays to keep account size predictable.

**Effort estimate:** ~1–2 weeks for the Anchor program + tests (splits, guardians, grace,
claims are the bulk), +2–3 days to wire the existing Watch UI to the program (replace
Memo-only heartbeat with program heartbeat, add claim flow), +1–2 days for a keeper/crank
script. Audit and mainnet hardening are separate, larger efforts on every chain.

## What stays the same everywhere

The product invariants don't change per chain: splits sum to 10,000 bps, release never
before deadline + grace, guardians can delay/veto but never accelerate or take funds,
pause never blocks claims, fees never come out of heir shares, and liveness is measured
by silence — with grace and guardians as the human safety net. See docs/SECURITY.md.
