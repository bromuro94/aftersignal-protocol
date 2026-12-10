// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

import {IPayable} from "@reactive/src/interfaces/IPayable.sol";
import {AbstractCallback} from "@reactive/src/base/AbstractCallback.sol";

interface IERC20Minimal {
    function transfer(address to, uint256 amount) external returns (bool);
    function transferFrom(address from, address to, uint256 amount) external returns (bool);
    function balanceOf(address account) external view returns (uint256);
}

/// @title AfterSignalVaultV2
/// @notice Dead man's switch inheritance vault with multi-beneficiary splits,
///         guardian quorum, grace period and pull-payment claims.
/// @dev Lifecycle: Active --(silence past deadline)--> Grace
///      --(grace expires)--> Released (claims credited). During Grace the
///      owner (heartbeat/cancel) or an M-of-N guardian veto returns the vault
///      to Active. Release is triggered by a Reactive Network callback
///      (primary) or permissionlessly after grace (fallback). Funds are
///      credited as claims so a reverting beneficiary can never block others;
///      anyone may push a claim to its beneficiary as a convenience.
///      Inheritance funds are accounted separately from callback-fee funds
///      (plain ETH transfers via receive()).
contract AfterSignalVaultV2 is AbstractCallback {
    // ---------------------------------------------------------------- errors
    error NotOwner(address caller);
    error NotGuardian(address caller);
    error NotBeneficiary(address caller);
    error ZeroAddress();
    error PeriodTooShort(uint256 period, uint256 minimum);
    error AlreadyReleased();
    error NotReleased();
    error PausedError();
    error DeadlineNotReached(uint256 nowTs, uint256 releasableAt);
    error StaleDeadline(uint256 observed, uint256 current);
    error InsufficientBalance(uint256 requested, uint256 available);
    error InvalidBeneficiaries(string reason);
    error InvalidGuardians(string reason);
    error NothingToClaim();
    error Reentrant();
    error NotInGrace();
    error KycProofRequired();
    error InvalidKycProof();
    error TimelockNotReady(uint256 eta);
    error NoPendingChange();

    // ---------------------------------------------------------------- events
    // Liveness events end with (timestamp, deadline, graceEnd) so the RSC can
    // mirror state by decoding the last three words uniformly.
    event Heartbeat(address indexed actor, uint256 timestamp, uint256 deadline, uint256 graceEnd);
    event Deposited(uint256 amount, uint256 timestamp, uint256 deadline, uint256 graceEnd);
    event TokenDeposited(address indexed token, uint256 amount, uint256 timestamp, uint256 deadline, uint256 graceEnd);
    event Withdrawn(uint256 amount, uint256 timestamp, uint256 deadline, uint256 graceEnd);
    event TokenWithdrawn(address indexed token, uint256 amount, uint256 timestamp, uint256 deadline, uint256 graceEnd);
    event Configured(uint256 inactivityPeriod, uint256 gracePeriod, uint256 timestamp, uint256 deadline, uint256 graceEnd);
    event BeneficiariesSet(uint256 count, uint256 timestamp, uint256 deadline, uint256 graceEnd);
    event GuardiansSet(uint256 count, uint256 threshold, uint256 timestamp, uint256 deadline, uint256 graceEnd);
    event GuardianAttested(address indexed guardian, uint256 votes, uint256 threshold);
    event GuardianQuorumHeartbeat(uint256 timestamp, uint256 deadline, uint256 graceEnd);
    event GuardianVetoed(address indexed guardian, uint256 votes, uint256 threshold);
    event ReleaseCancelled(address indexed actor, uint256 timestamp, uint256 deadline, uint256 graceEnd);
    event GraceEntered(uint256 deadline, uint256 graceEnd);
    event Released(uint256 totalEth, uint256 timestamp);
    event ClaimCredited(address indexed beneficiary, uint256 ethAmount);
    event TokenClaimCredited(address indexed beneficiary, address indexed token, uint256 amount);
    event Claimed(address indexed beneficiary, uint256 ethAmount);
    event TokenClaimed(address indexed beneficiary, address indexed token, uint256 amount);
    event Pushed(address indexed beneficiary, uint256 ethAmount);
    event PausedChanged(bool paused);
    event HookSet(address indexed hook, bool authorized);
    event ReactiveSenderSet(address indexed sender, bool authorized);
    event ReactiveHeartbeat(address indexed reactiveSender, uint256 timestamp, uint256 deadline, uint256 graceEnd);
    event KycHashSet(address indexed beneficiary, bytes32 kycHash);
    event ConfigProposed(uint256 inactivityPeriod, uint256 gracePeriod, uint256 eta);
    event ConfigExecuted(uint256 inactivityPeriod, uint256 gracePeriod);
    event BeneficiariesProposed(uint256 count, uint256 eta);
    event GuardiansProposed(uint256 count, uint256 threshold, uint256 eta);
    event PendingCancelled(bytes32 indexed kind);

    // ----------------------------------------------------------------- types
    struct Beneficiary {
        address account;
        uint16 bps; // share in basis points; all shares sum to 10_000
    }

    enum Tier {
        Safe, // < 50% of inactivity period elapsed
        Watch, // < 80%
        Warning, // < 100%
        Grace, // deadline passed, grace running
        Releasable, // grace expired
        Released
    }

    // ------------------------------------------------------------- constants
    uint256 public constant MIN_INACTIVITY_PERIOD = 60; // testnet-demo friendly
    uint256 public constant MAX_BENEFICIARIES = 10;
    uint256 public constant MAX_GUARDIANS = 10;
    uint256 public constant MAX_HELD_TOKENS = 20;
    uint256 public constant BPS_TOTAL = 10_000;

    // ----------------------------------------------------------------- state
    address public immutable owner;
    uint256 public inactivityPeriod;
    uint256 public gracePeriod;
    uint256 public lastHeartbeat;
    uint256 public inheritanceBalance; // ETH earmarked for beneficiaries
    bool public released;
    bool public paused;

    Beneficiary[] public beneficiaries;
    mapping(address => bool) public isBeneficiary;

    address[] public guardians;
    mapping(address => bool) public isGuardian;
    uint256 public guardianThreshold; // M of N; 0 = guardians disabled
    mapping(address => uint256) public attestedAt; // last attestation per guardian
    mapping(address => uint256) public vetoedAt; // last veto per guardian
    uint256 public attestationVotes;
    uint256 public vetoVotes;
    uint256 private _attestationEpoch; // heartbeat timestamp votes belong to
    uint256 private _vetoEpoch; // deadline veto votes belong to

    mapping(address => uint256) public tokenBalance;
    address[] public heldTokens;
    mapping(address => bool) private _tokenKnown;

    mapping(address => uint256) public claimableEth;
    mapping(address => mapping(address => uint256)) public claimableToken;

    mapping(address => bool) public authorizedHooks;
    /// @notice Fleet of Reactive contracts authorized to callback this vault
    ///         (deadline watcher, activity detector, ...). The immutable
    ///         _CALLBACK_SENDER is always authorized.
    mapping(address => bool) public authorizedReactiveSenders;
    uint256 public reactiveCallbacksReceived;

    /// @notice Optional KYC-claim commitment per beneficiary (MiCA angle):
    ///         keccak256(abi.encodePacked(beneficiary, secret)). If set, the
    ///         beneficiary must present the secret (issued after off-chain KYC)
    ///         to claim. Zero = no KYC gate.
    mapping(address => bytes32) public kycClaimHash;

    /// @notice Config changes are timelocked so a compromised owner key cannot
    ///         instantly rewrite beneficiaries/guardians/timing.
    uint256 public immutable configTimelock;
    struct PendingConfig { uint256 inactivityPeriod; uint256 gracePeriod; uint256 eta; bool exists; }
    PendingConfig public pendingConfig;
    Beneficiary[] private _pendingBeneficiaries;
    uint256 public pendingBeneficiariesEta;
    address[] private _pendingGuardians;
    uint256 public pendingGuardiansThreshold;
    uint256 public pendingGuardiansEta;

    uint256 private _lock = 1;

    // ------------------------------------------------------------- modifiers
    modifier onlyOwner() {
        if (msg.sender != owner) revert NotOwner(msg.sender);
        _;
    }
    modifier notReleased() {
        if (released) revert AlreadyReleased();
        _;
    }
    modifier whenNotPaused() {
        if (paused) revert PausedError();
        _;
    }
    modifier nonReentrant() {
        if (_lock != 1) revert Reentrant();
        _lock = 2;
        _;
        _lock = 1;
    }

    // ----------------------------------------------------------- constructor
    /// @param callbackProxy_ Reactive callback proxy on this chain.
    /// @param reactiveContract_ InheritanceReactiveV2 authorized to release.
    /// @param beneficiaries_ Initial beneficiaries with bps shares summing to 10_000.
    /// @param guardians_ Initial guardians (may be empty; threshold then 0).
    /// @param guardianThreshold_ M of N quorum (0 iff no guardians).
    /// @param inactivityPeriod_ Seconds of silence before grace starts.
    /// @param gracePeriod_ Seconds after deadline to cancel/veto before release.
    constructor(
        address owner_,
        IPayable callbackProxy_,
        address reactiveContract_,
        Beneficiary[] memory beneficiaries_,
        address[] memory guardians_,
        uint256 guardianThreshold_,
        uint256 inactivityPeriod_,
        uint256 gracePeriod_,
        uint256 configTimelock_
    ) payable AbstractCallback(callbackProxy_, reactiveContract_) {
        if (inactivityPeriod_ < MIN_INACTIVITY_PERIOD) {
            revert PeriodTooShort(inactivityPeriod_, MIN_INACTIVITY_PERIOD);
        }
        if (owner_ == address(0)) revert ZeroAddress();
        owner = owner_;
        inactivityPeriod = inactivityPeriod_;
        gracePeriod = gracePeriod_;
        configTimelock = configTimelock_;
        lastHeartbeat = block.timestamp;
        _setBeneficiaries(beneficiaries_);
        _setGuardians(guardians_, guardianThreshold_);
        emit Configured(inactivityPeriod_, gracePeriod_, block.timestamp, deadline(), graceEnd());
        emit Heartbeat(owner, block.timestamp, deadline(), graceEnd());
    }

    // ----------------------------------------------------------------- views
    function deadline() public view returns (uint256) {
        return lastHeartbeat + inactivityPeriod;
    }

    function graceEnd() public view returns (uint256) {
        return deadline() + gracePeriod;
    }

    function tier() public view returns (Tier) {
        if (released) return Tier.Released;
        uint256 elapsed = block.timestamp - lastHeartbeat;
        if (block.timestamp >= graceEnd()) return Tier.Releasable;
        if (elapsed >= inactivityPeriod) return Tier.Grace;
        uint256 pct = (elapsed * 100) / inactivityPeriod;
        if (pct < 50) return Tier.Safe;
        if (pct < 80) return Tier.Watch;
        return Tier.Warning;
    }

    function beneficiaryCount() external view returns (uint256) {
        return beneficiaries.length;
    }

    function guardianCount() external view returns (uint256) {
        return guardians.length;
    }

    function heldTokenCount() external view returns (uint256) {
        return heldTokens.length;
    }

    /// @notice Seconds until release becomes possible (0 if already possible/released).
    function secondsUntilReleasable() external view returns (uint256) {
        if (released || block.timestamp >= graceEnd()) return 0;
        return graceEnd() - block.timestamp;
    }

    // -------------------------------------------------------------- liveness
    /// @notice Prove liveness. Also cancels a pending release during grace.
    function heartbeat() external onlyOwner notReleased {
        _touch(msg.sender);
    }

    /// @notice Activity hook: owner-authorized contracts (e.g. the owner's
    ///         other wallets/vaults) can prove liveness on the owner's behalf.
    function hookHeartbeat() external notReleased {
        if (msg.sender != owner && !authorizedHooks[msg.sender]) revert NotOwner(msg.sender);
        _touch(msg.sender);
    }

    function setAuthorizedReactiveSender(address sender, bool authorized) external onlyOwner {
        if (sender == address(0)) revert ZeroAddress();
        authorizedReactiveSenders[sender] = authorized;
        emit ReactiveSenderSet(sender, authorized);
    }

    function _checkReactiveSender(address sender) internal view {
        if (sender != _CALLBACK_SENDER && !authorizedReactiveSenders[sender]) {
            revert CallbackNotAuthorized(sender, _CALLBACK_SENDER);
        }
    }

    /// @notice Cross-chain activity heartbeat delivered by an authorized RSC
    ///         (ActivityDetector) via callback proxy.
    function reactiveHeartbeat(address reactiveSender_) external onlyServiceProvider notReleased {
        _checkReactiveSender(reactiveSender_);
        reactiveCallbacksReceived++;
        _touch(reactiveSender_);
        emit ReactiveHeartbeat(reactiveSender_, block.timestamp, deadline(), graceEnd());
    }

    function setHook(address hook, bool authorized) external onlyOwner {
        if (hook == address(0)) revert ZeroAddress();
        authorizedHooks[hook] = authorized;
        emit HookSet(hook, authorized);
    }

    /// @notice Explicitly cancel a pending release during the grace window.
    function cancelRelease() external onlyOwner notReleased {
        if (block.timestamp < deadline() || block.timestamp >= graceEnd()) revert NotInGrace();
        _touch(msg.sender);
        emit ReleaseCancelled(msg.sender, block.timestamp, deadline(), graceEnd());
    }

    function _touch(address actor) internal {
        bool wasInGrace = block.timestamp >= deadline() && block.timestamp < graceEnd();
        lastHeartbeat = block.timestamp;
        attestationVotes = 0;
        vetoVotes = 0;
        emit Heartbeat(actor, block.timestamp, deadline(), graceEnd());
        if (wasInGrace) emit ReleaseCancelled(actor, block.timestamp, deadline(), graceEnd());
    }

    // -------------------------------------------------------------- guardians
    /// @notice Guardian attests the owner is alive. At M distinct attestations
    ///         since the last heartbeat, the deadline extends as if the owner
    ///         heartbeated. Guardians can never move funds.
    function guardianAttestAlive() external notReleased {
        if (!isGuardian[msg.sender]) revert NotGuardian(msg.sender);
        if (_attestationEpoch != lastHeartbeat) {
            _attestationEpoch = lastHeartbeat;
            attestationVotes = 0;
        }
        if (attestedAt[msg.sender] <= lastHeartbeat) {
            attestedAt[msg.sender] = block.timestamp;
            attestationVotes++;
        }
        emit GuardianAttested(msg.sender, attestationVotes, guardianThreshold);
        if (guardianThreshold > 0 && attestationVotes >= guardianThreshold) {
            lastHeartbeat = block.timestamp;
            attestationVotes = 0;
            vetoVotes = 0;
            emit GuardianQuorumHeartbeat(block.timestamp, deadline(), graceEnd());
            emit Heartbeat(msg.sender, block.timestamp, deadline(), graceEnd());
        }
    }

    /// @notice Guardian veto during grace. At M distinct vetoes the pending
    ///         release is cancelled and the inactivity clock restarts.
    function guardianVeto() external notReleased {
        if (!isGuardian[msg.sender]) revert NotGuardian(msg.sender);
        if (block.timestamp < deadline() || block.timestamp >= graceEnd()) revert NotInGrace();
        if (_vetoEpoch != deadline()) {
            _vetoEpoch = deadline();
            vetoVotes = 0;
        }
        if (vetoedAt[msg.sender] < deadline()) {
            vetoedAt[msg.sender] = block.timestamp;
            vetoVotes++;
        }
        emit GuardianVetoed(msg.sender, vetoVotes, guardianThreshold);
        if (guardianThreshold > 0 && vetoVotes >= guardianThreshold) {
            lastHeartbeat = block.timestamp;
            vetoVotes = 0;
            attestationVotes = 0;
            emit ReleaseCancelled(msg.sender, block.timestamp, deadline(), graceEnd());
            emit Heartbeat(msg.sender, block.timestamp, deadline(), graceEnd());
        }
    }

    // ------------------------------------------------------------------ funds
    function deposit() external payable onlyOwner notReleased whenNotPaused {
        inheritanceBalance += msg.value;
        lastHeartbeat = block.timestamp;
        emit Deposited(msg.value, block.timestamp, deadline(), graceEnd());
    }

    function depositToken(address token, uint256 amount) external onlyOwner notReleased whenNotPaused nonReentrant {
        if (token == address(0)) revert ZeroAddress();
        if (!_tokenKnown[token]) {
            if (heldTokens.length >= MAX_HELD_TOKENS) revert InvalidBeneficiaries("too many tokens");
            _tokenKnown[token] = true;
            heldTokens.push(token);
        }
        // Measure actual received amount: fee-on-transfer safe accounting.
        uint256 before = IERC20Minimal(token).balanceOf(address(this));
        if (!IERC20Minimal(token).transferFrom(msg.sender, address(this), amount)) revert TransferFailed();
        uint256 received = IERC20Minimal(token).balanceOf(address(this)) - before;
        tokenBalance[token] += received;
        lastHeartbeat = block.timestamp;
        emit TokenDeposited(token, received, block.timestamp, deadline(), graceEnd());
    }

    /// @notice Partial ETH withdrawal while alive. Counts as heartbeat.
    function withdraw(uint256 amount) external onlyOwner notReleased nonReentrant {
        if (amount > inheritanceBalance) revert InsufficientBalance(amount, inheritanceBalance);
        inheritanceBalance -= amount;
        lastHeartbeat = block.timestamp;
        emit Withdrawn(amount, block.timestamp, deadline(), graceEnd());
        (bool ok,) = payable(owner).call{value: amount}("");
        if (!ok) revert TransferFailed();
    }

    /// @notice Partial token withdrawal while alive. Counts as heartbeat.
    function withdrawToken(address token, uint256 amount) external onlyOwner notReleased nonReentrant {
        if (amount > tokenBalance[token]) revert InsufficientBalance(amount, tokenBalance[token]);
        tokenBalance[token] -= amount;
        lastHeartbeat = block.timestamp;
        emit TokenWithdrawn(token, amount, block.timestamp, deadline(), graceEnd());
        if (!IERC20Minimal(token).transfer(owner, amount)) revert TransferFailed();
    }

    // ----------------------------------------------------------- configuration
    /// @notice Propose timing change; executes after configTimelock.
    ///         With configTimelock == 0 it can execute immediately.
    function proposeConfig(uint256 inactivityPeriod_, uint256 gracePeriod_) external onlyOwner notReleased {
        if (inactivityPeriod_ < MIN_INACTIVITY_PERIOD) {
            revert PeriodTooShort(inactivityPeriod_, MIN_INACTIVITY_PERIOD);
        }
        pendingConfig = PendingConfig(inactivityPeriod_, gracePeriod_, block.timestamp + configTimelock, true);
        lastHeartbeat = block.timestamp;
        emit ConfigProposed(inactivityPeriod_, gracePeriod_, pendingConfig.eta);
    }

    function executeConfig() external onlyOwner notReleased {
        if (!pendingConfig.exists) revert NoPendingChange();
        if (block.timestamp < pendingConfig.eta) revert TimelockNotReady(pendingConfig.eta);
        inactivityPeriod = pendingConfig.inactivityPeriod;
        gracePeriod = pendingConfig.gracePeriod;
        delete pendingConfig;
        lastHeartbeat = block.timestamp;
        emit ConfigExecuted(inactivityPeriod, gracePeriod);
        emit Configured(inactivityPeriod, gracePeriod, block.timestamp, deadline(), graceEnd());
    }

    function proposeBeneficiaries(Beneficiary[] calldata beneficiaries_) external onlyOwner notReleased {
        _validateBeneficiaries(beneficiaries_);
        delete _pendingBeneficiaries;
        for (uint256 i = 0; i < beneficiaries_.length; i++) _pendingBeneficiaries.push(beneficiaries_[i]);
        pendingBeneficiariesEta = block.timestamp + configTimelock;
        lastHeartbeat = block.timestamp;
        emit BeneficiariesProposed(beneficiaries_.length, pendingBeneficiariesEta);
    }

    function executeBeneficiaries() external onlyOwner notReleased {
        if (pendingBeneficiariesEta == 0) revert NoPendingChange();
        if (block.timestamp < pendingBeneficiariesEta) revert TimelockNotReady(pendingBeneficiariesEta);
        _setBeneficiaries(_pendingBeneficiaries);
        delete _pendingBeneficiaries;
        pendingBeneficiariesEta = 0;
        lastHeartbeat = block.timestamp;
        emit BeneficiariesSet(beneficiaries.length, block.timestamp, deadline(), graceEnd());
    }

    function proposeGuardians(address[] calldata guardians_, uint256 threshold_) external onlyOwner notReleased {
        _validateGuardians(guardians_, threshold_);
        delete _pendingGuardians;
        for (uint256 i = 0; i < guardians_.length; i++) _pendingGuardians.push(guardians_[i]);
        pendingGuardiansThreshold = threshold_;
        pendingGuardiansEta = block.timestamp + configTimelock;
        lastHeartbeat = block.timestamp;
        emit GuardiansProposed(guardians_.length, threshold_, pendingGuardiansEta);
    }

    function executeGuardians() external onlyOwner notReleased {
        if (pendingGuardiansEta == 0) revert NoPendingChange();
        if (block.timestamp < pendingGuardiansEta) revert TimelockNotReady(pendingGuardiansEta);
        _setGuardians(_pendingGuardians, pendingGuardiansThreshold);
        delete _pendingGuardians;
        pendingGuardiansEta = 0;
        lastHeartbeat = block.timestamp;
        emit GuardiansSet(guardians.length, guardianThreshold, block.timestamp, deadline(), graceEnd());
    }

    function cancelPending(bytes32 kind) external onlyOwner {
        if (kind == "config") delete pendingConfig;
        else if (kind == "beneficiaries") { delete _pendingBeneficiaries; pendingBeneficiariesEta = 0; }
        else if (kind == "guardians") { delete _pendingGuardians; pendingGuardiansEta = 0; }
        else revert NoPendingChange();
        emit PendingCancelled(kind);
    }

    /// @notice Set/clear a beneficiary's KYC-claim commitment.
    function setKycClaimHash(address beneficiary, bytes32 kycHash) external onlyOwner notReleased {
        if (!isBeneficiary[beneficiary]) revert NotBeneficiary(beneficiary);
        kycClaimHash[beneficiary] = kycHash;
        emit KycHashSet(beneficiary, kycHash);
    }

    function _checkKyc(address account, bytes32 secret, bool proofGiven) internal view {
        bytes32 h = kycClaimHash[account];
        if (h == bytes32(0)) return;
        if (!proofGiven) revert KycProofRequired();
        if (keccak256(abi.encodePacked(account, secret)) != h) revert InvalidKycProof();
    }

    /// @notice Pause deposits and release triggering. Heartbeat, unpause and
    ///         post-release claims are never blocked, so pause cannot trap funds.
    function setPaused(bool paused_) external onlyOwner {
        paused = paused_;
        emit PausedChanged(paused_);
    }

    function _validateBeneficiaries(Beneficiary[] memory list) internal pure {
        if (list.length == 0 || list.length > MAX_BENEFICIARIES) revert InvalidBeneficiaries("count");
        uint256 totalBps;
        for (uint256 i = 0; i < list.length; i++) {
            if (list[i].account == address(0)) revert ZeroAddress();
            if (list[i].bps == 0) revert InvalidBeneficiaries("zero share");
            for (uint256 j = i + 1; j < list.length; j++) {
                if (list[j].account == list[i].account) revert InvalidBeneficiaries("duplicate");
            }
            totalBps += list[i].bps;
        }
        if (totalBps != BPS_TOTAL) revert InvalidBeneficiaries("shares must sum to 10000");
    }

    function _validateGuardians(address[] memory list, uint256 threshold) internal pure {
        if (list.length > MAX_GUARDIANS) revert InvalidGuardians("count");
        if (list.length == 0) {
            if (threshold != 0) revert InvalidGuardians("threshold without guardians");
        } else if (threshold == 0 || threshold > list.length) {
            revert InvalidGuardians("threshold out of range");
        }
        for (uint256 i = 0; i < list.length; i++) {
            if (list[i] == address(0)) revert ZeroAddress();
            for (uint256 j = i + 1; j < list.length; j++) {
                if (list[j] == list[i]) revert InvalidGuardians("duplicate");
            }
        }
    }

    function _setBeneficiaries(Beneficiary[] memory list) internal {
        if (list.length == 0 || list.length > MAX_BENEFICIARIES) {
            revert InvalidBeneficiaries("count");
        }
        for (uint256 i = 0; i < beneficiaries.length; i++) {
            isBeneficiary[beneficiaries[i].account] = false;
        }
        delete beneficiaries;
        uint256 totalBps;
        for (uint256 i = 0; i < list.length; i++) {
            address account = list[i].account;
            if (account == address(0)) revert ZeroAddress();
            if (list[i].bps == 0) revert InvalidBeneficiaries("zero share");
            if (isBeneficiary[account]) revert InvalidBeneficiaries("duplicate");
            isBeneficiary[account] = true;
            beneficiaries.push(list[i]);
            totalBps += list[i].bps;
        }
        if (totalBps != BPS_TOTAL) revert InvalidBeneficiaries("shares must sum to 10000");
    }

    function _setGuardians(address[] memory list, uint256 threshold) internal {
        if (list.length > MAX_GUARDIANS) revert InvalidGuardians("count");
        if (list.length == 0) {
            if (threshold != 0) revert InvalidGuardians("threshold without guardians");
        } else if (threshold == 0 || threshold > list.length) {
            revert InvalidGuardians("threshold out of range");
        }
        for (uint256 i = 0; i < guardians.length; i++) {
            isGuardian[guardians[i]] = false;
        }
        delete guardians;
        for (uint256 i = 0; i < list.length; i++) {
            if (list[i] == address(0)) revert ZeroAddress();
            if (isGuardian[list[i]]) revert InvalidGuardians("duplicate");
            isGuardian[list[i]] = true;
            guardians.push(list[i]);
        }
        guardianThreshold = threshold;
        attestationVotes = 0;
        vetoVotes = 0;
    }

    // ---------------------------------------------------------------- release
    /// @notice Reactive callback entry point. First argument is overwritten by
    ///         the proxy with the RSC address; both guards are required.
    /// @param observedDeadline_ Deadline the RSC observed; a heartbeat after
    ///        its cron tick invalidates the stale request.
    function release(address reactiveSender_, uint256 observedDeadline_)
        external
        onlyServiceProvider
        notReleased
        whenNotPaused
    {
        _checkReactiveSender(reactiveSender_);
        reactiveCallbacksReceived++;
        if (observedDeadline_ != deadline()) revert StaleDeadline(observedDeadline_, deadline());
        _release();
    }

    /// @notice Permissionless fallback if the RSC/callback path is down.
    ///         Only possible after deadline + grace, i.e. exactly when the
    ///         inheritance is due anyway.
    function triggerRelease() external notReleased whenNotPaused {
        _release();
    }

    function _release() internal {
        if (block.timestamp < graceEnd()) revert DeadlineNotReached(block.timestamp, graceEnd());
        released = true;
        uint256 totalEth = inheritanceBalance;
        inheritanceBalance = 0;
        emit Released(totalEth, block.timestamp);

        uint256 creditedEth;
        for (uint256 i = 0; i < beneficiaries.length; i++) {
            Beneficiary memory b = beneficiaries[i];
            uint256 share = (i == beneficiaries.length - 1)
                ? totalEth - creditedEth // last beneficiary absorbs rounding dust
                : (totalEth * b.bps) / BPS_TOTAL;
            creditedEth += share;
            if (share > 0) {
                claimableEth[b.account] += share;
                emit ClaimCredited(b.account, share);
            }
        }
        for (uint256 t = 0; t < heldTokens.length; t++) {
            address token = heldTokens[t];
            uint256 total = tokenBalance[token];
            if (total == 0) continue;
            tokenBalance[token] = 0;
            uint256 credited;
            for (uint256 i = 0; i < beneficiaries.length; i++) {
                Beneficiary memory b = beneficiaries[i];
                uint256 share = (i == beneficiaries.length - 1)
                    ? total - credited
                    : (total * b.bps) / BPS_TOTAL;
                credited += share;
                if (share > 0) {
                    claimableToken[b.account][token] += share;
                    emit TokenClaimCredited(b.account, token, share);
                }
            }
        }
    }

    // ----------------------------------------------------------------- claims
    /// @notice Pull-payment claim: beneficiary withdraws credited ETH.
    function claim() external nonReentrant { _claimEth(bytes32(0), false); }
    function claimWithKyc(bytes32 secret) external nonReentrant { _claimEth(secret, true); }
    function _claimEth(bytes32 secret, bool proofGiven) internal {
        _checkKyc(msg.sender, secret, proofGiven);
        uint256 amount = claimableEth[msg.sender];
        if (amount == 0) revert NothingToClaim();
        claimableEth[msg.sender] = 0;
        emit Claimed(msg.sender, amount);
        (bool ok,) = payable(msg.sender).call{value: amount}("");
        if (!ok) revert TransferFailed();
    }

    function claimToken(address token) external nonReentrant {
        _checkKyc(msg.sender, bytes32(0), false);
        uint256 amount = claimableToken[msg.sender][token];
        if (amount == 0) revert NothingToClaim();
        claimableToken[msg.sender][token] = 0;
        emit TokenClaimed(msg.sender, token, amount);
        if (!IERC20Minimal(token).transfer(msg.sender, amount)) revert TransferFailed();
    }

    /// @notice Claim ETH + every held token in one transaction.
    function claimAll() external nonReentrant { _claimAll(bytes32(0), false); }
    function claimAllWithKyc(bytes32 secret) external nonReentrant { _claimAll(secret, true); }
    function _claimAll(bytes32 secret, bool proofGiven) internal {
        _checkKyc(msg.sender, secret, proofGiven);
        uint256 ethAmount = claimableEth[msg.sender];
        bool any = ethAmount > 0;
        if (ethAmount > 0) {
            claimableEth[msg.sender] = 0;
            emit Claimed(msg.sender, ethAmount);
        }
        for (uint256 t = 0; t < heldTokens.length; t++) {
            address token = heldTokens[t];
            uint256 amount = claimableToken[msg.sender][token];
            if (amount == 0) continue;
            any = true;
            claimableToken[msg.sender][token] = 0;
            emit TokenClaimed(msg.sender, token, amount);
            if (!IERC20Minimal(token).transfer(msg.sender, amount)) revert TransferFailed();
        }
        if (!any) revert NothingToClaim();
        if (ethAmount > 0) {
            (bool ok,) = payable(msg.sender).call{value: ethAmount}("");
            if (!ok) revert TransferFailed();
        }
    }

    /// @notice Push fallback: anyone can deliver a beneficiary's ETH claim.
    ///         If the beneficiary reverts on receive, the claim stays intact.
    function pushTo(address beneficiary) external nonReentrant {
        if (kycClaimHash[beneficiary] != bytes32(0)) revert KycProofRequired();
        uint256 amount = claimableEth[beneficiary];
        if (amount == 0) revert NothingToClaim();
        claimableEth[beneficiary] = 0;
        (bool ok,) = payable(beneficiary).call{value: amount}("");
        // Revert rolls back the zeroing above: claim stays intact on failure.
        if (!ok) revert TransferFailed();
        emit Pushed(beneficiary, amount);
    }

    /// @notice Settle callback debt from the fee balance.
    function coverDebt() external {
        _coverDebt();
    }
}
