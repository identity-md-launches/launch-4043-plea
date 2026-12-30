// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {Plea} from "../src/Plea.sol";
import {vm} from "./Vm.sol";
import {bound} from "./Bound.sol";

/// @dev The model generates valid calls and explicit failures. Unexpected outcomes fail the run.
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
        uint256 amount = _edgeAmount(seed, balances[from]);
        vm.expectEmit(true, true, false, true, address(token));
        emit Plea.Transfer(actors[from], actors[to], amount);
        vm.prank(actors[from]);
        assert(token.transfer(actors[to], amount));
        balances[from] -= amount;
        balances[to] += amount;
    }

    function authorize(uint8 source, uint8 delegate, uint256 seed) external {
        uint256 owner = source % 3;
        uint256 spender = delegate % 3;
        uint256 mode = seed % 6;
        uint256 limit;
        if (mode == 0) limit = 0;
        else if (mode == 1) limit = type(uint256).max;
        else if (mode == 2) limit = type(uint256).max - 1;
        else if (mode == 3) limit = 1;
        else if (mode == 4) limit = bound(seed, 0, 1e27);
        else limit = seed;
        vm.expectEmit(true, true, false, true, address(token));
        emit Plea.Approval(actors[owner], actors[spender], limit);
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
        uint256 amount = _edgeAmount(seed, available);
        vm.expectEmit(true, true, false, true, address(token));
        emit Plea.Transfer(actors[from], actors[to], amount);
        vm.prank(actors[spender]);
        assert(token.transferFrom(actors[from], actors[to], amount));
        if (limit != type(uint256).max) limits[from][spender] -= amount;
        balances[from] -= amount;
        balances[to] += amount;
    }

    /// @dev Full-balance and one-unit round trips must stay live and cannot extract value.
    function roundTrip(uint8 source, uint8 destination, uint256 seed) external {
        uint256 from = source % 3;
        uint256 to = (from + 1 + destination % 2) % 3;
        uint256 amount = _edgeAmount(seed, balances[from]);
        vm.prank(actors[from]);
        assert(token.transfer(actors[to], amount));
        assert(token.balanceOf(actors[from]) == balances[from] - amount);
        assert(token.balanceOf(actors[to]) == balances[to] + amount);
        vm.prank(actors[to]);
        assert(token.transfer(actors[from], amount));
        // The ghost balances are deliberately unchanged by this inverse pair.
        assert(token.balanceOf(actors[from]) == balances[from]);
        assert(token.balanceOf(actors[to]) == balances[to]);
    }

    function revoke(uint8 source, uint8 delegate) external {
        uint256 owner = source % 3;
        uint256 spender = delegate % 3;
        vm.prank(actors[owner]);
        assert(token.approve(actors[spender], 0));
        limits[owner][spender] = 0;
        _mustRevert(
            actors[spender],
            abi.encodeCall(token.transferFrom, (actors[owner], actors[spender], 1)),
            abi.encodeWithSelector(Plea.ERC20InsufficientAllowance.selector, actors[spender], 0, 1)
        );
    }

    /// @dev Approval cannot authorize an overdraft, including a delegated self-transfer.
    function rejectOverdraw(uint8 source, uint8 destination, uint256 seed, bool delegated) external {
        uint256 from = source % 3;
        uint256 to = destination % 3;
        uint256 amount = bound(seed, balances[from] + 1, type(uint256).max);
        bytes memory reason =
            abi.encodeWithSelector(Plea.ERC20InsufficientBalance.selector, actors[from], balances[from], amount);
        if (delegated) {
            uint256 spender = (from + 1) % 3;
            uint256 approved = seed % 2 == 0 ? amount : type(uint256).max;
            vm.prank(actors[from]);
            assert(token.approve(actors[spender], approved));
            limits[from][spender] = approved;
            _mustRevert(actors[spender], abi.encodeCall(token.transferFrom, (actors[from], actors[to], amount)), reason);
        } else {
            _mustRevert(actors[from], abi.encodeCall(token.transfer, (actors[to], amount)), reason);
        }
    }

    function rejectAllowanceOverspend(uint8 source, uint8 delegate, uint8 destination, uint256 seed) external {
        uint256 from = source % 3;
        uint256 spender = delegate % 3;
        uint256 to = destination % 3;
        uint256 approved = limits[from][spender];
        // Replace an unlimited approval with a finite one so this action always tests a failure.
        if (approved == type(uint256).max) {
            approved = bound(seed, 0, 1e27);
            vm.prank(actors[from]);
            assert(token.approve(actors[spender], approved));
            limits[from][spender] = approved;
        }
        uint256 amount = approved + 1;
        _mustRevert(
            actors[spender],
            abi.encodeCall(token.transferFrom, (actors[from], actors[to], amount)),
            abi.encodeWithSelector(Plea.ERC20InsufficientAllowance.selector, actors[spender], approved, amount)
        );
    }

    /// @dev All other preconditions are satisfied, isolating the invalid-recipient branch.
    function rejectZeroReceiver(uint8 source, uint8 delegate, uint256 seed) external {
        uint256 from = source % 3;
        uint256 spender = delegate % 3;
        uint256 limit = limits[from][spender];
        uint256 available = limit < balances[from] ? limit : balances[from];
        uint256 amount = _edgeAmount(seed, available);
        bytes memory reason = abi.encodeWithSelector(Plea.ERC20InvalidReceiver.selector, address(0));
        _mustRevert(actors[from], abi.encodeCall(token.transfer, (address(0), amount)), reason);
        _mustRevert(actors[spender], abi.encodeCall(token.transferFrom, (actors[from], address(0), amount)), reason);
    }

    function rejectZeroSpender(uint8 source, uint256 amount) external {
        _mustRevert(
            actors[source % 3],
            abi.encodeCall(token.approve, (address(0), amount)),
            abi.encodeWithSelector(Plea.ERC20InvalidSpender.selector, address(0))
        );
    }

    function _mustRevert(address sender, bytes memory data, bytes memory reason) private {
        vm.recordLogs();
        vm.prank(sender);
        (bool ok, bytes memory result) = address(token).call(data);
        assert(!ok);
        assert(keccak256(result) == keccak256(reason));
        assert(vm.getRecordedLogs().length == 0);
        // No ghosts change on failure: also check rollback before any subsequent call.
        _checkAccounting();
    }

    function _edgeAmount(uint256 seed, uint256 maximum) private pure returns (uint256) {
        uint256 mode = seed % 4;
        if (mode == 0) return 0;
        if (mode == 1) return maximum;
        if (mode == 2) return maximum == 0 ? 0 : 1;
        return bound(seed, 0, maximum);
    }

    function checkAccounting() external view {
        _checkAccounting();
    }

    function _checkAccounting() private view {
        uint256 sum;
        for (uint256 i; i < actors.length; ++i) {
            uint256 actual = token.balanceOf(actors[i]);
            assert(actual == balances[i]);
            sum += actual;
            for (uint256 j; j < actors.length; ++j) {
                assert(token.allowance(actors[i], actors[j]) == limits[i][j]);
            }
            assert(token.allowance(actors[i], address(0)) == 0);
        }
        assert(sum == 1e27);
        assert(token.totalSupply() == sum);
        assert(token.balanceOf(address(0)) == 0);
        assert(token.balanceOf(address(token)) == 0);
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

    /// forge-config: default.invariant.runs = 256
    /// forge-config: default.invariant.depth = 128
    function invariant_SupplyBalancesAndAllowancesMatchModel() public view {
        handler.checkAccounting();
    }
}
