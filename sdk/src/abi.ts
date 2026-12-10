/**
 * Hand-typed minimal ABIs for AfterSignal v2.
 *
 * Vault entries are copied from src/AfterSignalVaultV2.sol (the forge `out/`
 * artifacts do not exist yet). Factory entries follow the agreed
 * VaultFactory interface — synced with src/VaultFactory.sol 2026-12-10 once it lands; if its
 * createVault parameter list differs, only `factoryAbi` needs updating.
 */

export const vaultAbi = [
  // ---- views ----
  { type: 'function', name: 'owner', stateMutability: 'view', inputs: [], outputs: [{ name: '', type: 'address' }] },
  { type: 'function', name: 'lastHeartbeat', stateMutability: 'view', inputs: [], outputs: [{ name: '', type: 'uint256' }] },
  { type: 'function', name: 'inactivityPeriod', stateMutability: 'view', inputs: [], outputs: [{ name: '', type: 'uint256' }] },
  { type: 'function', name: 'gracePeriod', stateMutability: 'view', inputs: [], outputs: [{ name: '', type: 'uint256' }] },
  { type: 'function', name: 'deadline', stateMutability: 'view', inputs: [], outputs: [{ name: '', type: 'uint256' }] },
  { type: 'function', name: 'graceEnd', stateMutability: 'view', inputs: [], outputs: [{ name: '', type: 'uint256' }] },
  // Tier enum: 0 Safe, 1 Watch, 2 Warning, 3 Grace, 4 Releasable, 5 Released
  { type: 'function', name: 'tier', stateMutability: 'view', inputs: [], outputs: [{ name: '', type: 'uint8' }] },
  { type: 'function', name: 'released', stateMutability: 'view', inputs: [], outputs: [{ name: '', type: 'bool' }] },
  { type: 'function', name: 'paused', stateMutability: 'view', inputs: [], outputs: [{ name: '', type: 'bool' }] },
  { type: 'function', name: 'inheritanceBalance', stateMutability: 'view', inputs: [], outputs: [{ name: '', type: 'uint256' }] },
  { type: 'function', name: 'secondsUntilReleasable', stateMutability: 'view', inputs: [], outputs: [{ name: '', type: 'uint256' }] },
  { type: 'function', name: 'beneficiaryCount', stateMutability: 'view', inputs: [], outputs: [{ name: '', type: 'uint256' }] },
  {
    type: 'function', name: 'beneficiaries', stateMutability: 'view',
    inputs: [{ name: '', type: 'uint256' }],
    outputs: [{ name: 'account', type: 'address' }, { name: 'bps', type: 'uint16' }],
  },
  { type: 'function', name: 'guardianCount', stateMutability: 'view', inputs: [], outputs: [{ name: '', type: 'uint256' }] },
  {
    type: 'function', name: 'guardians', stateMutability: 'view',
    inputs: [{ name: '', type: 'uint256' }],
    outputs: [{ name: '', type: 'address' }],
  },
  { type: 'function', name: 'guardianThreshold', stateMutability: 'view', inputs: [], outputs: [{ name: '', type: 'uint256' }] },
  {
    type: 'function', name: 'claimableEth', stateMutability: 'view',
    inputs: [{ name: '', type: 'address' }],
    outputs: [{ name: '', type: 'uint256' }],
  },
  {
    type: 'function', name: 'claimableToken', stateMutability: 'view',
    inputs: [{ name: '', type: 'address' }, { name: '', type: 'address' }],
    outputs: [{ name: '', type: 'uint256' }],
  },
  // ---- writes (encode-only here; send with your own wallet client) ----
  { type: 'function', name: 'heartbeat', stateMutability: 'nonpayable', inputs: [], outputs: [] },
  { type: 'function', name: 'deposit', stateMutability: 'payable', inputs: [], outputs: [] },
  {
    type: 'function', name: 'depositToken', stateMutability: 'nonpayable',
    inputs: [{ name: 'token', type: 'address' }, { name: 'amount', type: 'uint256' }],
    outputs: [],
  },
  { type: 'function', name: 'claim', stateMutability: 'nonpayable', inputs: [], outputs: [] },
  { type: 'function', name: 'claimAll', stateMutability: 'nonpayable', inputs: [], outputs: [] },
  {
    type: 'function', name: 'claimToken', stateMutability: 'nonpayable',
    inputs: [{ name: 'token', type: 'address' }],
    outputs: [],
  },
  { type: 'function', name: 'guardianAttestAlive', stateMutability: 'nonpayable', inputs: [], outputs: [] },
  { type: 'function', name: 'guardianVeto', stateMutability: 'nonpayable', inputs: [], outputs: [] },
  { type: 'function', name: 'cancelRelease', stateMutability: 'nonpayable', inputs: [], outputs: [] },
  { type: 'function', name: 'triggerRelease', stateMutability: 'nonpayable', inputs: [], outputs: [] },
  // ---- events ----
  {
    type: 'event', name: 'Heartbeat',
    inputs: [
      { name: 'actor', type: 'address', indexed: true },
      { name: 'timestamp', type: 'uint256', indexed: false },
      { name: 'deadline', type: 'uint256', indexed: false },
      { name: 'graceEnd', type: 'uint256', indexed: false },
    ],
  },
  {
    type: 'event', name: 'Deposited',
    inputs: [
      { name: 'amount', type: 'uint256', indexed: false },
      { name: 'timestamp', type: 'uint256', indexed: false },
      { name: 'deadline', type: 'uint256', indexed: false },
      { name: 'graceEnd', type: 'uint256', indexed: false },
    ],
  },
  {
    type: 'event', name: 'TokenDeposited',
    inputs: [
      { name: 'token', type: 'address', indexed: true },
      { name: 'amount', type: 'uint256', indexed: false },
      { name: 'timestamp', type: 'uint256', indexed: false },
      { name: 'deadline', type: 'uint256', indexed: false },
      { name: 'graceEnd', type: 'uint256', indexed: false },
    ],
  },
  {
    type: 'event', name: 'GuardianAttested',
    inputs: [
      { name: 'guardian', type: 'address', indexed: true },
      { name: 'votes', type: 'uint256', indexed: false },
      { name: 'threshold', type: 'uint256', indexed: false },
    ],
  },
  {
    type: 'event', name: 'GuardianVetoed',
    inputs: [
      { name: 'guardian', type: 'address', indexed: true },
      { name: 'votes', type: 'uint256', indexed: false },
      { name: 'threshold', type: 'uint256', indexed: false },
    ],
  },
  {
    type: 'event', name: 'ReleaseCancelled',
    inputs: [
      { name: 'actor', type: 'address', indexed: true },
      { name: 'timestamp', type: 'uint256', indexed: false },
      { name: 'deadline', type: 'uint256', indexed: false },
      { name: 'graceEnd', type: 'uint256', indexed: false },
    ],
  },
  {
    type: 'event', name: 'GraceEntered',
    inputs: [
      { name: 'deadline', type: 'uint256', indexed: false },
      { name: 'graceEnd', type: 'uint256', indexed: false },
    ],
  },
  {
    type: 'event', name: 'Released',
    inputs: [
      { name: 'totalEth', type: 'uint256', indexed: false },
      { name: 'timestamp', type: 'uint256', indexed: false },
    ],
  },
  {
    type: 'event', name: 'Claimed',
    inputs: [
      { name: 'beneficiary', type: 'address', indexed: true },
      { name: 'ethAmount', type: 'uint256', indexed: false },
    ],
  },
] as const;

export const factoryAbi = [
  {
    type: 'function', name: 'createVault', stateMutability: 'payable',
    inputs: [{
      name: 'p', type: 'tuple',
      components: [
        { name: 'beneficiaries', type: 'tuple[]', components: [
          { name: 'account', type: 'address' }, { name: 'bps', type: 'uint16' } ] },
        { name: 'guardians', type: 'address[]' },
        { name: 'guardianThreshold', type: 'uint256' },
        { name: 'inactivityPeriod', type: 'uint256' },
        { name: 'gracePeriod', type: 'uint256' },
        { name: 'configTimelock', type: 'uint256' },
        { name: 'salt', type: 'bytes32' },
      ],
    }],
    outputs: [{ name: 'vault', type: 'address' }],
  },
  {
    type: 'function', name: 'predictVault', stateMutability: 'view',
    inputs: [
      { name: 'user', type: 'address' },
      { name: 'p', type: 'tuple', components: [
        { name: 'beneficiaries', type: 'tuple[]', components: [
          { name: 'account', type: 'address' }, { name: 'bps', type: 'uint16' } ] },
        { name: 'guardians', type: 'address[]' },
        { name: 'guardianThreshold', type: 'uint256' },
        { name: 'inactivityPeriod', type: 'uint256' },
        { name: 'gracePeriod', type: 'uint256' },
        { name: 'configTimelock', type: 'uint256' },
        { name: 'salt', type: 'bytes32' },
      ] },
    ],
    outputs: [{ name: '', type: 'address' }],
  },
  {
    type: 'function', name: 'vaultsOf', stateMutability: 'view',
    inputs: [{ name: 'user', type: 'address' }],
    outputs: [{ name: '', type: 'address[]' }],
  },
  { type: 'function', name: 'vaultCount', stateMutability: 'view', inputs: [], outputs: [{ name: '', type: 'uint256' }] },
  {
    type: 'event', name: 'VaultCreated',
    inputs: [
      { name: 'owner', type: 'address', indexed: true },
      { name: 'vault', type: 'address', indexed: true },
      { name: 'salt', type: 'bytes32', indexed: false },
      { name: 'feePaid', type: 'uint256', indexed: false },
    ],
  },
] as const;

export type VaultEventName =
  | 'Heartbeat' | 'Deposited' | 'TokenDeposited' | 'GuardianAttested'
  | 'GuardianVetoed' | 'ReleaseCancelled' | 'GraceEntered' | 'Released' | 'Claimed';

export const VAULT_EVENT_NAMES: readonly VaultEventName[] = [
  'Heartbeat', 'Deposited', 'TokenDeposited', 'GuardianAttested',
  'GuardianVetoed', 'ReleaseCancelled', 'GraceEntered', 'Released', 'Claimed',
];
