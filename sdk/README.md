# @aftersignal/sdk

TypeScript SDK for **AfterSignal v2** — dead man's switch inheritance vaults on
Base Sepolia (multi-beneficiary bps splits, ETH + ERC20 tokenized stocks,
inactivity deadline + grace period, M-of-N guardian attest/veto, pull-claims),
with release triggered by a Reactive Network RSC callback.

Read/encode only: the client never holds keys. Send the encoded calldata with
your own wallet client (viem `WalletClient`, wagmi, Privy, …).

## Install / build

```bash
npm install
npm run typecheck   # tsc --noEmit
npm run build       # emits dist/ (ESM + .d.ts)
```

Requires Node ≥ 18. Runtime dependency: `viem` ^2.

## Usage

```ts
import {
  createAfterSignalClient,
  tierLabel,
  secondsUntilReleasable,
} from '@aftersignal/sdk';

const client = createAfterSignalClient({
  rpcUrl: 'https://sepolia.base.org',          // optional, this is the default
  factoryAddress: '0x…VaultFactory…',          // needed for listVaults/create
});

// --- read vault state ---
const state = await client.getVaultState('0x…vault…');
console.log(state.tierLabel, state.deadline, state.graceEnd, state.released);
console.log('wei for beneficiaries:', state.inheritanceBalance);
console.log('seconds until releasable:', secondsUntilReleasable(state));

const beneficiaries = await client.getBeneficiaries('0x…vault…');
// [{ account: '0x…', bps: 6000 }, { account: '0x…', bps: 4000 }]
const { guardians, threshold } = await client.getGuardians('0x…vault…');
const claimable = await client.claimableEth('0x…vault…', '0x…beneficiary…');

// --- factory ---
const myVaults = await client.listVaults('0x…owner…');
const total = await client.vaultCount();

// --- encode writes (send with your wallet) ---
const heartbeatData = client.encodeHeartbeat();   // owner proves liveness
const claimData = client.encodeClaim();           // beneficiary pull-claim (ETH)
const claimAllData = client.encodeClaimAll();     // ETH + all held tokens
const depositData = client.encodeDeposit();       // payable: attach msg.value

const createData = client.encodeCreateVault({
  beneficiaries: [
    { account: '0x…', bps: 6000 },
    { account: '0x…', bps: 4000 },   // shares must sum to 10_000
  ],
  guardians: ['0x…', '0x…', '0x…'],
  guardianThreshold: 2n,             // M of N; 0 iff no guardians
  inactivityPeriod: 30n * 24n * 3600n,
  gracePeriod: 7n * 24n * 3600n,
});
// e.g. walletClient.sendTransaction({ to: factoryAddress, data: createData, value })

// --- watch events ---
const unwatch = client.watchVaultEvents('0x…vault…', (eventName, logs) => {
  console.log(eventName, logs); // Heartbeat | Deposited | Released | Claimed | …
});
// later: unwatch();
```

## Tiers

`tierLabel(tier)` maps the on-chain `Tier` enum:
`0 Safe · 1 Watch · 2 Warning · 3 Grace · 4 Releasable · 5 Released`
(Safe < 50% of the inactivity period elapsed, Watch < 80%, Warning < 100%,
Grace = deadline passed, Releasable = grace expired.)

`secondsUntilReleasable(graceEnd | state, nowSeconds?)` is a pure helper
returning `0n` once grace has expired or the vault is released;
`getVaultState()` also returns the on-chain value at read time.

## ABI provenance — read this

`src/abi.ts` contains **hand-typed minimal ABIs**. The vault entries are copied
from `src/AfterSignalVaultV2.sol` (forge `out/` artifacts didn't exist when this
was written). The factory entries (`createVault` / `vaultsOf` / `vaultCount` /
`VaultCreated`) follow the agreed VaultFactory interface but **must be
re-checked against the deployed factory** — if its `createVault` parameter list
differs, only `factoryAbi` in `src/abi.ts` needs updating. Once `forge build`
output exists, prefer generating the ABIs from `out/` and diffing.
