// SPDX-License-Identifier: MIT

pragma solidity 0.8.30;

import {SafeERC20} from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";

// @dev can only be used in contracts that aren't holding users' funds
abstract contract UseDust {
    using SafeERC20 for IERC20;

    // @notice arbitrary number to prevent transferring insignificant amounts of tokens
    uint private constant MIN_DUST = 100;

    function _sendDust(IERC20 _token, address _to) internal {
        uint balance = _token.balanceOf(address(this));

        // @dev using ">" instead of ">=" to save gas since the difference is negligible
        if (balance > MIN_DUST)
            _token.safeTransfer(_to, balance);
    }
}
