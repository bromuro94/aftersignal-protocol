import {
  createPublicClient,
  encodeFunctionData,
  http,
  type Address,
  type Hex,
  type Log,
  type PublicClient,
} from 'viem';
import { baseSepolia } from 'viem/chains';
import { factoryAbi, vaultAbi, VAULT_EVENT_NAMES, type VaultEventName } from './abi.js';

/** Tier enum mirrored from AfterSignalVaultV2.Tier. */
export enum Tier {
  Safe = 0,       // < 50% of inactivity period elapsed
  Watch = 1,      // < 80%
  Warning = 2,    // < 100%
  Grace = 3,      // deadline passed, grace running
  Releasable = 4, // grace expired, release can trigger
  Released = 5,
}

const TIER_LABELS: Record<number, string> = {
  [Tier.Safe]: 'Safe',
  [Tier.Watch]: 'Watch',
  [Tier.Warning]: 'Warning',
  [Tier.Grace]: 'Grace',
  [Tier.Releasable]: 'Releasable',
  [Tier.Released]: 'Released',
};

/** Human label for a tier value returned by `vault.tier()`. */
export function tierLabel(tier: number): string {
  return TIER_LABELS[tier] ?? `Unknown(${tier})`;
}

/**
 * Pure helper: seconds until the vault becomes releasable.
 * Accepts a graceEnd timestamp (unix seconds) or a VaultState-like object.
 * Returns 0 once grace has expired or the vault is already released.
 */
export function secondsUntilReleasable(
  input: bigint | { graceEnd: bigint; released?: boolean },
  nowSeconds: bigint = BigInt(Math.floor(Date.now() / 1000)),
): bigint {
  const graceEnd = typeof input === 'bigint' ? input : input.graceEnd;
  const released = typeof input === 'bigint' ? false : (input.released ?? false);
  if (released || nowSeconds >= graceEnd) return 0n;
  return graceEnd - nowSeconds;
}

export interface Beneficiary {
  account: Address;
  /** Share in basis points; all shares must sum to 10_000. */
  bps: number;
}

export interface VaultState {
  address: Address;
  owner: Address;
  lastHeartbeat: bigint;
  inactivityPeriod: bigint;
  gracePeriod: bigint;
  deadline: bigint;
  graceEnd: bigint;
  tier: Tier;
  tierLabel: string;
  released: boolean;
  paused: boolean;
  /** ETH (wei) earmarked for beneficiaries, excluding callback-fee funds. */
  inheritanceBalance: bigint;
  /** On-chain `secondsUntilReleasable()` at read time. */
  secondsUntilReleasable: bigint;
}

export interface CreateVaultParams {
  beneficiaries: Beneficiary[];
  guardians: Address[];
  /** M of N guardian quorum; 0 iff guardians is empty. */
  guardianThreshold: bigint;
  inactivityPeriod: bigint;
  gracePeriod: bigint;
  configTimelock?: bigint;
  salt?: Hex;
}

export interface AfterSignalClientConfig {
  /** JSON-RPC URL. Defaults to the public Base Sepolia endpoint. */
  rpcUrl?: string;
  /** VaultFactory address; required for listVaults / vaultCount / encodeCreateVault. */
  factoryAddress?: Address;
}

export type VaultEventCallback = (eventName: VaultEventName, logs: Log[]) => void;

export interface AfterSignalClient {
  readonly publicClient: PublicClient;
  readonly factoryAddress?: Address;
  getVaultState(vault: Address): Promise<VaultState>;
  listVaults(owner: Address): Promise<readonly Address[]>;
  vaultCount(): Promise<bigint>;
  getBeneficiaries(vault: Address): Promise<Beneficiary[]>;
  getGuardians(vault: Address): Promise<{ guardians: Address[]; threshold: bigint }>;
  claimableEth(vault: Address, beneficiary: Address): Promise<bigint>;
  encodeHeartbeat(): Hex;
  encodeClaim(): Hex;
  encodeClaimAll(): Hex;
  encodeDeposit(): Hex;
  encodeCreateVault(params: CreateVaultParams): Hex;
  /** Subscribe to all vault events; returns an unwatch function. */
  watchVaultEvents(vault: Address, callback: VaultEventCallback): () => void;
}

export function createAfterSignalClient(config: AfterSignalClientConfig = {}): AfterSignalClient {
  const publicClient = createPublicClient({
    chain: baseSepolia,
    transport: http(config.rpcUrl),
  }) as PublicClient;
  const factoryAddress = config.factoryAddress;

  function requireFactory(): Address {
    if (!factoryAddress) {
      throw new Error('factoryAddress not configured: pass it to createAfterSignalClient()');
    }
    return factoryAddress;
  }

  const read = <T>(vault: Address, functionName: string, args: readonly unknown[] = []): Promise<T> =>
    publicClient.readContract({
      address: vault,
      abi: vaultAbi,
      // viem infers per-name types from the const ABI; this generic shim keeps
      // the parallel reads below terse. Callers pin T explicitly.
      functionName: functionName as never,
      args: args as never,
    }) as Promise<T>;

  return {
    publicClient,
    factoryAddress,

    async getVaultState(vault) {
      const [
        owner, lastHeartbeat, inactivityPeriod, gracePeriod, deadline,
        graceEnd, tier, released, paused, inheritanceBalance, untilReleasable,
      ] = await Promise.all([
        read<Address>(vault, 'owner'),
        read<bigint>(vault, 'lastHeartbeat'),
        read<bigint>(vault, 'inactivityPeriod'),
        read<bigint>(vault, 'gracePeriod'),
        read<bigint>(vault, 'deadline'),
        read<bigint>(vault, 'graceEnd'),
        read<number>(vault, 'tier'),
        read<boolean>(vault, 'released'),
        read<boolean>(vault, 'paused'),
        read<bigint>(vault, 'inheritanceBalance'),
        read<bigint>(vault, 'secondsUntilReleasable'),
      ]);
      return {
        address: vault,
        owner,
        lastHeartbeat,
        inactivityPeriod,
        gracePeriod,
        deadline,
        graceEnd,
        tier: tier as Tier,
        tierLabel: tierLabel(tier),
        released,
        paused,
        inheritanceBalance,
        secondsUntilReleasable: untilReleasable,
      };
    },

    async listVaults(owner) {
      return publicClient.readContract({
        address: requireFactory(),
        abi: factoryAbi,
        functionName: 'vaultsOf',
        args: [owner],
      });
    },

    async vaultCount() {
      return publicClient.readContract({
        address: requireFactory(),
        abi: factoryAbi,
        functionName: 'vaultCount',
      });
    },

    async getBeneficiaries(vault) {
      const count = await read<bigint>(vault, 'beneficiaryCount');
      const rows = await Promise.all(
        Array.from({ length: Number(count) }, (_, i) =>
          read<readonly [Address, number]>(vault, 'beneficiaries', [BigInt(i)]),
        ),
      );
      return rows.map(([account, bps]) => ({ account, bps }));
    },

    async getGuardians(vault) {
      const [count, threshold] = await Promise.all([
        read<bigint>(vault, 'guardianCount'),
        read<bigint>(vault, 'guardianThreshold'),
      ]);
      const guardians = await Promise.all(
        Array.from({ length: Number(count) }, (_, i) =>
          read<Address>(vault, 'guardians', [BigInt(i)]),
        ),
      );
      return { guardians, threshold };
    },

    claimableEth(vault, beneficiary) {
      return read<bigint>(vault, 'claimableEth', [beneficiary]);
    },

    encodeHeartbeat: () => encodeFunctionData({ abi: vaultAbi, functionName: 'heartbeat' }),
    encodeClaim: () => encodeFunctionData({ abi: vaultAbi, functionName: 'claim' }),
    encodeClaimAll: () => encodeFunctionData({ abi: vaultAbi, functionName: 'claimAll' }),
    encodeDeposit: () => encodeFunctionData({ abi: vaultAbi, functionName: 'deposit' }),

    encodeCreateVault(params) {
      requireFactory();
      return encodeFunctionData({
        abi: factoryAbi,
        functionName: 'createVault',
        args: [{
          beneficiaries: params.beneficiaries,
          guardians: params.guardians,
          guardianThreshold: params.guardianThreshold,
          inactivityPeriod: params.inactivityPeriod,
          gracePeriod: params.gracePeriod,
          configTimelock: params.configTimelock ?? 86_400n,
          salt: params.salt ?? ('0x' + '00'.repeat(32)) as Hex,
        }],
      });
    },

    watchVaultEvents(vault, callback) {
      const unwatches = VAULT_EVENT_NAMES.map((eventName) =>
        publicClient.watchContractEvent({
          address: vault,
          abi: vaultAbi,
          eventName,
          onLogs: (logs) => callback(eventName, logs as Log[]),
        }),
      );
      return () => unwatches.forEach((unwatch) => unwatch());
    },
  };
}
