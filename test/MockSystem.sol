// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

import {ISystemContract} from "@reactive/src/interfaces/ISystemContract.sol";

/// @dev Stand-in for Reactive system contract / callback proxy, etched at 0x8888...
contract MockSystem {
    uint256 public subscribeCalls;
    uint256 public unsubscribeCalls;
    uint256 public callbackCalls;
    uint256 public lastCallbackChainId;
    address public lastCallbackRecipient;
    bytes public lastCallbackPayload;

    function subscribe(uint256, address, uint256, uint256, uint256, uint256) external {
        subscribeCalls++;
    }

    function unsubscribe(uint256, address, uint256, uint256, uint256, uint256) external {
        unsubscribeCalls++;
    }

    function requestCallbackV_1_0(ISystemContract.CallbackConfiguration_V_1_0 memory config_) external {
        callbackCalls++;
        lastCallbackChainId = config_.chainId;
        lastCallbackRecipient = config_.recipient;
        lastCallbackPayload = config_.payload;
    }

    function debt(address) external pure returns (uint256) {
        return 0;
    }

    receive() external payable {}
}

/// @dev Beneficiary that reverts on ETH receive (griefing test).
contract RevertingReceiver {
    receive() external payable {
        revert("no eth");
    }
}

/// @dev Beneficiary that tries to reenter claim().
contract ReentrantClaimer {
    address public vault;
    bool public tried;

    function setVault(address v) external {
        vault = v;
    }

    function claim() external {
        (bool ok,) = vault.call(abi.encodeWithSignature("claim()"));
        require(ok, "claim failed");
    }

    receive() external payable {
        if (!tried) {
            tried = true;
            (bool ok,) = vault.call(abi.encodeWithSignature("claim()"));
            ok; // inner call must fail (guard / zero balance); swallow
        }
    }
}
