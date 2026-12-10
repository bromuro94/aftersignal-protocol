// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

interface IVaultMinimal {
    function hookHeartbeat() external;
    function released() external view returns (bool);
    function owner() external view returns (address);
}

interface IERC20Min {
    function transfer(address to, uint256 amount) external returns (bool);
    function transferFrom(address from, address to, uint256 amount) external returns (bool);
    function balanceOf(address account) external view returns (uint256);
    function approve(address spender, uint256 amount) external returns (bool);
}

/// @title ProofOfLife
/// @notice Proof-of-life mesh for one vault: the owner never needs to touch
///         the vault chain. Liveness can arrive as:
///         1. cross-chain wallet activity (ActivityDetectorReactive callback
///            -> vault.reactiveHeartbeat, see ReactiveFleet.sol)
///         2. guardian attestation quorum (vault.guardianAttestAlive)
///         3. signed message: owner signs EIP-191 heartbeat digest off-chain
///            (any wallet/app), anyone relays it here
///         4. voice check-in: owner commits hash of a rotating secret derived
///            from an off-chain voice-verification service; relayer presents
///            preimage. Only hashes on-chain; voice biometrics never on-chain.
///         This contract must be an authorized hook on the vault.
contract ProofOfLife {
    error NotOwner();
    error BadSignature();
    error ExpiredSignature();
    error NonceUsed();
    error BadVoicePreimage();
    error NoVoiceCommitment();

    event SignedHeartbeat(uint256 nonce, address relayer);
    event VoiceCommitmentSet(bytes32 commitment);
    event VoiceCheckIn(address relayer);
    event MeshHeartbeat(uint8 source, uint256 timestamp); // 3=signed, 4=voice

    IVaultMinimal public immutable vault;
    address public immutable owner;
    uint256 public nonce;
    bytes32 public voiceCommitment;

    constructor(address vault_) {
        vault = IVaultMinimal(vault_);
        owner = IVaultMinimal(vault_).owner();
    }

    /// @notice Digest the owner signs: binds vault, chain, nonce, expiry.
    function heartbeatDigest(uint256 nonce_, uint256 expiry) public view returns (bytes32) {
        bytes32 inner = keccak256(abi.encodePacked("AfterSignal heartbeat", address(vault), block.chainid, nonce_, expiry));
        return keccak256(abi.encodePacked("\x19Ethereum Signed Message:\n32", inner));
    }

    function relaySignedHeartbeat(uint256 nonce_, uint256 expiry, bytes calldata signature) external {
        if (block.timestamp > expiry) revert ExpiredSignature();
        if (nonce_ != nonce) revert NonceUsed();
        address signer = _recover(heartbeatDigest(nonce_, expiry), signature);
        if (signer != owner) revert BadSignature();
        nonce++;
        vault.hookHeartbeat();
        emit SignedHeartbeat(nonce_, msg.sender);
        emit MeshHeartbeat(3, block.timestamp);
    }

    /// @notice Rotate the voice check-in commitment (hash of next secret).
    function setVoiceCommitment(bytes32 commitment) external {
        if (msg.sender != owner) revert NotOwner();
        voiceCommitment = commitment;
        emit VoiceCommitmentSet(commitment);
    }

    /// @notice Present the voice-derived secret preimage; commitment rotates
    ///         to `nextCommitment` so each secret is single-use.
    function voiceCheckIn(bytes32 secret, bytes32 nextCommitment) external {
        if (voiceCommitment == bytes32(0)) revert NoVoiceCommitment();
        if (keccak256(abi.encodePacked(secret)) != voiceCommitment) revert BadVoicePreimage();
        voiceCommitment = nextCommitment;
        vault.hookHeartbeat();
        emit VoiceCheckIn(msg.sender);
        emit MeshHeartbeat(4, block.timestamp);
    }

    function _recover(bytes32 digest, bytes calldata sig) internal pure returns (address) {
        if (sig.length != 65) revert BadSignature();
        bytes32 r = bytes32(sig[0:32]);
        bytes32 s = bytes32(sig[32:64]);
        uint8 v = uint8(sig[64]);
        if (v < 27) v += 27;
        address signer = ecrecover(digest, v, r, s);
        if (signer == address(0)) revert BadSignature();
        return signer;
    }
}

/// @title GraduatedDistributor
/// @notice Staged-tranche release instead of all-or-nothing. After the vault
///         triggers (released), tranches unlock over time, each with a claim
///         window; a guardian/owner challenge during the dispute window
///         halts distribution. Expired unclaimed tranches sweep to a
///         fallback beneficiary so funds never strand.
contract GraduatedDistributor {
    error NotOwner();
    error NotGuardian();
    error NotTriggered();
    error AlreadyTriggered();
    error Halted();
    error TrancheLocked(uint256 unlockAt);
    error ClaimWindowClosed();
    error AlreadyClaimed();
    error BadTranches();
    error TransferFailed();

    event Funded(uint256 amount);
    event Triggered(uint256 timestamp, uint256 challengeEnds);
    event Challenged(address indexed challenger);
    event HaltLifted();
    event TrancheClaimed(uint256 indexed index, address indexed beneficiary, uint256 amount);
    event TrancheSwept(uint256 indexed index, address indexed fallbackBeneficiary, uint256 amount);

    struct Tranche {
        address beneficiary;
        uint16 bps;
        uint256 unlockOffset; // seconds after trigger
        uint256 claimWindow; // seconds after unlock to claim
        bool claimed;
        bool swept;
    }

    IVaultMinimal public immutable vault;
    address public immutable owner;
    address public immutable fallbackBeneficiary;
    uint256 public immutable challengePeriod;
    Tranche[] public tranches;
    mapping(address => bool) public isGuardian;
    uint256 public totalFunded;
    uint256 public triggeredAt;
    bool public halted;
    uint256 private _lock = 1;

    modifier nonReentrant() {
        require(_lock == 1, "reentrant");
        _lock = 2;
        _;
        _lock = 1;
    }

    constructor(
        address vault_,
        Tranche[] memory tranches_,
        address[] memory guardians_,
        address fallbackBeneficiary_,
        uint256 challengePeriod_
    ) {
        vault = IVaultMinimal(vault_);
        owner = IVaultMinimal(vault_).owner();
        fallbackBeneficiary = fallbackBeneficiary_;
        challengePeriod = challengePeriod_;
        uint256 totalBps;
        if (tranches_.length == 0 || tranches_.length > 20) revert BadTranches();
        for (uint256 i = 0; i < tranches_.length; i++) {
            if (tranches_[i].beneficiary == address(0) || tranches_[i].bps == 0) revert BadTranches();
            totalBps += tranches_[i].bps;
            tranches.push(tranches_[i]);
        }
        if (totalBps != 10_000) revert BadTranches();
        for (uint256 i = 0; i < guardians_.length; i++) isGuardian[guardians_[i]] = true;
    }

    receive() external payable {
        totalFunded += msg.value;
        emit Funded(msg.value);
    }

    function fund() external payable {
        totalFunded += msg.value;
        emit Funded(msg.value);
    }

    function trancheCount() external view returns (uint256) {
        return tranches.length;
    }

    function trancheAmount(uint256 index) public view returns (uint256) {
        if (index == tranches.length - 1) {
            uint256 allocated;
            for (uint256 i = 0; i < index; i++) allocated += (totalFunded * tranches[i].bps) / 10_000;
            return totalFunded - allocated;
        }
        return (totalFunded * tranches[index].bps) / 10_000;
    }

    /// @notice Start distribution once the vault has released. Anyone can call.
    function trigger() external {
        if (triggeredAt != 0) revert AlreadyTriggered();
        if (!vault.released()) revert NotTriggered();
        triggeredAt = block.timestamp;
        emit Triggered(block.timestamp, block.timestamp + challengePeriod);
    }

    /// @notice Owner/guardian dispute: halt during challenge window (e.g.
    ///         owner found alive, legal dispute). Owner can lift the halt.
    function challenge() external {
        if (msg.sender != owner && !isGuardian[msg.sender]) revert NotGuardian();
        if (triggeredAt == 0 || block.timestamp > triggeredAt + challengePeriod) revert NotTriggered();
        halted = true;
        emit Challenged(msg.sender);
    }

    function liftHalt() external {
        if (msg.sender != owner) revert NotOwner();
        halted = false;
        emit HaltLifted();
    }

    function claimTranche(uint256 index) external nonReentrant {
        if (triggeredAt == 0) revert NotTriggered();
        if (halted) revert Halted();
        Tranche storage t = tranches[index];
        if (t.claimed || t.swept) revert AlreadyClaimed();
        uint256 unlockAt = triggeredAt + challengePeriod + t.unlockOffset;
        if (block.timestamp < unlockAt) revert TrancheLocked(unlockAt);
        if (block.timestamp > unlockAt + t.claimWindow) revert ClaimWindowClosed();
        t.claimed = true;
        uint256 amount = trancheAmount(index);
        emit TrancheClaimed(index, t.beneficiary, amount);
        (bool ok,) = payable(t.beneficiary).call{value: amount}("");
        if (!ok) revert TransferFailed();
    }

    /// @notice Sweep expired unclaimed tranche to fallback beneficiary.
    function sweepExpired(uint256 index) external nonReentrant {
        if (triggeredAt == 0) revert NotTriggered();
        Tranche storage t = tranches[index];
        if (t.claimed || t.swept) revert AlreadyClaimed();
        uint256 unlockAt = triggeredAt + challengePeriod + t.unlockOffset;
        if (block.timestamp <= unlockAt + t.claimWindow) revert ClaimWindowClosed();
        t.swept = true;
        uint256 amount = trancheAmount(index);
        emit TrancheSwept(index, fallbackBeneficiary, amount);
        (bool ok,) = payable(fallbackBeneficiary).call{value: amount}("");
        if (!ok) revert TransferFailed();
    }
}

/// @title EncryptedWill
/// @notice Hash-committed encrypted payloads ("letters to beneficiaries").
///         Payload ciphertext lives off-chain (IPFS CID recorded here);
///         decryption key is split into guardian threshold shares whose
///         hashes are committed. Shares are revealed on-chain only after
///         the vault triggers; at threshold, beneficiaries reconstruct the
///         key off-chain and decrypt. Plaintext/secrets never stored here
///         before trigger (share reveal post-trigger is by design).
contract EncryptedWill {
    error NotOwner();
    error NotGuardian();
    error NotTriggered();
    error BadShare();
    error AlreadyRevealed();
    error UnknownLetter();

    event LetterCommitted(uint256 indexed id, address indexed beneficiary, string ipfsCid, bytes32 payloadHash);
    event ShareCommitted(uint256 indexed id, address indexed guardian, bytes32 shareHash);
    event ShareRevealed(uint256 indexed id, address indexed guardian, bytes32 share);
    event LetterUnlocked(uint256 indexed id, uint256 sharesRevealed);

    struct Letter {
        address beneficiary;
        string ipfsCid;
        bytes32 payloadHash;
        uint256 threshold;
        uint256 revealedCount;
        bool unlocked;
        bool exists;
    }

    IVaultMinimal public immutable vault;
    address public immutable owner;
    Letter[] public letters;
    mapping(uint256 => mapping(address => bytes32)) public shareHashOf;
    mapping(uint256 => mapping(address => bool)) public shareRevealed;
    mapping(uint256 => bytes32[]) private _revealedShares;

    constructor(address vault_) {
        vault = IVaultMinimal(vault_);
        owner = IVaultMinimal(vault_).owner();
    }

    function commitLetter(address beneficiary, string calldata ipfsCid, bytes32 payloadHash, uint256 threshold)
        external
        returns (uint256 id)
    {
        if (msg.sender != owner) revert NotOwner();
        id = letters.length;
        letters.push(Letter(beneficiary, ipfsCid, payloadHash, threshold, 0, false, true));
        emit LetterCommitted(id, beneficiary, ipfsCid, payloadHash);
    }

    function commitShare(uint256 id, address guardian, bytes32 shareHash) external {
        if (msg.sender != owner) revert NotOwner();
        if (id >= letters.length) revert UnknownLetter();
        shareHashOf[id][guardian] = shareHash;
        emit ShareCommitted(id, guardian, shareHash);
    }

    /// @notice Guardian reveals their key share after the vault triggers.
    function revealShare(uint256 id, bytes32 share) external {
        if (id >= letters.length) revert UnknownLetter();
        if (!vault.released()) revert NotTriggered();
        bytes32 committed = shareHashOf[id][msg.sender];
        if (committed == bytes32(0)) revert NotGuardian();
        if (shareRevealed[id][msg.sender]) revert AlreadyRevealed();
        if (keccak256(abi.encodePacked(share)) != committed) revert BadShare();
        shareRevealed[id][msg.sender] = true;
        _revealedShares[id].push(share);
        Letter storage letter = letters[id];
        letter.revealedCount++;
        emit ShareRevealed(id, msg.sender, share);
        if (!letter.unlocked && letter.revealedCount >= letter.threshold) {
            letter.unlocked = true;
            emit LetterUnlocked(id, letter.revealedCount);
        }
    }

    function revealedShares(uint256 id) external view returns (bytes32[] memory) {
        return _revealedShares[id];
    }

    function letterCount() external view returns (uint256) {
        return letters.length;
    }
}

/// @notice Minimal DEX router interface (Uniswap-style exact-input).
interface IDEXRouter {
    function swapExactTokensForTokens(
        uint256 amountIn,
        uint256 amountOutMin,
        address[] calldata path,
        address to,
        uint256 deadline
    ) external returns (uint256[] memory amounts);
}

interface IOraclePremium {
    function premiumBps(address token) external view returns (int256);
}

/// @title PortfolioExecutor
/// @notice Portfolio-aware execution on trigger: per-asset policy —
///         transfer tokenized stocks in-kind, or liquidate via DEX with a
///         slippage cap; liquidation is skipped (in-kind fallback) when the
///         token trades at an excessive premium vs underlying (oracle check),
///         so beneficiaries never forced-sell into a distorted price.
contract PortfolioExecutor {
    error NotOwner();
    error NotTriggered();
    error SlippageTooHigh();
    error TransferFailed();

    event PolicySet(address indexed token, bool liquidate, uint256 maxSlippageBps, int256 maxPremiumBps);
    event ExecutedInKind(address indexed token, address indexed to, uint256 amount);
    event ExecutedLiquidation(address indexed token, uint256 amountIn, uint256 amountOut, address indexed to);
    event LiquidationSkippedPremium(address indexed token, int256 premiumBps);

    struct Policy {
        bool liquidate;
        uint256 maxSlippageBps;
        int256 maxPremiumBps;
        bool set;
    }

    IVaultMinimal public immutable vault;
    address public immutable owner;
    IDEXRouter public router;
    address public stableToken; // e.g. USDC
    IOraclePremium public oracle;
    mapping(address => Policy) public policies;

    constructor(address vault_, address router_, address stableToken_, address oracle_) {
        vault = IVaultMinimal(vault_);
        owner = IVaultMinimal(vault_).owner();
        router = IDEXRouter(router_);
        stableToken = stableToken_;
        oracle = IOraclePremium(oracle_);
    }

    function setPolicy(address token, bool liquidate, uint256 maxSlippageBps, int256 maxPremiumBps) external {
        if (msg.sender != owner) revert NotOwner();
        policies[token] = Policy(liquidate, maxSlippageBps, maxPremiumBps, true);
        emit PolicySet(token, liquidate, maxSlippageBps, maxPremiumBps);
    }

    /// @notice Execute policy for one asset held by this contract.
    /// @param expectedOut Quoted stable amount for full balance (off-chain quote).
    function execute(address token, address to, uint256 expectedOut) external returns (uint256 out) {
        if (!vault.released()) revert NotTriggered();
        uint256 amount = IERC20Min(token).balanceOf(address(this));
        Policy memory p = policies[token];
        if (!p.set || !p.liquidate) {
            if (!IERC20Min(token).transfer(to, amount)) revert TransferFailed();
            emit ExecutedInKind(token, to, amount);
            return amount;
        }
        int256 premium = oracle.premiumBps(token);
        if (premium > p.maxPremiumBps) {
            if (!IERC20Min(token).transfer(to, amount)) revert TransferFailed();
            emit LiquidationSkippedPremium(token, premium);
            emit ExecutedInKind(token, to, amount);
            return amount;
        }
        uint256 minOut = (expectedOut * (10_000 - p.maxSlippageBps)) / 10_000;
        address[] memory path = new address[](2);
        path[0] = token;
        path[1] = stableToken;
        IERC20Min(token).approve(address(router), amount);
        uint256[] memory amounts =
            router.swapExactTokensForTokens(amount, minOut, path, to, block.timestamp + 300);
        out = amounts[amounts.length - 1];
        if (out < minOut) revert SlippageTooHigh();
        emit ExecutedLiquidation(token, amount, out, to);
    }
}

/// @notice Mock DEX: fixed-rate swap, pulls input via transferFrom allowance
///         if granted, else expects pre-funded balance accounting.
contract MockDEX is IDEXRouter {
    uint256 public rateBps = 9_900; // 1 token -> 0.99 stable (test rate)
    address public stable;

    constructor(address stable_) {
        stable = stable_;
    }

    function setRate(uint256 rateBps_) external {
        rateBps = rateBps_;
    }

    function swapExactTokensForTokens(
        uint256 amountIn,
        uint256 amountOutMin,
        address[] calldata path,
        address to,
        uint256
    ) external returns (uint256[] memory amounts) {
        require(IERC20Min(path[0]).transferFrom(msg.sender, address(this), amountIn), "pull failed");
        uint256 out = (amountIn * rateBps) / 10_000;
        require(out >= amountOutMin, "slippage");
        require(IERC20Min(stable).transfer(to, out), "pay failed");
        amounts = new uint256[](2);
        amounts[0] = amountIn;
        amounts[1] = out;
    }
}
