// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

import {ISystemContract} from "@reactive/src/interfaces/ISystemContract.sol";
import {IReactive} from "@reactive/src/interfaces/IReactive.sol";
import {AbstractReactive} from "@reactive/src/base/AbstractReactive.sol";

/// @title InheritanceReactiveV2
/// @notice Multi-vault Reactive Smart Contract for AfterSignal v2.
/// @dev One RSC watches many vaults (factory-created) on a destination chain:
///      subscribes to each vault's liveness events + Reactive CRON ticks,
///      mirrors (deadline, graceEnd) per vault, and requests a release
///      callback once deadline + grace expire in silence. Heartbeats,
///      guardian quorum and guardian vetoes move the mirrored deadline and
///      cancel pending requests. No off-chain keeper.
///
///      Cross-chain activity design: additional origin chains can be watched
///      by subscribing to the owner's activity contracts there and treating
///      their events as heartbeats (see watchActivitySource); the vault-side
///      hookHeartbeat() is the destination-chain equivalent.
contract InheritanceReactiveV2 is AbstractReactive {
    error NotOwner(address caller);
    error ZeroAddress();
    error VaultAlreadyWatched(address vault);
    error VaultNotWatched(address vault);
    error TooManyVaults();

    event VaultWatched(address indexed vault, uint256 deadline, uint256 graceEnd);
    event VaultUnwatched(address indexed vault);
    event DeadlineMirrored(address indexed vault, uint256 deadline, uint256 graceEnd);
    event ReleaseRequested(address indexed vault, uint256 deadline, uint256 timestamp);
    event ReleaseCancelled(address indexed vault, uint256 newDeadline);
    event ActivitySourceWatched(uint256 indexed chainId, address indexed source, address indexed vault);
    event PausedChanged(bool paused);

    address internal constant LEGACY_SYSTEM = 0x0000000000000000000000000000000000fffFfF;
    uint256 internal constant CRON100_TOPIC0 =
        0xb49937fb8970e19fd46d48f7e3fb00d659deac0347f79cd7cb542f0fc1503c70;

    // Vault v2 event topics. Liveness events end with (timestamp, deadline, graceEnd).
    uint256 internal constant HEARTBEAT_TOPIC0 = uint256(keccak256("Heartbeat(address,uint256,uint256,uint256)"));
    uint256 internal constant DEPOSITED_TOPIC0 = uint256(keccak256("Deposited(uint256,uint256,uint256,uint256)"));
    uint256 internal constant TOKEN_DEPOSITED_TOPIC0 =
        uint256(keccak256("TokenDeposited(address,uint256,uint256,uint256,uint256)"));
    uint256 internal constant WITHDRAWN_TOPIC0 = uint256(keccak256("Withdrawn(uint256,uint256,uint256,uint256)"));
    uint256 internal constant CONFIGURED_TOPIC0 =
        uint256(keccak256("Configured(uint256,uint256,uint256,uint256,uint256)"));
    uint256 internal constant RELEASE_CANCELLED_TOPIC0 =
        uint256(keccak256("ReleaseCancelled(address,uint256,uint256,uint256)"));
    uint256 internal constant RELEASED_TOPIC0 = uint256(keccak256("Released(uint256,uint256)"));

    uint64 internal constant CALLBACK_GAS_LIMIT = 800_000;
    uint256 public constant MAX_VAULTS = 100;

    struct VaultState {
        uint256 deadline;
        uint256 graceEnd;
        bool releaseRequested;
        bool released;
        bool watched;
    }

    address public immutable owner;
    uint256 public immutable destinationChainId;
    bool public paused;
    uint256 public reactions;
    uint256 public callbacksRequested;

    address[] public vaultList;
    mapping(address => VaultState) public vaults;
    /// @notice Cross-chain activity source -> vault it heartbeats.
    mapping(bytes32 => address) public activityVault; // keccak(chainId, source) -> vault

    modifier onlyOwner() {
        if (msg.sender != owner) revert NotOwner(msg.sender);
        _;
    }

    constructor(uint256 destinationChainId_) payable {
        owner = msg.sender;
        destinationChainId = destinationChainId_;
        SYSTEM.subscribe(block.chainid, LEGACY_SYSTEM, CRON100_TOPIC0, REACTIVE_IGNORE, REACTIVE_IGNORE, REACTIVE_IGNORE);
    }

    /// @notice Start watching a vault with its current deadline/graceEnd.
    function watchVault(address vault, uint256 deadline_, uint256 graceEnd_) external onlyOwner {
        if (vault == address(0)) revert ZeroAddress();
        if (vaults[vault].watched) revert VaultAlreadyWatched(vault);
        if (vaultList.length >= MAX_VAULTS) revert TooManyVaults();
        vaults[vault] = VaultState(deadline_, graceEnd_, false, false, true);
        vaultList.push(vault);
        _subscribeVault(vault);
        emit VaultWatched(vault, deadline_, graceEnd_);
    }

    function unwatchVault(address vault) external onlyOwner {
        if (!vaults[vault].watched) revert VaultNotWatched(vault);
        _unsubscribeVault(vault);
        delete vaults[vault];
        for (uint256 i = 0; i < vaultList.length; i++) {
            if (vaultList[i] == vault) {
                vaultList[i] = vaultList[vaultList.length - 1];
                vaultList.pop();
                break;
            }
        }
        emit VaultUnwatched(vault);
    }

    /// @notice Watch an activity contract on another chain: any event from it
    ///         is treated as owner liveness for `vault` (extends mirror by
    ///         the vault's known inactivity+grace span).
    function watchActivitySource(uint256 chainId, address source, address vault) external onlyOwner {
        if (source == address(0) || !vaults[vault].watched) revert VaultNotWatched(vault);
        activityVault[keccak256(abi.encode(chainId, source))] = vault;
        SYSTEM.subscribe(chainId, source, REACTIVE_IGNORE, REACTIVE_IGNORE, REACTIVE_IGNORE, REACTIVE_IGNORE);
        emit ActivitySourceWatched(chainId, source, vault);
    }

    function resetReleaseRequest(address vault) external onlyOwner {
        vaults[vault].releaseRequested = false;
    }

    function setPaused(bool paused_) external onlyOwner {
        if (paused_ == paused) return;
        paused = paused_;
        if (paused_) {
            SYSTEM.unsubscribe(block.chainid, LEGACY_SYSTEM, CRON100_TOPIC0, REACTIVE_IGNORE, REACTIVE_IGNORE, REACTIVE_IGNORE);
        } else {
            _coverDebt();
            SYSTEM.subscribe(block.chainid, LEGACY_SYSTEM, CRON100_TOPIC0, REACTIVE_IGNORE, REACTIVE_IGNORE, REACTIVE_IGNORE);
        }
        emit PausedChanged(paused_);
    }

    function coverDebt() external {
        _coverDebt();
    }

    function withdrawSurplus(uint256 amount) external onlyOwner {
        (bool ok,) = payable(owner).call{value: amount}("");
        require(ok, "transfer failed");
    }

    function vaultCount() external view returns (uint256) {
        return vaultList.length;
    }

    /// @inheritdoc IReactive
    function react(LogRecord calldata log_) external onlySystem {
        if (paused) return;
        reactions++;

        if (log_.topic0 == CRON100_TOPIC0 && log_.contractAddress == LEGACY_SYSTEM) {
            _checkAllDeadlines();
            return;
        }

        // Cross-chain activity heartbeat.
        address activityTarget = activityVault[keccak256(abi.encode(log_.chainId, log_.contractAddress))];
        if (activityTarget != address(0) && log_.chainId != destinationChainId) {
            VaultState storage av = vaults[activityTarget];
            if (av.watched && !av.released) {
                uint256 span = av.graceEnd > av.deadline ? av.graceEnd - av.deadline : 0;
                // Extend deadline by at least the grace span from now; exact
                // resync happens on the next vault liveness event.
                uint256 newDeadline = block.timestamp + span + 1 days;
                if (newDeadline > av.deadline) {
                    av.deadline = newDeadline;
                    av.graceEnd = newDeadline + span;
                    av.releaseRequested = false;
                    emit DeadlineMirrored(activityTarget, av.deadline, av.graceEnd);
                }
            }
            return;
        }

        if (log_.chainId != destinationChainId) return;
        VaultState storage v = vaults[log_.contractAddress];
        if (!v.watched || v.released) return;

        if (log_.topic0 == RELEASED_TOPIC0) {
            v.released = true;
            return;
        }
        if (_isLivenessTopic(log_.topic0)) {
            (uint256 dl, uint256 ge) = _decodeDeadlineGrace(log_.data);
            if (dl > v.deadline) {
                bool hadPending = v.releaseRequested;
                v.deadline = dl;
                v.graceEnd = ge;
                v.releaseRequested = false;
                emit DeadlineMirrored(log_.contractAddress, dl, ge);
                if (hadPending || log_.topic0 == RELEASE_CANCELLED_TOPIC0) {
                    emit ReleaseCancelled(log_.contractAddress, dl);
                }
            }
        }
    }

    function _checkAllDeadlines() internal {
        for (uint256 i = 0; i < vaultList.length; i++) {
            address vault = vaultList[i];
            VaultState storage v = vaults[vault];
            if (!v.watched || v.released || v.releaseRequested || v.graceEnd == 0) continue;
            if (block.timestamp < v.graceEnd) continue;
            v.releaseRequested = true;
            callbacksRequested++;
            bytes memory payload = abi.encodeWithSignature("release(address,uint256)", address(0), v.deadline);
            SYSTEM.requestCallbackV_1_0(
                ISystemContract.CallbackConfiguration_V_1_0({
                    chainId: destinationChainId,
                    recipient: vault,
                    gasLimit: CALLBACK_GAS_LIMIT,
                    payload: payload
                })
            );
            emit ReleaseRequested(vault, v.deadline, block.timestamp);
        }
    }

    function _isLivenessTopic(uint256 topic0) internal pure returns (bool) {
        return topic0 == HEARTBEAT_TOPIC0 || topic0 == DEPOSITED_TOPIC0 || topic0 == TOKEN_DEPOSITED_TOPIC0
            || topic0 == WITHDRAWN_TOPIC0 || topic0 == CONFIGURED_TOPIC0 || topic0 == RELEASE_CANCELLED_TOPIC0;
    }

    /// @dev Liveness events end with (timestamp, deadline, graceEnd); decode tail.
    function _decodeDeadlineGrace(bytes calldata data) internal pure returns (uint256 dl, uint256 ge) {
        uint256 len = data.length;
        require(len >= 96, "short data");
        dl = uint256(bytes32(data[len - 64:len - 32]));
        ge = uint256(bytes32(data[len - 32:len]));
    }

    function _topics() internal pure returns (uint256[7] memory) {
        return [
            HEARTBEAT_TOPIC0,
            DEPOSITED_TOPIC0,
            TOKEN_DEPOSITED_TOPIC0,
            WITHDRAWN_TOPIC0,
            CONFIGURED_TOPIC0,
            RELEASE_CANCELLED_TOPIC0,
            RELEASED_TOPIC0
        ];
    }

    function _subscribeVault(address vault) internal {
        uint256[7] memory topics = _topics();
        for (uint256 i = 0; i < topics.length; i++) {
            SYSTEM.subscribe(destinationChainId, vault, topics[i], REACTIVE_IGNORE, REACTIVE_IGNORE, REACTIVE_IGNORE);
        }
    }

    function _unsubscribeVault(address vault) internal {
        uint256[7] memory topics = _topics();
        for (uint256 i = 0; i < topics.length; i++) {
            SYSTEM.unsubscribe(destinationChainId, vault, topics[i], REACTIVE_IGNORE, REACTIVE_IGNORE, REACTIVE_IGNORE);
        }
    }
}
