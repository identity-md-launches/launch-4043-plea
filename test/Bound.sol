// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

/// @dev Inclusive bounds without discarded fuzz inputs; already-valid inputs are preserved.
function bound(uint256 value, uint256 minimum, uint256 maximum) pure returns (uint256) {
    require(minimum <= maximum, "invalid test bounds");
    if (value >= minimum && value <= maximum) return value;
    // The full uint256 interval already returned above, so this width cannot overflow.
    return minimum + value % (maximum - minimum + 1);
}
