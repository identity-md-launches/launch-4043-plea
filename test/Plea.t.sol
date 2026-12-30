// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {Plea} from "../src/Plea.sol";
import {Vm, vm} from "./Vm.sol";

contract PleaTest {
    uint256 private constant SUPPLY = 1e27;
    address private constant ALICE = address(0xA11CE);
    address private constant BOB = address(0xB0B);
    address private constant SPENDER = address(0x5EED);

    Plea private token;

    function setUp() public {
        token = new Plea();
    }

    function test_MetadataAndInitialState() public view {
        assert(keccak256(bytes(token.name())) == keccak256("Plea"));
        assert(keccak256(bytes(token.symbol())) == keccak256("PLEA"));
        assert(token.decimals() == 18);
        assert(token.totalSupply() == SUPPLY);
        assert(token.balanceOf(address(this)) == SUPPLY);
        assert(token.balanceOf(address(token)) == 0);
        assert(token.balanceOf(address(0)) == 0);
        assert(token.allowance(address(this), SPENDER) == 0);
    }

    function test_Create2MintsOnceToDeployingContract() public {
        vm.recordLogs();
        Plea launched = new Plea{salt: keccak256("test launch")}();
        Vm.Log[] memory logs = vm.getRecordedLogs();
        assert(launched.balanceOf(address(this)) == SUPPLY);
        assert(launched.totalSupply() == SUPPLY);
        assert(logs.length == 1);
        assert(logs[0].emitter == address(launched));
        assert(logs[0].topics.length == 3);
        assert(logs[0].topics[0] == keccak256("Transfer(address,address,uint256)"));
        assert(logs[0].topics[1] == bytes32(0));
        assert(logs[0].topics[2] == bytes32(uint256(uint160(address(this)))));
        assert(abi.decode(logs[0].data, (uint256)) == SUPPLY);
    }

    // Exercise the PLEA side of the launch at the full pool budget.
    function test_FactoryDistributionClaimAndPoolTransfersAreExact() public {
        address distributor = address(0xD157);
        address manager = address(0xC001);
        uint256 swarm = 100_000_000e18;
        uint256 pool = 800_000_000e18;
        assert(token.transfer(distributor, swarm));
        assert(token.transfer(manager, pool));
        assert(token.transfer(ALICE, SUPPLY - swarm - pool));
        assert(token.balanceOf(address(this)) == 0);
        assert(token.balanceOf(distributor) == swarm);
        assert(token.balanceOf(manager) == pool);
        assert(token.balanceOf(ALICE) == 100_000_000e18);

        vm.prank(distributor);
        assert(token.transfer(BOB, swarm));
        assert(token.balanceOf(distributor) == 0);
        assert(token.balanceOf(BOB) == swarm);

        uint256 bought = 7e18 + 1;
        vm.prank(manager);
        assert(token.transfer(SPENDER, bought));
        assert(token.balanceOf(SPENDER) == bought);
        assert(token.balanceOf(manager) == pool - bought);
        vm.prank(SPENDER);
        assert(token.transfer(manager, bought));
        assert(token.balanceOf(SPENDER) == 0);
        assert(token.balanceOf(manager) == pool);
        assert(token.totalSupply() == SUPPLY);
    }

    function test_ZeroTransfersEmitAndNeedNoAllowance() public {
        vm.expectEmit(true, true, false, true, address(token));
        emit Plea.Transfer(ALICE, BOB, 0);
        vm.prank(ALICE);
        assert(token.transfer(BOB, 0));

        vm.expectEmit(true, true, false, true, address(token));
        emit Plea.Transfer(ALICE, BOB, 0);
        vm.prank(SPENDER);
        assert(token.transferFrom(ALICE, BOB, 0));
        assert(token.balanceOf(ALICE) == 0);
        assert(token.balanceOf(BOB) == 0);
        assert(token.allowance(ALICE, SPENDER) == 0);
    }

    function test_SelfTransfersPreserveBalanceAndSpendAllowance() public {
        assert(token.transfer(address(this), SUPPLY));
        assert(token.balanceOf(address(this)) == SUPPLY);
        assert(token.approve(SPENDER, SUPPLY));
        vm.prank(SPENDER);
        assert(token.transferFrom(address(this), address(this), SUPPLY));
        assert(token.balanceOf(address(this)) == SUPPLY);
        assert(token.allowance(address(this), SPENDER) == 0);
    }

    function test_ApprovalReplacesAndRevokes() public {
        assert(token.approve(SPENDER, 100));
        vm.expectEmit(true, true, false, true, address(token));
        emit Plea.Approval(address(this), SPENDER, 9);
        assert(token.approve(SPENDER, 9));
        assert(token.allowance(address(this), SPENDER) == 9);

        vm.expectEmit(true, true, false, true, address(token));
        emit Plea.Transfer(address(this), BOB, 4);
        vm.prank(SPENDER);
        assert(token.transferFrom(address(this), BOB, 4));
        assert(token.balanceOf(BOB) == 4);
        assert(token.balanceOf(address(this)) == SUPPLY - 4);
        assert(token.allowance(address(this), SPENDER) == 5);

        assert(token.approve(SPENDER, 0));
        vm.expectRevert(abi.encodeWithSelector(Plea.ERC20InsufficientAllowance.selector, SPENDER, 0, 1));
        vm.prank(SPENDER);
        token.transferFrom(address(this), BOB, 1);
        assert(token.allowance(address(this), SPENDER) == 0);
        assert(token.balanceOf(BOB) == 4);
    }

    function test_MaxApprovalSurvivesRepeatedSpending() public {
        assert(token.approve(SPENDER, type(uint256).max));
        vm.prank(SPENDER);
        assert(token.transferFrom(address(this), BOB, 1));
        vm.prank(SPENDER);
        assert(token.transferFrom(address(this), ALICE, SUPPLY - 1));
        assert(token.allowance(address(this), SPENDER) == type(uint256).max);
        assert(token.balanceOf(address(this)) == 0);
        assert(token.balanceOf(BOB) == 1);
        assert(token.balanceOf(ALICE) == SUPPLY - 1);
    }

    function test_DeployerCannotMintOrUseSomeoneElsesApproval() public {
        assert(token.transfer(ALICE, SUPPLY));
        vm.prank(ALICE);
        assert(token.approve(SPENDER, SUPPLY));
        vm.expectRevert(abi.encodeWithSelector(Plea.ERC20InsufficientAllowance.selector, address(this), 0, 1));
        token.transferFrom(ALICE, address(this), 1);

        bytes memory mint = abi.encodeWithSignature("mint(address,uint256)", BOB, 1);
        (bool ok,) = address(token).call(mint);
        assert(!ok);
        vm.prank(BOB);
        (ok,) = address(token).call(mint);
        assert(!ok);
        assert(token.balanceOf(BOB) == 0);
        assert(token.balanceOf(ALICE) == SUPPLY);
        assert(token.allowance(ALICE, SPENDER) == SUPPLY);
        assert(token.totalSupply() == SUPPLY);
    }

    function test_RejectZeroAddressesAndRestoreAllowance() public {
        vm.expectRevert(abi.encodeWithSelector(Plea.ERC20InvalidSpender.selector, address(0)));
        token.approve(address(0), 1);
        vm.expectRevert(abi.encodeWithSelector(Plea.ERC20InvalidApprover.selector, address(0)));
        vm.prank(address(0));
        token.approve(SPENDER, 1);
        vm.expectRevert(abi.encodeWithSelector(Plea.ERC20InvalidSender.selector, address(0)));
        token.transferFrom(address(0), ALICE, 0);
        vm.expectRevert(abi.encodeWithSelector(Plea.ERC20InvalidReceiver.selector, address(0)));
        token.transfer(address(0), 0);

        assert(token.approve(SPENDER, 1));
        vm.expectRevert(abi.encodeWithSelector(Plea.ERC20InvalidReceiver.selector, address(0)));
        vm.prank(SPENDER);
        token.transferFrom(address(this), address(0), 1);
        assert(token.allowance(address(this), SPENDER) == 1);
        assert(token.balanceOf(address(this)) == SUPPLY);
        assert(token.balanceOf(address(0)) == 0);
    }

    function test_RejectOverdrawEvenOnSelfTransfer() public {
        vm.expectRevert(
            abi.encodeWithSelector(Plea.ERC20InsufficientBalance.selector, address(this), SUPPLY, type(uint256).max)
        );
        token.transfer(address(this), type(uint256).max);
        assert(token.balanceOf(address(this)) == SUPPLY);
    }

    function test_InsufficientBalanceRollsBackAllowance() public {
        assert(token.transfer(ALICE, 7));
        vm.prank(ALICE);
        assert(token.approve(SPENDER, 8));
        vm.expectRevert(abi.encodeWithSelector(Plea.ERC20InsufficientBalance.selector, ALICE, 7, 8));
        vm.prank(SPENDER);
        token.transferFrom(ALICE, BOB, 8);
        assert(token.allowance(ALICE, SPENDER) == 8);
        assert(token.balanceOf(ALICE) == 7);
        assert(token.balanceOf(BOB) == 0);
    }

    function testFuzz_ExactTransfer(address to, uint256 seed) public {
        vm.assume(to != address(0) && to != address(this));
        uint256 amount = seed % (SUPPLY + 1);
        vm.expectEmit(true, true, false, true, address(token));
        emit Plea.Transfer(address(this), to, amount);
        assert(token.transfer(to, amount));
        assert(token.balanceOf(to) == amount);
        assert(token.balanceOf(address(this)) == SUPPLY - amount);
        assert(token.totalSupply() == SUPPLY);
    }

    function testFuzz_FiniteApprovalCannotBeOverspentOrReplayed(uint256 seed) public {
        uint256 approved = seed % SUPPLY;
        assert(token.approve(SPENDER, approved));
        vm.expectRevert(
            abi.encodeWithSelector(Plea.ERC20InsufficientAllowance.selector, SPENDER, approved, approved + 1)
        );
        vm.prank(SPENDER);
        token.transferFrom(address(this), BOB, approved + 1);
        assert(token.allowance(address(this), SPENDER) == approved);
        assert(token.balanceOf(BOB) == 0);

        vm.prank(SPENDER);
        assert(token.transferFrom(address(this), BOB, approved));
        vm.expectRevert(abi.encodeWithSelector(Plea.ERC20InsufficientAllowance.selector, SPENDER, 0, 1));
        vm.prank(SPENDER);
        token.transferFrom(address(this), BOB, 1);
        assert(token.allowance(address(this), SPENDER) == 0);
        assert(token.balanceOf(BOB) == approved);
        assert(token.balanceOf(address(this)) == SUPPLY - approved);
    }
}
