// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

interface IVaultHook {
    function hookHeartbeat() external;
    function guardianAttestAlive() external;
}

interface IMockFeed {
    function setAnswer(int256 answer) external;
}

/// @title ActivityEmitter
/// @notice Batch activity engine for AfterSignal demo/load testing.
/// @dev One origin transaction fans out to N legitimate protocol events:
///      - batchHeartbeat: this contract is an authorized activity hook on
///        demo vaults; each vault emits Heartbeat -> DeadlineWatcher +
///        HeartbeatAggregator react on Reactive Lasna (2 reactive txs/vault).
///      - batchAttest: this contract sits as a guardian on demo vaults;
///        each vault emits GuardianAttested -> GuardianMirror reacts +
///        AlertHub callback.
///      - batchPriceUpdate: mock feeds emit AnswerUpdated -> PriceWatcher
///        reacts (+ AlertHub callback beyond band).
///      This is a documented load test / live-activity generator for testnet
///      demos. It is NOT organic user activity and must never be presented
///      as such. Mainnet use requires explicit funding decisions (real REACT
///      callback costs) — see docs/LOAD_TEST.md.
contract ActivityEmitter {
    error NotOwner();
    error LengthMismatch();

    event BatchHeartbeat(uint256 vaultCount, uint256 batchId, uint256 timestamp);
    event BatchAttest(uint256 vaultCount, uint256 batchId, uint256 timestamp);
    event BatchPriceUpdate(uint256 feedCount, uint256 batchId, uint256 timestamp);

    address public immutable owner;
    uint256 public batchId;
    uint256 public totalBatches;
    uint256 public totalEventsEmitted; // origin events expected from batches

    constructor() {
        owner = msg.sender;
    }

    modifier onlyOwner() {
        if (msg.sender != owner) revert NotOwner();
        _;
    }

    /// @notice Heartbeat N demo vaults in one tx. Emitter must be an
    ///         authorized hook on each vault (vault.setHook(emitter, true)).
    function batchHeartbeat(address[] calldata vaults) external onlyOwner {
        for (uint256 i = 0; i < vaults.length; i++) {
            IVaultHook(vaults[i]).hookHeartbeat();
        }
        batchId++;
        totalBatches++;
        totalEventsEmitted += vaults.length;
        emit BatchHeartbeat(vaults.length, batchId, block.timestamp);
    }

    /// @notice Guardian-attest N demo vaults in one tx. Emitter must be a
    ///         guardian on each vault.
    function batchAttest(address[] calldata vaults) external onlyOwner {
        for (uint256 i = 0; i < vaults.length; i++) {
            IVaultHook(vaults[i]).guardianAttestAlive();
        }
        batchId++;
        totalBatches++;
        totalEventsEmitted += vaults.length;
        emit BatchAttest(vaults.length, batchId, block.timestamp);
    }

    /// @notice Update N mock price feeds in one tx (AnswerUpdated events).
    function batchPriceUpdate(address[] calldata feeds, int256[] calldata answers) external onlyOwner {
        if (feeds.length != answers.length) revert LengthMismatch();
        for (uint256 i = 0; i < feeds.length; i++) {
            IMockFeed(feeds[i]).setAnswer(answers[i]);
        }
        batchId++;
        totalBatches++;
        totalEventsEmitted += feeds.length;
        emit BatchPriceUpdate(feeds.length, batchId, block.timestamp);
    }

    /// @notice Combined mega-batch: heartbeats + attestations + prices.
    function megaBatch(
        address[] calldata vaults,
        address[] calldata feeds,
        int256[] calldata answers
    ) external onlyOwner {
        if (feeds.length != answers.length) revert LengthMismatch();
        for (uint256 i = 0; i < vaults.length; i++) {
            IVaultHook(vaults[i]).hookHeartbeat();
            IVaultHook(vaults[i]).guardianAttestAlive();
        }
        for (uint256 i = 0; i < feeds.length; i++) {
            IMockFeed(feeds[i]).setAnswer(answers[i]);
        }
        batchId++;
        totalBatches++;
        totalEventsEmitted += vaults.length * 2 + feeds.length;
        emit BatchHeartbeat(vaults.length, batchId, block.timestamp);
        emit BatchAttest(vaults.length, batchId, block.timestamp);
        emit BatchPriceUpdate(feeds.length, batchId, block.timestamp);
    }
}
