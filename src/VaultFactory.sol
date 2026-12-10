// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

import {IPayable} from "@reactive/src/interfaces/IPayable.sol";
import {AfterSignalVaultV2} from "./AfterSignalVaultV2.sol";

/// @title VaultFactory
/// @notice CREATE2 factory + registry for per-user AfterSignal vaults.
/// @dev Deterministic addresses let the RSC/frontend predict a vault before
///      deployment. Optional creation fee funds callback operations; fee is
///      capped and withdrawable only by the protocol owner. The factory holds
///      no user inheritance funds.
contract VaultFactory {
    error NotOwner();
    error FeeTooHigh(uint256 fee, uint256 cap);
    error InsufficientFee(uint256 sent, uint256 required);
    error ZeroAddress();

    event VaultCreated(address indexed owner, address indexed vault, bytes32 salt, uint256 feePaid);
    event CreationFeeSet(uint256 fee);
    event FeesWithdrawn(address indexed to, uint256 amount);
    event CallbackConfigSet(address callbackProxy, address reactiveContract);

    uint256 public constant MAX_CREATION_FEE = 0.05 ether;

    address public immutable owner;
    IPayable public callbackProxy;
    address public reactiveContract;
    uint256 public creationFee;

    address[] public allVaults;
    mapping(address => address[]) private _vaultsOf;
    mapping(address => bool) public isVault;
    mapping(address => address) public vaultOwner;

    constructor(IPayable callbackProxy_, address reactiveContract_, uint256 creationFee_) {
        if (address(callbackProxy_) == address(0) || reactiveContract_ == address(0)) revert ZeroAddress();
        if (creationFee_ > MAX_CREATION_FEE) revert FeeTooHigh(creationFee_, MAX_CREATION_FEE);
        owner = msg.sender;
        callbackProxy = callbackProxy_;
        reactiveContract = reactiveContract_;
        creationFee = creationFee_;
    }

    modifier onlyOwner() {
        if (msg.sender != owner) revert NotOwner();
        _;
    }

    struct VaultParams {
        AfterSignalVaultV2.Beneficiary[] beneficiaries;
        address[] guardians;
        uint256 guardianThreshold;
        uint256 inactivityPeriod;
        uint256 gracePeriod;
        uint256 configTimelock;
        bytes32 salt;
    }

    /// @notice Create a vault for msg.sender. msg.value covers creationFee;
    ///         any excess is forwarded to the vault as callback-fee funding.
    function createVault(VaultParams calldata p) external payable returns (address vault) {
        if (msg.value < creationFee) revert InsufficientFee(msg.value, creationFee);
        bytes32 salt = keccak256(abi.encode(msg.sender, p.salt));
        AfterSignalVaultV2 v = new AfterSignalVaultV2{salt: salt, value: msg.value - creationFee}(
            msg.sender,
            callbackProxy,
            reactiveContract,
            p.beneficiaries,
            p.guardians,
            p.guardianThreshold,
            p.inactivityPeriod,
            p.gracePeriod,
            p.configTimelock
        );
        vault = address(v);
        allVaults.push(vault);
        _vaultsOf[msg.sender].push(vault);
        isVault[vault] = true;
        vaultOwner[vault] = msg.sender;
        emit VaultCreated(msg.sender, vault, p.salt, creationFee);
    }

    /// @notice Predict the CREATE2 address for a user + params + salt.
    function predictVault(address user, VaultParams calldata p) external view returns (address) {
        bytes32 salt = keccak256(abi.encode(user, p.salt));
        bytes memory initCode = abi.encodePacked(
            type(AfterSignalVaultV2).creationCode,
            abi.encode(
                user,
                callbackProxy,
                reactiveContract,
                p.beneficiaries,
                p.guardians,
                p.guardianThreshold,
                p.inactivityPeriod,
                p.gracePeriod,
                p.configTimelock
            )
        );
        bytes32 hash = keccak256(abi.encodePacked(bytes1(0xff), address(this), salt, keccak256(initCode)));
        return address(uint160(uint256(hash)));
    }

    function vaultCount() external view returns (uint256) {
        return allVaults.length;
    }

    function vaultsOf(address user) external view returns (address[] memory) {
        return _vaultsOf[user];
    }

    function setCreationFee(uint256 fee) external onlyOwner {
        if (fee > MAX_CREATION_FEE) revert FeeTooHigh(fee, MAX_CREATION_FEE);
        creationFee = fee;
        emit CreationFeeSet(fee);
    }

    function setCallbackConfig(IPayable callbackProxy_, address reactiveContract_) external onlyOwner {
        if (address(callbackProxy_) == address(0) || reactiveContract_ == address(0)) revert ZeroAddress();
        callbackProxy = callbackProxy_;
        reactiveContract = reactiveContract_;
        emit CallbackConfigSet(address(callbackProxy_), reactiveContract_);
    }

    function withdrawFees(address to) external onlyOwner {
        if (to == address(0)) revert ZeroAddress();
        uint256 amount = address(this).balance;
        (bool ok,) = payable(to).call{value: amount}("");
        require(ok, "transfer failed");
        emit FeesWithdrawn(to, amount);
    }
}
