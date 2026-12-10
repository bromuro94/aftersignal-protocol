# AfterSignal — Pitch

## Hook

**If you died tonight, who could open your wallet?** For most crypto holders the honest
answer is "nobody" — and the assets die with them. AfterSignal is the inheritance layer
that fixes this: a vault that watches for your heartbeat, and if you go silent, releases
your ETH and tokenized stocks to your heirs by itself. No seed phrase shared, no executor
trusted, no server that has to stay alive for thirty years.

## The problem

- Billions of dollars in crypto are already stranded in wallets whose owners died, lost
  keys, or never told anyone. Self-custody has no succession plan.
- The usual workaround — share the seed phrase with family — hands over full, immediate,
  irrevocable control today to solve a problem that may occur in decades.
- Tokenized stocks (tokenized NVDA, AAPL, …) are buy-and-hold-for-decades assets, yet
  they have **no native inheritance mechanism** on-chain.
- Existing dead man's switches depend on centralized servers or keeper bots: a trusted
  operator who must exist, stay funded, and stay honest indefinitely. That is exactly the
  dependency crypto was built to remove.

## The solution

AfterSignal v2 is a full inheritance protocol:

- **Per-user vaults** from a CREATE2 `VaultFactory` with an on-chain registry and a
  protocol fee accounted separately from inheritance funds.
- **Up to 10 beneficiaries** with basis-point splits over ETH + ERC-20 tokenized stocks.
- **Three heartbeat channels:** explicit heartbeat, owner-authorized activity hooks (your
  normal on-chain activity proves you're alive), and M-of-N **guardian** attestation.
- **Grace period + guardian veto:** passing the deadline releases nothing immediately.
  Owner or guardian quorum can cancel during grace — three independent chances to stop a
  wrongful release, together with **timelocked config changes**.
- **Pull claims + permissionless push fallback:** heirs claim their shares; anyone can
  push a share to an heir who never shows up. One reverting receiver blocks nobody.
- **KYC-claim hash commitments** (MiCA-oriented): payouts can be bound to an
  off-chain-verified identity without storing personal data on-chain.
- **Price oracle adapter** (Chainlink AggregatorV3) for portfolio valuation and
  tokenized-stock premium checks, a **TypeScript SDK (viem)**, an **indexer-lite**, and a
  frontend — the whole stack, deployable to Base Sepolia, Arbitrum Sepolia and Reactive
  Lasna, with an anvil full-flow proof.

## Why Reactive Network

Inheritance is a *time-and-events* problem: something must watch the clock for years and
act exactly once, correctly, when the owner can't. That is precisely what Reactive Smart
Contracts do. Our RSC on Lasna subscribes to vault events plus Cron100, mirrors the
deadline and grace end, cancels on heartbeat/veto, and requests the release callback only
when grace has truly expired. The vault re-validates everything on-chain, so the RSC is a
trustless trigger, not a trusted authority. Remove Reactive and you're back to trusting a
keeper bot; with it, the trigger is part of the protocol.

## Traction — proven, not promised

- **v1 released live on 2026-12-10:** vault on Base Sepolia, RSC on Reactive Lasna, and an
  automatic release of 0.005 ETH + 10 mSTOCK to the beneficiary after demo inactivity —
  **zero human transactions** (tx `0x62499578e6a084ebb10efa351c7324b6cb8a0ce4a3f079e0f7e809e0104ab91b`).
- **Three ecosystems, one product:** Base × Reactive vault (v1 live, v2 protocol), a Solana
  watch layer (CoinGecko premium tracker for tokenized stocks + Memo-program heartbeat),
  and a Gno.land realm (multi-vault, permissionless release).
- Submitted/entered across multiple hackathons (Base Stocks Maxxing, Long Tail Solana,
  Gnome Tavern, MasterZ MiCA, Arbitrum Open House) — see JUDGING.md for the honest
  per-event mapping. Testnet demo, not audited, no outcomes guaranteed.

## Ask / next steps

1. **Feedback and integration partners:** tokenized-stock issuers, wallet teams, and
   estate-planning services who want a succession primitive.
2. **Audit path:** Slither + invariant/fuzz campaign, then a professional audit before any
   mainnet pilot with capped vault sizes.
3. **Regulatory partner** for the MiCA/KYC claim flow — the hash commitment is ready; the
   regulated identity layer needs a licensed counterpart.
4. **Roadmap:** guardian notifications, real tokenized-stock integrations, Solana-native
   Anchor vault, Gno v2 parity (see ROADMAP.md).

*AfterSignal: your assets should outlive you — and reach the people you chose, even if
you can't press the button.*

**Reactive-native:** five RSCs watch deadlines, guardians, cross-chain owner
activity, tokenized-stock premiums and aggregated heartbeats — every vault
action generates origin events, RSC reactions and callbacks, quantified by
on-chain counters. One load-test origin tx fans out to ~33 reactive txs.
