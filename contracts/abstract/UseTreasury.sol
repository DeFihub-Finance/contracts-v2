// SPDX-License-Identifier: MIT

pragma solidity 0.8.30;

import {OwnableUpgradeable} from "@openzeppelin/contracts-upgradeable/access/OwnableUpgradeable.sol";

abstract contract UseTreasury is OwnableUpgradeable {
    address public treasury;

    event TreasuryUpdated(address treasury);

    error InvalidZeroAddress();

    function setTreasury(address _treasury) external onlyOwner {
        _setTreasury(_treasury);
    }

    function _setTreasury(address _treasury) internal {
        if (_treasury == address(0))
            revert InvalidZeroAddress();

        treasury = _treasury;

        emit TreasuryUpdated(_treasury);
    }
}
