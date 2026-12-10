// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

import {IPayable} from "@reactive/src/interfaces/IPayable.sol";
import {ISystemContract} from "@reactive/src/interfaces/ISystemContract.sol";
import {IReactive} from "@reactive/src/interfaces/IReactive.sol";
import {AbstractReactive} from "@reactive/src/base/AbstractReactive.sol";
import {AbstractCallback} from "@reactive/src/base/AbstractCallback.sol";

/// @title AlertHub
/// @notice Destination-chain sink for fleet callbacks: guardian signals,
///         price/premium alerts, aggregated heartbeats. Frontends/indexers
///         read hub events; no funds ever touch the hub.
contract AlertHub is AbstractCallback {
    error NotOwner();
    error UnauthorizedSender(address sender);

    event Alert(address indexed reactiveSender, address indexed vault, uint8 kind, uint256 value, uint256 timestamp);
    event SenderSet(address indexed sender, bool authorized);

    // Alert kinds
    uint8 public constant KIND_GUARDIAN_ATTEST = 1;
    uint8 public constant KIND_GUARDIAN_VETO = 2;
    uint8 public constant KIND_PRICE_ALERT = 3;
    uint8 public constant KIND_HEARTBEAT_AGG = 4;
    uint8 public constant KIND_RELEASE_CANCELLED = 5;

    address public immutable owner;
    mapping(address => bool) public authorizedSenders;
    uint256 public totalAlerts;
    mapping(uint8 => uint256) public alertsByKind;
    mapping(address => uint256) public lastAlertAt;

    constructor(IPayable callbackProxy_, address primarySender_) AbstractCallback(callbackProxy_, primarySender_) {
        owner = msg.sender;
    }

    function setSender(address sender, bool authorized) external {
        if (msg.sender != owner) revert NotOwner();
        authorizedSenders[sender] = authorized;
        emit SenderSet(sender, authorized);
    }

    function receiveAlert(address reactiveSender_, address vault, uint8 kind, uint256 value)
        external
        onlyServiceProvider
    {
        if (reactiveSender_ != _CALLBACK_SENDER && !authorizedSenders[reactiveSender_]) {
            revert UnauthorizedSender(reactiveSender_);
        }
        totalAlerts++;
        alertsByKind[kind]++;
        lastAlertAt[vault] = block.timestamp;
        emit Alert(reactiveSender_, vault, kind, value, block.timestamp);
    }

    function coverDebt() external {
        _coverDebt();
    }
}

/// @dev Shared fleet base: counters + callback helper.
abstract contract FleetBase is AbstractReactive {
    error NotOwner(address caller);
    error ZeroAddress();

    address public immutable owner;
    uint256 public immutable destinationChainId;
    address public alertHub;
    uint256 public reactions; // reactive txs processed
    uint256 public callbacksRequested;
    bool public paused;

    modifier onlyOwner() {
        if (msg.sender != owner) revert NotOwner(msg.sender);
        _;
    }

    constructor(uint256 destinationChainId_, address alertHub_) payable {
        owner = msg.sender;
        destinationChainId = destinationChainId_;
        alertHub = alertHub_;
    }

    function setAlertHub(address hub) external onlyOwner {
        alertHub = hub;
    }

    function setPaused(bool paused_) external onlyOwner {
        paused = paused_;
    }

    function coverDebt() external {
        _coverDebt();
    }

    function withdrawSurplus(uint256 amount) external onlyOwner {
        (bool ok,) = payable(owner).call{value: amount}("");
        require(ok, "transfer failed");
    }

    function _alert(address vault, uint8 kind, uint256 value) internal {
        if (alertHub == address(0)) return;
        callbacksRequested++;
        bytes memory payload =
            abi.encodeWithSignature("receiveAlert(address,address,uint8,uint256)", address(0), vault, kind, value);
        SYSTEM.requestCallbackV_1_0(
            ISystemContract.CallbackConfiguration_V_1_0({
                chainId: destinationChainId,
                recipient: alertHub,
                gasLimit: 300_000,
                payload: payload
            })
        );
    }
}

/// @title GuardianMirrorReactive
/// @notice Mirrors guardian attest/veto signals from every watched vault and
///         relays them to the AlertHub, so beneficiaries/guardians get an
///         on-chain signal trail without polling.
contract GuardianMirrorReactive is FleetBase {
    event VaultWatched(address indexed vault);
    event SignalMirrored(address indexed vault, uint8 kind, uint256 votes);

    uint256 internal constant ATTEST_TOPIC0 = uint256(keccak256("GuardianAttested(address,uint256,uint256)"));
    uint256 internal constant VETO_TOPIC0 = uint256(keccak256("GuardianVetoed(address,uint256,uint256)"));
    uint256 internal constant CANCELLED_TOPIC0 =
        uint256(keccak256("ReleaseCancelled(address,uint256,uint256,uint256)"));

    mapping(address => bool) public watched;
    mapping(address => uint256) public attestSignals;
    mapping(address => uint256) public vetoSignals;

    constructor(uint256 destinationChainId_, address alertHub_) payable FleetBase(destinationChainId_, alertHub_) {}

    function watchVault(address vault) external onlyOwner {
        if (vault == address(0)) revert ZeroAddress();
        watched[vault] = true;
        SYSTEM.subscribe(destinationChainId, vault, ATTEST_TOPIC0, REACTIVE_IGNORE, REACTIVE_IGNORE, REACTIVE_IGNORE);
        SYSTEM.subscribe(destinationChainId, vault, VETO_TOPIC0, REACTIVE_IGNORE, REACTIVE_IGNORE, REACTIVE_IGNORE);
        SYSTEM.subscribe(destinationChainId, vault, CANCELLED_TOPIC0, REACTIVE_IGNORE, REACTIVE_IGNORE, REACTIVE_IGNORE);
        emit VaultWatched(vault);
    }

    function react(LogRecord calldata log_) external onlySystem {
        if (paused || log_.chainId != destinationChainId || !watched[log_.contractAddress]) return;
        reactions++;
        if (log_.topic0 == ATTEST_TOPIC0) {
            attestSignals[log_.contractAddress]++;
            (uint256 votes,) = abi.decode(log_.data, (uint256, uint256));
            emit SignalMirrored(log_.contractAddress, 1, votes);
            _alert(log_.contractAddress, 1, votes);
        } else if (log_.topic0 == VETO_TOPIC0) {
            vetoSignals[log_.contractAddress]++;
            (uint256 votes,) = abi.decode(log_.data, (uint256, uint256));
            emit SignalMirrored(log_.contractAddress, 2, votes);
            _alert(log_.contractAddress, 2, votes);
        } else if (log_.topic0 == CANCELLED_TOPIC0) {
            emit SignalMirrored(log_.contractAddress, 5, 0);
            _alert(log_.contractAddress, 5, 0);
        }
    }
}

/// @title ActivityDetectorReactive
/// @notice Cross-chain owner-activity detector: subscribes to owner activity
///         contracts on Base / Arbitrum / Ethereum (any origin chain) and
///         delivers reactiveHeartbeat callbacks to the owner's vault.
///         "Alive on any chain = alive everywhere."
contract ActivityDetectorReactive is FleetBase {
    event SourceWatched(uint256 indexed chainId, address indexed source, address indexed vault);
    event ActivityDetected(uint256 indexed chainId, address indexed source, address indexed vault);

    mapping(bytes32 => address) public vaultOfSource; // keccak(chainId, source) -> vault
    mapping(address => uint256) public heartbeatsDelivered;

    constructor(uint256 destinationChainId_, address alertHub_) payable FleetBase(destinationChainId_, alertHub_) {}

    function watchSource(uint256 chainId, address source, address vault) external onlyOwner {
        if (source == address(0) || vault == address(0)) revert ZeroAddress();
        vaultOfSource[keccak256(abi.encode(chainId, source))] = vault;
        // Any event from the source contract counts as activity.
        SYSTEM.subscribe(chainId, source, REACTIVE_IGNORE, REACTIVE_IGNORE, REACTIVE_IGNORE, REACTIVE_IGNORE);
        emit SourceWatched(chainId, source, vault);
    }

    function react(LogRecord calldata log_) external onlySystem {
        if (paused) return;
        address vault = vaultOfSource[keccak256(abi.encode(log_.chainId, log_.contractAddress))];
        if (vault == address(0)) return;
        reactions++;
        heartbeatsDelivered[vault]++;
        emit ActivityDetected(log_.chainId, log_.contractAddress, vault);
        callbacksRequested++;
        bytes memory payload = abi.encodeWithSignature("reactiveHeartbeat(address)", address(0));
        SYSTEM.requestCallbackV_1_0(
            ISystemContract.CallbackConfiguration_V_1_0({
                chainId: destinationChainId,
                recipient: vault,
                gasLimit: 300_000,
                payload: payload
            })
        );
    }
}

/// @title PriceWatcherReactive
/// @notice Watches Chainlink AnswerUpdated events for tokenized-stock feeds;
///         when price moves beyond a configured band vs reference (premium
///         blowout / crash), fires an alert callback to the AlertHub.
///         Rebalance execution is intentionally alert-only in v2 (no custody).
contract PriceWatcherReactive is FleetBase {
    event FeedWatched(address indexed feed, address indexed vault, uint256 refPrice8, uint256 bandBps);
    event PriceAlert(address indexed feed, uint256 price8, uint256 deviationBps);

    // Chainlink AnswerUpdated(int256 indexed current, uint256 indexed roundId, uint256 updatedAt)
    uint256 internal constant ANSWER_UPDATED_TOPIC0 =
        uint256(keccak256("AnswerUpdated(int256,uint256,uint256)"));

    struct FeedConfig {
        address vault;
        uint256 refPrice8;
        uint256 bandBps;
        uint256 lastPrice8;
        bool watched;
    }

    mapping(address => FeedConfig) public feeds;
    uint256 public alertsFired;

    constructor(uint256 destinationChainId_, address alertHub_) payable FleetBase(destinationChainId_, alertHub_) {}

    function watchFeed(address feed, address vault, uint256 refPrice8, uint256 bandBps) external onlyOwner {
        if (feed == address(0)) revert ZeroAddress();
        feeds[feed] = FeedConfig(vault, refPrice8, bandBps, 0, true);
        SYSTEM.subscribe(destinationChainId, feed, ANSWER_UPDATED_TOPIC0, REACTIVE_IGNORE, REACTIVE_IGNORE, REACTIVE_IGNORE);
        emit FeedWatched(feed, vault, refPrice8, bandBps);
    }

    function react(LogRecord calldata log_) external onlySystem {
        if (paused || log_.chainId != destinationChainId) return;
        FeedConfig storage cfg = feeds[log_.contractAddress];
        if (!cfg.watched || log_.topic0 != ANSWER_UPDATED_TOPIC0) return;
        reactions++;
        int256 current = int256(log_.topic1); // indexed answer
        if (current <= 0) return;
        uint256 price8 = uint256(current);
        cfg.lastPrice8 = price8;
        uint256 diff = price8 > cfg.refPrice8 ? price8 - cfg.refPrice8 : cfg.refPrice8 - price8;
        uint256 deviationBps = (diff * 10_000) / cfg.refPrice8;
        if (deviationBps >= cfg.bandBps) {
            alertsFired++;
            emit PriceAlert(log_.contractAddress, price8, deviationBps);
            _alert(cfg.vault, 3, deviationBps);
        }
    }
}

/// @title HeartbeatAggregatorReactive
/// @notice Aggregates heartbeat events across all of an owner's vaults/chains
///         into a single liveness signal relayed to the AlertHub; indexers
///         and family dashboards read one stream instead of N vaults.
contract HeartbeatAggregatorReactive is FleetBase {
    event VaultWatched(address indexed vault, address indexed owner_);
    event HeartbeatAggregated(address indexed vault, uint256 totalForOwner);

    uint256 internal constant HEARTBEAT_TOPIC0 = uint256(keccak256("Heartbeat(address,uint256,uint256,uint256)"));

    mapping(address => address) public ownerOfVault;
    mapping(address => uint256) public heartbeatsByOwner;
    mapping(address => uint256) public lastHeartbeatAt;

    constructor(uint256 destinationChainId_, address alertHub_) payable FleetBase(destinationChainId_, alertHub_) {}

    function watchVault(address vault, address owner_) external onlyOwner {
        if (vault == address(0)) revert ZeroAddress();
        ownerOfVault[vault] = owner_;
        SYSTEM.subscribe(destinationChainId, vault, HEARTBEAT_TOPIC0, REACTIVE_IGNORE, REACTIVE_IGNORE, REACTIVE_IGNORE);
        emit VaultWatched(vault, owner_);
    }

    function react(LogRecord calldata log_) external onlySystem {
        if (paused || log_.chainId != destinationChainId) return;
        address owner_ = ownerOfVault[log_.contractAddress];
        if (owner_ == address(0) || log_.topic0 != HEARTBEAT_TOPIC0) return;
        reactions++;
        heartbeatsByOwner[owner_]++;
        lastHeartbeatAt[owner_] = block.timestamp;
        emit HeartbeatAggregated(log_.contractAddress, heartbeatsByOwner[owner_]);
        _alert(log_.contractAddress, 4, heartbeatsByOwner[owner_]);
    }
}
