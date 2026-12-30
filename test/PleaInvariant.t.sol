// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {Plea} from "../src/Plea.sol";
import {vm} from "./Vm.sol";

/// @dev Use the model to generate valid calls, so any unexpected revert fails the run.
contract PleaHandler {
    Plea private immutable token;
    address[3] private actors;
    uint256[3] private balances;
    uint256[3][3] private limits;

    constructor() {
        actors = [address(this), address(0xA11CE), address(0xB0B)];
        token = new Plea();
        balances[0] = 1e27;
    }

    function send(uint8 source, uint8 destination, uint256 seed) external {
        uint256 from = source % 3;
        uint256 to = destination % 3;
        uint256 amount = seed % (balances[from] + 1);
        vm.prank(actors[from]);
        assert(token.transfer(actors[to], amount));
        balances[from] -= amount;
        balances[to] += amount;
    }

    function authorize(uint8 source, uint8 delegate, uint256 seed) external {
        uint256 owner = source % 3;
        uint256 spender = delegate % 3;
        uint256 limit = seed % 4 == 1 ? type(uint256).max : seed % (1e27 + 1);
        vm.prank(actors[owner]);
        assert(token.approve(actors[spender], limit));
        limits[owner][spender] = limit;
    }

    function spend(uint8 source, uint8 delegate, uint8 destination, uint256 seed) external {
        uint256 from = source % 3;
        uint256 spender = delegate % 3;
        uint256 to = destination % 3;
        uint256 limit = limits[from][spender];
        uint256 available = limit < balances[from] ? limit : balances[from];
        uint256 amount = seed % (available + 1);
        vm.prank(actors[spender]);
        assert(token.transferFrom(actors[from], actors[to], amount));
        if (limit != type(uint256).max) limits[from][spender] -= amount;
        balances[from] -= amount;
        balances[to] += amount;
    }

    function checkAccounting() external view {
        uint256 sum;
        for (uint256 i; i < actors.length; ++i) {
            uint256 actual = token.balanceOf(actors[i]);
            assert(actual == balances[i]);
            sum += actual;
            for (uint256 j; j < actors.length; ++j) {
                assert(token.allowance(actors[i], actors[j]) == limits[i][j]);
            }
        }
        assert(sum == 1e27);
        assert(token.totalSupply() == sum);
    }
}

contract PleaInvariantTest {
    PleaHandler private handler;

    function setUp() public {
        handler = new PleaHandler();
    }

    function targetContracts() external view returns (address[] memory targets) {
        targets = new address[](1);
        targets[0] = address(handler);
    }

    function invariant_SupplyBalancesAndAllowancesMatchModel() public view {
        handler.checkAccounting();
    }
}
