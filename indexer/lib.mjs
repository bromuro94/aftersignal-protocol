// AfterSignal v2 indexer-lite core: pure keccak256 (no deps), event
// decoding and the state reducer. Imported by index.mjs and test.mjs.

// ---------------------------------------------------------------- keccak256
// Keccak-f[1600], rate 1088 bits, capacity 512, suffix 0x01 (original Keccak,
// not NIST SHA3). Lanes are BigInts.
const MASK64 = (1n << 64n) - 1n;
const RC = [
  0x0000000000000001n, 0x0000000000008082n, 0x800000000000808an, 0x8000000080008000n,
  0x000000000000808bn, 0x0000000080000001n, 0x8000000080008081n, 0x8000000000008009n,
  0x000000000000008an, 0x0000000000000088n, 0x0000000080008009n, 0x000000008000000an,
  0x000000008000808bn, 0x800000000000008bn, 0x8000000000008089n, 0x8000000000008003n,
  0x8000000000008002n, 0x8000000000000080n, 0x000000000000800an, 0x800000008000000an,
  0x8000000080008081n, 0x8000000000008080n, 0x0000000080000001n, 0x8000000080008008n,
];
// Rotation offsets r[x][y], flattened x + 5*y.
const ROT = [
  0, 1, 62, 28, 27,
  36, 44, 6, 55, 20,
  3, 10, 43, 25, 39,
  41, 45, 15, 21, 8,
  18, 2, 61, 56, 14,
];
// Pi permutation: destination index for lane x + 5*y.
const PI = [
  0, 10, 20, 5, 15,
  16, 1, 11, 21, 6,
  7, 17, 2, 12, 22,
  23, 8, 18, 3, 13,
  14, 24, 9, 19, 4,
];

function rotl(v, n) {
  if (n === 0) return v;
  const b = BigInt(n);
  return ((v << b) | (v >> (64n - b))) & MASK64;
}

function keccakF(state) {
  for (let round = 0; round < 24; round++) {
    // theta
    const c = [];
    for (let x = 0; x < 5; x++) {
      c[x] = state[x] ^ state[x + 5] ^ state[x + 10] ^ state[x + 15] ^ state[x + 20];
    }
    for (let x = 0; x < 5; x++) {
      const d = c[(x + 4) % 5] ^ rotl(c[(x + 1) % 5], 1);
      for (let y = 0; y < 5; y++) state[x + 5 * y] ^= d;
    }
    // rho + pi
    const b = new Array(25);
    for (let i = 0; i < 25; i++) b[PI[i]] = rotl(state[i], ROT[i]);
    // chi
    for (let y = 0; y < 5; y++) {
      for (let x = 0; x < 5; x++) {
        state[x + 5 * y] =
          b[x + 5 * y] ^ (~b[((x + 1) % 5) + 5 * y] & b[((x + 2) % 5) + 5 * y]);
        state[x + 5 * y] &= MASK64;
      }
    }
    // iota
    state[0] ^= RC[round];
  }
}

/** keccak256 of a UTF-8 string or Uint8Array, returned as 0x-prefixed hex. */
export function keccak256(input) {
  const bytes = typeof input === 'string' ? new TextEncoder().encode(input) : input;
  const rate = 136; // bytes
  const state = new Array(25).fill(0n);
  // pad10*1 with Keccak suffix 0x01
  const padded = new Uint8Array(Math.ceil((bytes.length + 1) / rate) * rate);
  padded.set(bytes);
  padded[bytes.length] |= 0x01;
  padded[padded.length - 1] |= 0x80;
  for (let off = 0; off < padded.length; off += rate) {
    for (let i = 0; i < rate; i++) {
      state[Math.floor(i / 8)] ^= BigInt(padded[off + i]) << BigInt(8 * (i % 8));
    }
    keccakF(state);
  }
  let hex = '0x';
  for (let i = 0; i < 32; i++) {
    const byte = Number((state[Math.floor(i / 8)] >> BigInt(8 * (i % 8))) & 0xffn);
    hex += byte.toString(16).padStart(2, '0');
  }
  return hex;
}

// ------------------------------------------------------------------- events
// Signatures copied from src/AfterSignalVaultV2.sol. `indexed` names the
// address in topics[1] (if any); `fields` names the uint256 words in data.
export const EVENT_DEFS = {
  Heartbeat: { sig: 'Heartbeat(address,uint256,uint256,uint256)', indexed: 'actor', fields: ['timestamp', 'deadline', 'graceEnd'] },
  Deposited: { sig: 'Deposited(uint256,uint256,uint256,uint256)', indexed: null, fields: ['amount', 'timestamp', 'deadline', 'graceEnd'] },
  TokenDeposited: { sig: 'TokenDeposited(address,uint256,uint256,uint256,uint256)', indexed: 'token', fields: ['amount', 'timestamp', 'deadline', 'graceEnd'] },
  GuardianAttested: { sig: 'GuardianAttested(address,uint256,uint256)', indexed: 'guardian', fields: ['votes', 'threshold'] },
  GuardianVetoed: { sig: 'GuardianVetoed(address,uint256,uint256)', indexed: 'guardian', fields: ['votes', 'threshold'] },
  ReleaseCancelled: { sig: 'ReleaseCancelled(address,uint256,uint256,uint256)', indexed: 'actor', fields: ['timestamp', 'deadline', 'graceEnd'] },
  GraceEntered: { sig: 'GraceEntered(uint256,uint256)', indexed: null, fields: ['deadline', 'graceEnd'] },
  Released: { sig: 'Released(uint256,uint256)', indexed: null, fields: ['totalEth', 'timestamp'] },
  Claimed: { sig: 'Claimed(address,uint256)', indexed: 'beneficiary', fields: ['ethAmount'] },
};

export const TOPIC_TO_EVENT = Object.fromEntries(
  Object.entries(EVENT_DEFS).map(([name, def]) => [keccak256(def.sig), name]),
);
export const EVENT_TOPICS = Object.keys(TOPIC_TO_EVENT);

const wordAt = (data, i) => BigInt('0x' + data.slice(2 + i * 64, 2 + (i + 1) * 64));
const topicAddress = (topic) => '0x' + topic.slice(-40).toLowerCase();

/**
 * Decode a raw eth_getLogs log into a plain event object, or return null if
 * the topic0 is not an AfterSignal vault event. uint256 values become
 * decimal strings (JSON-safe); timestamps/deadlines become numbers.
 */
export function decodeLog(log) {
  const name = TOPIC_TO_EVENT[(log.topics?.[0] ?? '').toLowerCase()];
  if (!name) return null;
  const def = EVENT_DEFS[name];
  const args = {};
  if (def.indexed && log.topics[1]) args[def.indexed] = topicAddress(log.topics[1]);
  def.fields.forEach((field, i) => {
    const v = wordAt(log.data ?? '0x', i);
    args[field] = ['timestamp', 'deadline', 'graceEnd'].includes(field) ? Number(v) : v.toString();
  });
  return {
    event: name,
    address: (log.address ?? '').toLowerCase(),
    blockNumber: log.blockNumber != null ? Number(BigInt(log.blockNumber)) : null,
    transactionHash: log.transactionHash ?? null,
    logIndex: log.logIndex != null ? Number(BigInt(log.logIndex)) : null,
    args,
  };
}

// ------------------------------------------------------------------ reducer
export const FEED_CAP = 100;

export function emptyVaultState(address) {
  return {
    address: address.toLowerCase(),
    lastHeartbeat: null,
    deadline: null,
    graceEnd: null,
    released: false,
    releasedAt: null,
    totalEthReleased: '0',
    totalDepositedWei: '0',
    claims: {}, // beneficiary -> total claimed wei (string)
    guardianAttestations: 0,
    guardianVetoes: 0,
    releaseCancellations: 0,
    lastBlock: null,
    feed: [], // newest last, capped at FEED_CAP
  };
}

export function createState(addresses = []) {
  const vaults = {};
  for (const a of addresses) vaults[a.toLowerCase()] = emptyVaultState(a);
  return { updatedAt: null, lastProcessedBlock: null, vaults };
}

const addWei = (a, b) => (BigInt(a) + BigInt(b)).toString();

/**
 * Fold one decoded event into state (mutates and returns state).
 * Duplicate logs (same tx hash + log index already in the feed) are ignored,
 * so re-polling an overlapping block range is safe.
 */
export function reduceEvent(state, evt) {
  if (!evt) return state;
  const vault = (state.vaults[evt.address] ??= emptyVaultState(evt.address));
  if (
    evt.transactionHash != null &&
    vault.feed.some((f) => f.transactionHash === evt.transactionHash && f.logIndex === evt.logIndex)
  ) {
    return state;
  }
  const { args } = evt;
  switch (evt.event) {
    case 'Heartbeat':
    case 'ReleaseCancelled':
      vault.lastHeartbeat = args.timestamp;
      vault.deadline = args.deadline;
      vault.graceEnd = args.graceEnd;
      if (evt.event === 'ReleaseCancelled') vault.releaseCancellations++;
      break;
    case 'Deposited':
      vault.totalDepositedWei = addWei(vault.totalDepositedWei, args.amount);
      vault.lastHeartbeat = args.timestamp;
      vault.deadline = args.deadline;
      vault.graceEnd = args.graceEnd;
      break;
    case 'TokenDeposited':
      vault.lastHeartbeat = args.timestamp;
      vault.deadline = args.deadline;
      vault.graceEnd = args.graceEnd;
      break;
    case 'GraceEntered':
      vault.deadline = args.deadline;
      vault.graceEnd = args.graceEnd;
      break;
    case 'GuardianAttested':
      vault.guardianAttestations++;
      break;
    case 'GuardianVetoed':
      vault.guardianVetoes++;
      break;
    case 'Released':
      vault.released = true;
      vault.releasedAt = args.timestamp;
      vault.totalEthReleased = args.totalEth;
      break;
    case 'Claimed':
      vault.claims[args.beneficiary] = addWei(vault.claims[args.beneficiary] ?? '0', args.ethAmount);
      break;
    default:
      return state;
  }
  if (evt.blockNumber != null) {
    vault.lastBlock = Math.max(vault.lastBlock ?? 0, evt.blockNumber);
    state.lastProcessedBlock = Math.max(state.lastProcessedBlock ?? 0, evt.blockNumber);
  }
  vault.feed.push(evt);
  if (vault.feed.length > FEED_CAP) vault.feed.splice(0, vault.feed.length - FEED_CAP);
  state.updatedAt = new Date().toISOString();
  return state;
}

/** Convenience: decode + reduce a raw log. Unknown topics are ignored. */
export function reduceLog(state, log) {
  return reduceEvent(state, decodeLog(log));
}
