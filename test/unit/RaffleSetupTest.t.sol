// SPDX-License-Identifier: MIT
pragma solidity ^0.8.18;

import {Test} from "forge-std/Test.sol";
import {VRFCoordinatorV2_5Mock} from "@chainlink/contracts/src/v0.8/vrf/mocks/VRFCoordinatorV2_5Mock.sol";
import {RaffleSetup} from "../../src/RaffleSetup.sol";
import {Raffle} from "../../src/Raffle.sol";
import {SepoliaLinkMock} from "../mocks/SepoliaLinkMock.sol";

contract RaffleSetupTest is Test {
    VRFCoordinatorV2_5Mock coordinator;
    SepoliaLinkMock link;
    RaffleSetup setup;
    address admin;
    address outsider;
    uint256 constant FUND_AMOUNT = 0.25 ether;

    function setUp() external {
        admin = makeAddr("admin");
        outsider = makeAddr("outsider");
        coordinator = new VRFCoordinatorV2_5Mock(0.1 ether, 1e9, 4e15);
        link = new SepoliaLinkMock();
        setup = new RaffleSetup(address(coordinator), address(link), admin);
        link.mint(admin, 1 ether);
        vm.prank(admin);
        link.approve(address(setup), FUND_AMOUNT);
    }

    function createRaffle() internal returns (Raffle) {
        vm.prank(admin);
        return setup.createRaffle(0.01 ether, 180, bytes32(uint256(1)), 500000, FUND_AMOUNT);
    }

    function testCreatesFundedSubscriptionAndRaffleWithCorrectOwners() external {
        Raffle raffle = createRaffle();
        (uint96 balance,,, address owner, address[] memory consumers) =
            coordinator.getSubscription(setup.subscriptionId());
        assertEq(balance, FUND_AMOUNT);
        assertEq(owner, address(setup));
        assertEq(consumers[0], address(raffle));
        assertEq(raffle.getSubscriptionId(), setup.subscriptionId());
        assertEq(raffle.owner(), address(setup));
        vm.prank(admin);
        raffle.acceptOwnership();
        assertEq(raffle.owner(), admin);
    }

    function testOnlyOwnerCanCreate() external {
        vm.prank(outsider);
        vm.expectRevert(bytes("Only callable by owner"));
        setup.createRaffle(0.01 ether, 180, bytes32(0), 500000, FUND_AMOUNT);
        assertEq(coordinator.s_currentSubNonce(), 0);
    }

    function testCreationCannotBeRepeated() external {
        createRaffle();
        vm.prank(admin);
        vm.expectRevert(bytes("Raffle already created"));
        setup.createRaffle(0.01 ether, 180, bytes32(0), 500000, FUND_AMOUNT);
        assertEq(coordinator.s_currentSubNonce(), 1);
        assertEq(link.balanceOf(admin), 0.75 ether);
    }

    function testInsufficientLinkRollsBackSubscriptionAndAllowance() external {
        vm.startPrank(admin);
        link.approve(address(setup), 2 ether);
        vm.expectRevert(bytes("Insufficient test LINK"));
        setup.createRaffle(0.01 ether, 180, bytes32(0), 500000, 2 ether);
        vm.stopPrank();
        assertFalse(setup.initialized());
        assertEq(setup.subscriptionId(), 0);
        assertEq(coordinator.s_currentSubNonce(), 0);
        assertEq(link.balanceOf(admin), 1 ether);
        assertEq(link.allowance(admin, address(setup)), 2 ether);
    }

    function testAddConsumerFailureRollsBackFundingAndDeployment() external {
        vm.mockCallRevert(
            address(coordinator),
            abi.encodeWithSignature("addConsumer(uint256,address)"),
            abi.encodeWithSignature("Error(string)", "reject consumer")
        );
        vm.prank(admin);
        vm.expectRevert(bytes("reject consumer"));
        setup.createRaffle(0.01 ether, 180, bytes32(0), 500000, FUND_AMOUNT);
        assertFalse(setup.initialized());
        assertEq(address(setup.raffle()), address(0));
        assertEq(coordinator.s_currentSubNonce(), 0);
        assertEq(link.balanceOf(admin), 1 ether);
        assertEq(link.balanceOf(address(coordinator)), 0);
    }

    function testOwnerCanTopUpAndManageConsumers() external {
        createRaffle();
        vm.startPrank(admin);
        link.approve(address(setup), 0.1 ether);
        setup.fundSubscription(0.1 ether);
        setup.addConsumer(outsider);
        setup.removeConsumer(outsider);
        vm.stopPrank();
        (uint96 balance,,,, address[] memory consumers) = coordinator.getSubscription(setup.subscriptionId());
        assertEq(balance, 0.35 ether);
        assertEq(consumers.length, 1);
    }

    function testNonOwnerCannotManageOrWithdraw() external {
        createRaffle();
        vm.startPrank(outsider);
        vm.expectRevert(bytes("Only callable by owner"));
        setup.fundSubscription(1);
        vm.expectRevert(bytes("Only callable by owner"));
        setup.addConsumer(outsider);
        vm.expectRevert(bytes("Only callable by owner"));
        setup.removeConsumer(address(0));
        vm.expectRevert(bytes("Only callable by owner"));
        setup.cancelSubscription();
        vm.expectRevert(bytes("Only callable by owner"));
        setup.requestSubscriptionOwnerTransfer(outsider);
        vm.expectRevert(bytes("Only callable by owner"));
        setup.recoverLink();
        vm.stopPrank();
    }

    function testSubscriptionOwnershipCanBeTransferredToWallet() external {
        createRaffle();
        uint256 subId = setup.subscriptionId();
        vm.prank(admin);
        setup.requestSubscriptionOwnerTransfer(admin);
        vm.prank(admin);
        coordinator.acceptSubscriptionOwnerTransfer(subId);
        (,,, address owner,) = coordinator.getSubscription(subId);
        assertEq(owner, admin);
    }

    function testCancellationRefundsNativeBalanceAndDisablesManagement() external {
        createRaffle();
        uint256 subId = setup.subscriptionId();
        vm.deal(address(this), 1 ether);
        coordinator.fundSubscriptionWithNative{value: 0.1 ether}(subId);
        vm.prank(admin);
        setup.cancelSubscription();
        assertTrue(setup.cancelled());
        assertEq(admin.balance, 0.1 ether);
        vm.expectRevert();
        coordinator.getSubscription(subId);
        vm.prank(admin);
        vm.expectRevert(bytes("Subscription is not active"));
        setup.fundSubscription(1);
        // The Chainlink mock does not refund LINK on cancellation, unlike the
        // live coordinator. This test checks authorization, deletion and ETH.
    }

    function testOwnerCanRecoverAccidentallySentLink() external {
        link.mint(address(setup), 0.2 ether);
        vm.prank(admin);
        setup.recoverLink();
        assertEq(link.balanceOf(address(setup)), 0);
        assertEq(link.balanceOf(admin), 1.2 ether);
    }
}
