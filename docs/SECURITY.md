# AfterSignal v2 — Security

> Testnet demo. **Not audited. Do not use with real value.** This document describes the
> intended security properties of the v2 design so reviewers can check the code against
> them; it is not a guarantee that the code achieves them.

## Assets

- ETH and ERC-20 balances (tokenized stocks, stablecoins) held by each
  `AfterSignalVaultV2`.
- The integrity of the beneficiary split table, guardian set/threshold, inactivity
  interval, grace period, and KYC-claim commitments.
- The protocol fee balance (factory/vault accounting) — explicitly **separated** from
  inheritance funds so fees can never be paid out of, or confused with, heir shares.
- Liveness state: `lastHeartbeat`, deadline, grace end, released/claimed flags.
- Availability of the release path (RSC callback, permissionless push, pull claims).

## Actors & trust assumptions

| Actor | Powers | Trusted? |
|---|---|---|
| Owner | Deposit, partial withdraw, heartbeat, pause, propose timelocked config changes, authorize activity hooks | Trusted over own vault, but key compromise is in the threat model |
| Guardians (M-of-N, ≤10) | Attest owner alive (quorum extends deadline), veto during grace | Semi-trusted: cannot move funds; collusion considered below |
| Beneficiaries (≤10) | Claim own share after release (with KYC preimage if committed) | Untrusted |
| RSC (`InheritanceReactiveV2`, Lasna) | Request release callback after grace; cancel on heartbeat/veto | **Not trusted for correctness** — vault re-validates all conditions |
| Factory / protocol fee recipient | Deploy vaults, collect protocol fee | Cannot touch vault inheritance balances |
| Price oracle (Chainlink adapter/mock) | Valuation & premium checks only | Not trusted with custody decisions; stale-price risk noted |
| Anyone | Permissionless push of a beneficiary's share after release; trigger checks | Untrusted |
| Hook contracts | Signal owner activity | Only owner-authorized hooks; authorization is revocable |

## Attack surfaces & mitigations

### 1. Stale / forged / duplicated RSC callback
The RSC might fire late, twice, after a heartbeat, or (if Lasna-side state is wrong) too
early. **Mitigation:** the callback is only a *request*. The vault independently checks
`block.timestamp > deadline + grace`, not paused-for-release, not already released, and
current liveness state before releasing. A heartbeat or veto after the RSC mirrored state
therefore makes a pending callback harmless — it reverts/no-ops on-chain. Release is
idempotent: once released, shares are fixed and cannot be re-released or re-split.

### 2. Guardian collusion
- *Colluding to keep a dead owner's vault locked:* M guardians repeatedly attesting
  "alive" could delay release indefinitely. Mitigation is social/parameter choice
  (threshold, guardian selection); attestations are on-chain and attributable. Residual
  risk remains — see below.
- *Colluding to force release:* impossible by design — guardians have no release power.
  They can only extend or veto, never accelerate.
- *Single rogue guardian:* below threshold M, attest/veto have no effect.

### 3. Beneficiary griefing / reverting receiver
A beneficiary whose address is a contract that reverts on ETH receipt must not block the
release or other heirs. **Mitigation:** pull-payment claims as the primary path (each
heir claims independently), per-beneficiary accounting, and a permissionless push
fallback that isolates failures per recipient. Checks-effects-interactions plus a
reentrancy guard on claim/push/withdraw paths.

### 4. Token quirks (fee-on-transfer, rebasing, non-standard ERC-20)
v2 accounting assumes standard ERC-20 transfer semantics. Fee-on-transfer tokens would
make received < accounted amounts; rebasing tokens change balances without transfers;
tokens returning no boolean can break naive `transfer` handling. **Mitigation/scope:**
use safe-transfer patterns, account by actual balance deltas where feasible, and treat
fee-on-transfer/rebasing tokens as **out of scope** for v2 (documented limitation).
MockStock/MockUSDC are standard ERC-20s. A token allowlist is a mainnet requirement.

### 5. Pause abuse
Owner pause blocks deposits and the release *trigger* — a compromised or malicious owner
key could pause to delay inheritance, but pause **never blocks claims** after release, so
it cannot trap already-released shares. Pause state is public; guardians/heirs can see it.
Residual: pre-release pause can delay release until unpaused (owner-key risk, below).

### 6. RSC / Reactive downtime
If Lasna, Cron100 delivery, or callback relaying is down, automatic release is delayed —
funds are not lost, but heirs wait. **Mitigation:** release conditions are fully
checkable on the origin chain; the permissionless push/trigger path lets anyone execute
what the RSC would have, once grace has expired. Automation is a convenience and
liveness layer, not a custody dependency.

### 7. Owner key loss / compromise
- *Loss:* indistinguishable from death — that is the product's purpose; grace period and
  guardian attestation are the safety net if the owner is alive but keyless.
- *Compromise:* attacker could withdraw, pause, or try to rewrite beneficiaries.
  **Mitigations:** config changes are **timelocked** (window for guardians/heirs to react
  and for the real owner to cancel), grace + veto protect the release path, and heartbeat
  hooks don't grant withdrawal rights. Withdrawal by a compromised key remains possible —
  no contract can distinguish owner from key holder.

### 8. Factory / CREATE2 risks
Deterministic addresses must not let an attacker pre-deploy or squat a victim's vault, and
the registry must not be spoofable. **Mitigations:** salt bound to the owner address,
factory-only deployment recorded in the registry, initialization in the same transaction
as deployment (no uninitialized-vault window), protocol fee taken only as specified at
creation/deposit and accounted separately.

### 9. Oracle manipulation / stale prices
The Chainlink AggregatorV3 adapter is used for valuation and premium checks, **never** to
decide who gets what — splits are in bps of actual balances, so a bad price cannot
redirect funds. Mitigations: staleness checks (`updatedAt`), positive-answer checks, mock
feed clearly confined to testnets.

### 10. KYC-claim commitment weaknesses
Hash commitments can be brute-forced if the preimage is low-entropy, and a leaked preimage
lets anyone claim *to the beneficiary address* (funds still go to the committed
beneficiary, limiting theft value). **Mitigations:** use high-entropy secrets / salted
commitments, bind commitment to beneficiary + vault, never store personal data on-chain.
This is an identity-binding mechanism, not MiCA compliance by itself.

### 11. Timelock bypass / config races
Config changes must not apply mid-grace in a way that changes who gets paid after the
owner is already silent. **Mitigations:** timelock delay > 0 enforced on-chain, pending
changes visible and cancellable by owner, changes cannot alter an already-released split,
and split validation (sum = 10,000 bps, ≤10 beneficiaries, no zero/duplicate addresses)
runs on every update.

### 12. Rounding / dust
Bps splits of odd balances leave dust. Rule: deterministic rounding (floor per share,
remainder to a defined beneficiary or retained as claimable dust) so total claimed never
exceeds balance and no share is negative. Invariant-tested (below).

## Invariants (to be enforced by tests)

1. Beneficiary bps always sum to exactly 10,000; count ∈ [1, 10]; no zero/duplicate heirs.
2. Guardian count ≤ 10; 1 ≤ M ≤ N (when guardians configured).
3. No release before `deadline + graceEnd`; no release while a valid veto/heartbeat has
   reset the clock.
4. Release happens at most once per silence cycle; released shares are immutable.
5. Sum of all claims + remaining claimable ≤ vault balance, per asset; fee balance is
   never paid from inheritance accounting and vice versa.
6. Pause never blocks `claim`/`push` after release.
7. Guardians and beneficiaries can never withdraw owner funds pre-release; guardians can
   never trigger or accelerate release.
8. Only owner-authorized hooks can heartbeat via activity; revocation takes effect
   immediately.
9. Timelocked config cannot take effect before its delay; pending config is cancellable.
10. KYC-committed claims require the correct preimage; uncommitted claims don't.
11. Partial withdrawals never exceed balance and never touch other vaults (factory
    isolation: one user's vault cannot affect another's).
12. Oracle values never influence split amounts or release eligibility.

## Residual risks (honest list)

- **Liveness ≠ death.** Silence-based release can fire for a living owner (coma, prison,
  lost keys, long travel) if grace expires and guardians don't act. Parameter choice and
  guardian quality are part of the security model.
- **Guardian collusion / apathy** can delay release (false attestations) or fail to veto
  a wrongful one. M-of-N reduces, does not eliminate, this.
- **Owner key compromise** can still withdraw funds before timelock/grace protections
  matter for the balance itself.
- **Chain/RSC downtime or censorship** delays release and claims.
- **Non-standard tokens** (fee-on-transfer, rebasing, pausable/blacklisting issuers —
  relevant for real tokenized stocks) can break accounting or freeze shares; issuer risk
  is inherited from the token.
- **Unaudited code.** All of the above assumes the implementation matches this spec.

## Audit checklist (pre-mainnet)

- [ ] Run Slither and triage every finding:
  ```bash
  pip install slither-analyzer   # not currently available in the dev VM
  slither . --filter-paths "lib|test|script"
  ```
- [ ] Foundry invariant/fuzz campaign over the invariants above (`forge test` with
  invariant handlers for heartbeat/veto/attest/release/claim interleavings).
- [ ] Fork tests against real Chainlink feeds; staleness/sequencer-uptime checks on L2.
- [ ] Review CREATE2 salt/initialization, registry writes, and fee accounting separation.
- [ ] Review callback authentication (who may call release, RSC origin checks) and
  replay/idempotency.
- [ ] Token allowlist policy + balance-delta accounting decision for fee-on-transfer.
- [ ] Timelock parameter review (delay vs grace period interaction).
- [ ] KYC commitment construction review (entropy, domain separation) + legal review for
  MiCA claims; no personal data on-chain (GDPR).
- [ ] Independent professional audit + bug bounty before holding real value; capped
  mainnet pilot first.

## Slither triage (2026-12-10, slither-analyzer 0.11.6, full output docs/SLITHER.txt)

23 findings, none high-severity exploitable after review:
- `arbitrary-send-eth` / `reentrancy-eth` in `pushTo`: by design (push claim to
  its beneficiary); amount is the beneficiary's own credited claim, zeroed
  before the call, `nonReentrant` guard, revert rolls back on failure.
- `reentrancy-no-eth` in RSC `unwatchVault` / vault claim paths: external calls
  go to the Reactive system contract / token contracts with state zeroed or
  guarded; cross-function paths reviewed, invariant tests cover accounting.
- `uninitialized-local`, `unused-return`, `cache-array-length`,
  `constable-states`: style/gas notes; locals are zero-initialized by Solidity.
Re-run before any mainnet deployment; an independent audit is still required.
