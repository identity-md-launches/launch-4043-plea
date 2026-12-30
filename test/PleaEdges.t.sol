// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {Plea} from "../src/Plea.sol";
import {Vm, vm} from "./Vm.sol";
import {bound} from "./Bound.sol";

contract PleaDeploymentProbe {
    function deploy() external returns (Plea) {
        return new Plea();
    }
}

contract RejectingTokenRecipient {
    fallback() external {
        revert("ERC20 transfers must not require a callback");
    }
}

/// @dev Complements PleaTest with boundary values, account isolation and rollback properties.
/// forge-config: default.fuzz.runs = 1000
contract PleaEdgesTest {
    uint256 private constant SUPPLY = 1_000_000_000 * 10 ** 18;
    address private constant ALICE = address(0xA11CE);
    address private constant BOB = address(0xB0B);
    address private constant SPENDER = address(0x5EED);
    address private constant OTHER_SPENDER = address(0xCA11);

    Plea private token;

    function setUp() public {
        token = new Plea();
    }

    function test_ConstructorCreditsImmediateCreatorAndInstancesAreIndependent() public {
        PleaDeploymentProbe factory = new PleaDeploymentProbe();
        Plea first = factory.deploy();
        Plea second = factory.deploy();
        assert(address(first) != address(second));
        assert(first.balanceOf(address(factory)) == SUPPLY);
        assert(second.balanceOf(address(factory)) == SUPPLY);
        assert(first.balanceOf(address(this)) == 0);
        assert(second.balanceOf(address(this)) == 0);
        assert(first.totalSupply() == SUPPLY);
        assert(second.totalSupply() == SUPPLY);

        vm.prank(address(factory));
        assert(first.transfer(ALICE, SUPPLY));
        assert(first.balanceOf(ALICE) == SUPPLY);
        assert(first.balanceOf(address(factory)) == 0);
        assert(second.balanceOf(ALICE) == 0);
        assert(second.balanceOf(address(factory)) == SUPPLY);
        assert(token.balanceOf(address(this)) == SUPPLY);
    }

    function test_OneBaseUnitMovesExactlyAndCanBeReturned() public {
        vm.recordLogs();
        assert(token.transfer(ALICE, 1));
        _assertSingleEvent("Transfer(address,address,uint256)", address(this), ALICE, 1);
        assert(token.balanceOf(ALICE) == 1);
        assert(token.balanceOf(address(this)) == SUPPLY - 1);
        vm.prank(ALICE);
        assert(token.transfer(address(this), 1));
        assert(token.balanceOf(ALICE) == 0);
        assert(token.balanceOf(address(this)) == SUPPLY);
    }

    function test_FullSupplyCanMoveOutAndBackRepeatedly() public {
        for (uint256 i; i < 3; ++i) {
            assert(token.transfer(ALICE, SUPPLY));
            assert(token.balanceOf(address(this)) == 0);
            assert(token.balanceOf(ALICE) == SUPPLY);
            vm.prank(ALICE);
            assert(token.transfer(address(this), SUPPLY));
            assert(token.balanceOf(address(this)) == SUPPLY);
            assert(token.balanceOf(ALICE) == 0);
            assert(token.totalSupply() == SUPPLY);
        }
    }

    function test_MaximumFiniteAllowanceIsNotUnlimited() public {
        uint256 finite = type(uint256).max - 1;
        assert(token.approve(SPENDER, finite));
        vm.prank(SPENDER);
        assert(token.transferFrom(address(this), ALICE, 1));
        assert(token.allowance(address(this), SPENDER) == finite - 1);
        vm.prank(SPENDER);
        assert(token.transferFrom(address(this), BOB, SUPPLY - 1));
        assert(token.allowance(address(this), SPENDER) == finite - SUPPLY);
        assert(token.balanceOf(address(this)) == 0);
        assert(token.balanceOf(ALICE) == 1);
        assert(token.balanceOf(BOB) == SUPPLY - 1);
    }

    function test_UnlimitedAllowanceCanBeReplacedAndRevoked() public {
        assert(token.approve(SPENDER, type(uint256).max));
        vm.prank(SPENDER);
        assert(token.transferFrom(address(this), ALICE, 1));
        assert(token.allowance(address(this), SPENDER) == type(uint256).max);

        assert(token.approve(SPENDER, 2));
        vm.prank(SPENDER);
        assert(token.transferFrom(address(this), ALICE, 1));
        assert(token.allowance(address(this), SPENDER) == 1);
        assert(token.approve(SPENDER, 0));
        _assertRevert(
            SPENDER,
            abi.encodeCall(token.transferFrom, (address(this), ALICE, 1)),
            abi.encodeWithSelector(Plea.ERC20InsufficientAllowance.selector, SPENDER, 0, 1)
        );
        assert(token.balanceOf(ALICE) == 2);
    }

    function test_ApprovalsAreScopedToBothOwnerAndSpender() public {
        assert(token.transfer(ALICE, 10));
        assert(token.transfer(BOB, 20));
        vm.prank(ALICE);
        assert(token.approve(SPENDER, 6));
        vm.prank(ALICE);
        assert(token.approve(OTHER_SPENDER, 5));
        vm.prank(BOB);
        assert(token.approve(SPENDER, 7));

        vm.prank(SPENDER);
        assert(token.transferFrom(ALICE, BOB, 3));
        vm.prank(OTHER_SPENDER);
        assert(token.transferFrom(ALICE, BOB, 2));
        assert(token.allowance(ALICE, SPENDER) == 3);
        assert(token.allowance(ALICE, OTHER_SPENDER) == 3);
        assert(token.allowance(BOB, SPENDER) == 7);
        assert(token.allowance(SPENDER, ALICE) == 0);
        assert(token.balanceOf(ALICE) == 5);
        assert(token.balanceOf(BOB) == 25);
    }

    function test_TransferFromByOwnerRequiresSelfApproval() public {
        bytes memory data = abi.encodeCall(token.transferFrom, (address(this), ALICE, 1));
        bytes memory reason = abi.encodeWithSelector(Plea.ERC20InsufficientAllowance.selector, address(this), 0, 1);
        _assertRevert(address(this), data, reason);
        assert(token.approve(address(this), 1));
        assert(token.transferFrom(address(this), ALICE, 1));
        assert(token.allowance(address(this), address(this)) == 0);
        _assertRevert(address(this), data, reason);
        assert(token.balanceOf(ALICE) == 1);
    }

    function test_ZeroAddressChecksAtZeroOneAndMaximum() public {
        uint256[3] memory amounts = [uint256(0), uint256(1), type(uint256).max];
        for (uint256 i; i < amounts.length; ++i) {
            _assertRevert(
                address(0),
                abi.encodeCall(token.transfer, (ALICE, amounts[i])),
                abi.encodeWithSelector(Plea.ERC20InvalidSender.selector, address(0))
            );
            _assertRevert(
                address(this),
                abi.encodeCall(token.transfer, (address(0), amounts[i])),
                abi.encodeWithSelector(Plea.ERC20InvalidReceiver.selector, address(0))
            );
            _assertRevert(
                address(0),
                abi.encodeCall(token.approve, (SPENDER, amounts[i])),
                abi.encodeWithSelector(Plea.ERC20InvalidApprover.selector, address(0))
            );
            _assertRevert(
                address(this),
                abi.encodeCall(token.approve, (address(0), amounts[i])),
                abi.encodeWithSelector(Plea.ERC20InvalidSpender.selector, address(0))
            );
        }
        _assertRevert(
            SPENDER,
            abi.encodeCall(token.transferFrom, (address(0), ALICE, 0)),
            abi.encodeWithSelector(Plea.ERC20InvalidSender.selector, address(0))
        );
    }

    function test_DirectAndDelegatedOverdraftsLeaveEverythingUnchanged() public {
        assert(token.approve(SPENDER, type(uint256).max));
        uint256[2] memory amounts = [SUPPLY + 1, type(uint256).max];
        address[2] memory receivers = [ALICE, address(this)];
        for (uint256 i; i < amounts.length; ++i) {
            bytes memory reason =
                abi.encodeWithSelector(Plea.ERC20InsufficientBalance.selector, address(this), SUPPLY, amounts[i]);
            for (uint256 j; j < receivers.length; ++j) {
                _assertRevert(address(this), abi.encodeCall(token.transfer, (receivers[j], amounts[i])), reason);
                _assertRevert(
                    SPENDER, abi.encodeCall(token.transferFrom, (address(this), receivers[j], amounts[i])), reason
                );
            }
        }
    }

    function test_EmptyHolderCannotSpendEvenWithInfiniteApproval() public {
        vm.prank(ALICE);
        assert(token.approve(SPENDER, type(uint256).max));
        _assertRevert(
            SPENDER,
            abi.encodeCall(token.transferFrom, (ALICE, BOB, 1)),
            abi.encodeWithSelector(Plea.ERC20InsufficientBalance.selector, ALICE, 0, 1)
        );
        _assertRevert(
            SPENDER,
            abi.encodeCall(token.transferFrom, (ALICE, ALICE, type(uint256).max)),
            abi.encodeWithSelector(Plea.ERC20InsufficientBalance.selector, ALICE, 0, type(uint256).max)
        );
    }

    function test_ContractRecipientDoesNotNeedATokenCallback() public {
        RejectingTokenRecipient receiver = new RejectingTokenRecipient();
        assert(token.transfer(address(receiver), 1));
        assert(token.approve(SPENDER, SUPPLY - 1));
        vm.prank(SPENDER);
        assert(token.transferFrom(address(this), address(receiver), SUPPLY - 1));
        assert(token.balanceOf(address(receiver)) == SUPPLY);
        assert(token.balanceOf(address(this)) == 0);
        assert(token.totalSupply() == SUPPLY);
    }

    function test_TransferToTokenContractDoesNotBurnSupply() public {
        assert(token.transfer(address(token), 1));
        assert(token.approve(SPENDER, 2));
        vm.prank(SPENDER);
        assert(token.transferFrom(address(this), address(token), 2));
        assert(token.balanceOf(address(token)) == 3);
        assert(token.balanceOf(address(this)) == SUPPLY - 3);
        assert(token.totalSupply() == SUPPLY);
    }

    function testFuzz_ApprovalReplacementIsIdempotentAndDoesNotMoveFunds(uint256 first, uint256 replacement) public {
        assert(token.transfer(ALICE, 17));
        vm.prank(ALICE);
        assert(token.approve(OTHER_SPENDER, 31));
        vm.prank(ALICE);
        assert(token.approve(SPENDER, first));
        for (uint256 i; i < 2; ++i) {
            vm.recordLogs();
            vm.prank(ALICE);
            assert(token.approve(SPENDER, replacement));
            _assertSingleEvent("Approval(address,address,uint256)", ALICE, SPENDER, replacement);
            assert(token.allowance(ALICE, SPENDER) == replacement);
        }
        assert(token.allowance(ALICE, OTHER_SPENDER) == 31);
        assert(token.allowance(SPENDER, ALICE) == 0);
        assert(token.balanceOf(ALICE) == 17);
        assert(token.balanceOf(address(this)) == SUPPLY - 17);
        assert(token.balanceOf(SPENDER) == 0);
        assert(token.totalSupply() == SUPPLY);
    }

    function testFuzz_TransfersAreAdditiveAndReversible(uint256 amountSeed, uint256 splitSeed) public {
        uint256 amount = bound(amountSeed, 0, SUPPLY);
        uint256 split = bound(splitSeed, 0, amount);
        assert(token.transfer(ALICE, split));
        assert(token.transfer(ALICE, amount - split));
        assert(token.balanceOf(ALICE) == amount);
        assert(token.balanceOf(address(this)) == SUPPLY - amount);
        vm.prank(ALICE);
        assert(token.transfer(address(this), amount));
        assert(token.balanceOf(ALICE) == 0);
        assert(token.balanceOf(address(this)) == SUPPLY);
        assert(token.totalSupply() == SUPPLY);
    }

    function testFuzz_SelfTransferPreservesBalanceButSpendsFiniteAllowance(
        uint256 balanceSeed,
        uint256 amountSeed,
        uint256 allowanceSeed
    ) public {
        uint256 balance = bound(balanceSeed, 0, SUPPLY);
        uint256 amount = bound(amountSeed, 0, balance);
        uint256 approved = bound(allowanceSeed, amount, type(uint256).max - 1);
        assert(token.transfer(ALICE, balance));
        vm.prank(ALICE);
        assert(token.approve(SPENDER, approved));
        vm.prank(ALICE);
        assert(token.transfer(ALICE, amount));
        assert(token.balanceOf(ALICE) == balance);
        assert(token.allowance(ALICE, SPENDER) == approved);
        vm.recordLogs();
        vm.prank(SPENDER);
        assert(token.transferFrom(ALICE, ALICE, amount));
        _assertSingleEvent("Transfer(address,address,uint256)", ALICE, ALICE, amount);
        assert(token.balanceOf(ALICE) == balance);
        assert(token.balanceOf(address(this)) == SUPPLY - balance);
        assert(token.allowance(ALICE, SPENDER) == approved - amount);
        assert(token.totalSupply() == SUPPLY);
    }

    function testFuzz_DelegatedTransfersCreditTheRecipientAndSpendTheRightAllowance(
        uint256 balanceSeed,
        uint256 amountSeed,
        uint256 allowanceSeed,
        bool unlimited
    ) public {
        uint256 balance = bound(balanceSeed, 0, SUPPLY);
        uint256 amount = bound(amountSeed, 0, balance);
        uint256 approved = unlimited ? type(uint256).max : bound(allowanceSeed, amount, type(uint256).max - 1);
        assert(token.transfer(ALICE, balance));
        assert(token.transfer(BOB, SUPPLY - balance));
        vm.prank(ALICE);
        assert(token.approve(SPENDER, approved));
        vm.prank(ALICE);
        assert(token.approve(OTHER_SPENDER, 19));
        vm.prank(BOB);
        assert(token.approve(SPENDER, 23));
        vm.expectEmit(true, true, false, true, address(token));
        emit Plea.Transfer(ALICE, BOB, amount);
        vm.prank(SPENDER);
        assert(token.transferFrom(ALICE, BOB, amount));
        assert(token.balanceOf(ALICE) == balance - amount);
        assert(token.balanceOf(BOB) == SUPPLY - balance + amount);
        assert(token.balanceOf(SPENDER) == 0);
        assert(token.allowance(ALICE, SPENDER) == (unlimited ? approved : approved - amount));
        assert(token.allowance(ALICE, OTHER_SPENDER) == 19);
        assert(token.allowance(BOB, SPENDER) == 23);
        assert(token.totalSupply() == SUPPLY);
    }

    function testFuzz_AllowanceCannotSubstituteForBalance(
        uint256 balanceSeed,
        uint256 amountSeed,
        bool unlimited,
        bool selfTransfer
    ) public {
        uint256 balance = bound(balanceSeed, 0, SUPPLY);
        uint256 amount = bound(amountSeed, balance + 1, type(uint256).max);
        assert(token.transfer(ALICE, balance));
        vm.prank(ALICE);
        assert(token.approve(SPENDER, unlimited ? type(uint256).max : amount));
        _assertRevert(
            SPENDER,
            abi.encodeCall(token.transferFrom, (ALICE, selfTransfer ? ALICE : BOB, amount)),
            abi.encodeWithSelector(Plea.ERC20InsufficientBalance.selector, ALICE, balance, amount)
        );
    }

    function testFuzz_FailedTransferToZeroRestoresAllowance(uint256 amountSeed, uint256 allowanceSeed) public {
        uint256 amount = bound(amountSeed, 0, SUPPLY);
        uint256 approved = bound(allowanceSeed, amount, type(uint256).max);
        assert(token.approve(SPENDER, approved));
        _assertRevert(
            SPENDER,
            abi.encodeCall(token.transferFrom, (address(this), address(0), amount)),
            abi.encodeWithSelector(Plea.ERC20InvalidReceiver.selector, address(0))
        );
    }

    function testFuzz_InsufficientAllowanceDoesNotMoveFunds(
        uint256 allowanceSeed,
        uint256 amountSeed,
        bool selfTransfer
    ) public {
        uint256 approved = bound(allowanceSeed, 0, SUPPLY - 1);
        uint256 amount = bound(amountSeed, approved + 1, SUPPLY);
        assert(token.transfer(ALICE, SUPPLY));
        vm.prank(ALICE);
        assert(token.approve(SPENDER, approved));
        _assertRevert(
            SPENDER,
            abi.encodeCall(token.transferFrom, (ALICE, selfTransfer ? ALICE : BOB, amount)),
            abi.encodeWithSelector(Plea.ERC20InsufficientAllowance.selector, SPENDER, approved, amount)
        );
    }

    function testFuzz_UnrelatedCallerCannotUseApproval(uint256 allowanceSeed, uint256 balanceSeed) public {
        uint256 balance = bound(balanceSeed, 1, SUPPLY);
        uint256 approved = bound(allowanceSeed, 1, type(uint256).max);
        assert(token.transfer(ALICE, balance));
        vm.prank(ALICE);
        assert(token.approve(SPENDER, approved));
        _assertRevert(
            OTHER_SPENDER,
            abi.encodeCall(token.transferFrom, (ALICE, OTHER_SPENDER, 1)),
            abi.encodeWithSelector(Plea.ERC20InsufficientAllowance.selector, OTHER_SPENDER, 0, 1)
        );
        vm.prank(SPENDER);
        assert(token.transferFrom(ALICE, BOB, 1));
        assert(token.balanceOf(ALICE) == balance - 1);
        assert(token.balanceOf(BOB) == 1);
    }

    /// @dev An expected failure must have the exact error, no emitted log, and no ledger changes.
    function _assertRevert(address sender, bytes memory data, bytes memory reason) private {
        bytes32 beforeState = _ledgerHash();
        vm.recordLogs();
        vm.prank(sender);
        (bool ok, bytes memory result) = address(token).call(data);
        assert(!ok);
        assert(keccak256(result) == keccak256(reason));
        assert(vm.getRecordedLogs().length == 0);
        assert(_ledgerHash() == beforeState);
    }

    function _ledgerHash() private view returns (bytes32) {
        address[7] memory accounts = [address(this), ALICE, BOB, SPENDER, OTHER_SPENDER, address(0), address(token)];
        uint256[7] memory balances;
        uint256[7][7] memory allowances;
        for (uint256 i; i < accounts.length; ++i) {
            balances[i] = token.balanceOf(accounts[i]);
            for (uint256 j; j < accounts.length; ++j) {
                allowances[i][j] = token.allowance(accounts[i], accounts[j]);
            }
        }
        return keccak256(abi.encode(token.totalSupply(), balances, allowances));
    }

    function _assertSingleEvent(string memory signature, address first, address second, uint256 amount) private {
        Vm.Log[] memory logs = vm.getRecordedLogs();
        assert(logs.length == 1);
        assert(logs[0].emitter == address(token));
        assert(logs[0].topics.length == 3);
        assert(logs[0].topics[0] == keccak256(bytes(signature)));
        assert(logs[0].topics[1] == bytes32(uint256(uint160(first))));
        assert(logs[0].topics[2] == bytes32(uint256(uint160(second))));
        assert(logs[0].data.length == 32);
        assert(abi.decode(logs[0].data, (uint256)) == amount);
    }
}
