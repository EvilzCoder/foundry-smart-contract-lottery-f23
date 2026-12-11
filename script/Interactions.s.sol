//SPDX-License-Identifier: UNLICENSED
pragma solidity ^0.8.18;

import {Script, console} from "forge-std/Script.sol";
import {HelperConfig} from "./HelperConfig.s.sol";
import {IVRFCoordinatorV2Plus} from "@chainlink/contracts/src/v0.8/vrf/dev/interfaces/IVRFCoordinatorV2Plus.sol";
import {VRFCoordinatorV2_5Mock} from "@chainlink/contracts/src/v0.8/vrf/mocks/VRFCoordinatorV2_5Mock.sol";
import {LinkTokenInterface} from "@chainlink/contracts/src/v0.8/shared/interfaces/LinkTokenInterface.sol";

contract CreateSubscription is Script {
    function createSubscription(
        address vrfCoordinator,
        uint256 deployerKey
    ) public returns (uint256 subId) {
        vm.startBroadcast(deployerKey);
        subId = IVRFCoordinatorV2Plus(vrfCoordinator).createSubscription();
        vm.stopBroadcast();

        return subId;
    }

    function createSubscriptionUsingConfig() public returns (uint256 subId) {
        HelperConfig helperConfig = new HelperConfig();
        (, , address vrfCoordinator, , , , uint256 deployerKey) = helperConfig
            .activeNetworkConfig();

        subId = createSubscription(vrfCoordinator, deployerKey);
    }

    function run() external returns (uint256 subId) {
        subId = createSubscriptionUsingConfig();
    }
}

contract FundSubscription is Script {
    uint256 constant FUND_AMOUNT = 0.25 ether;
    // The local mock charges more than 25 LINK per fulfillment.
    uint256 constant LOCAL_FUND_AMOUNT = 100 ether;
    address constant link = 0x779877A7B0D9E8603169DdbD7836e478b4624789;

    function fundSubscriptionIfNeeded(
        address vrfCoordinator,
        uint256 subscriptionId,
        uint256 deployerKey
    ) public {
        require(block.chainid == 11155111, "Sepolia only");
        (uint96 balance, , , address owner, ) = IVRFCoordinatorV2Plus(
            vrfCoordinator
        ).getSubscription(subscriptionId);
        require(owner == vm.addr(deployerKey), "Deployer must own the subscription");

        if (balance >= FUND_AMOUNT) return;

        vm.startBroadcast(deployerKey);
        require(
            LinkTokenInterface(link).transferAndCall(
                vrfCoordinator,
                FUND_AMOUNT - balance,
                abi.encode(subscriptionId)
            ),
            "LINK funding failed"
        );
        vm.stopBroadcast();
    }

    function fundSubscription(
        address vrfCoordinator,
        uint256 subscriptionId,
        uint256 deployerKey
    ) public returns (uint256) {
        if (block.chainid == 11155111) {
            require(
                subscriptionId != 0,
                "Set VRF_SUBSCRIPTION_ID to a confirmed Sepolia subscription"
            );
        }

        if (subscriptionId == 0) {
            CreateSubscription createSubscription = new CreateSubscription();
            subscriptionId = createSubscription.createSubscription(
                vrfCoordinator,
                deployerKey
            );
        }

        vm.startBroadcast(deployerKey);
        if (block.chainid == 11155111) {
            LinkTokenInterface(link).transferAndCall(
                vrfCoordinator,
                FUND_AMOUNT,
                abi.encode(subscriptionId)
            );
        } else if (block.chainid == 31337) {
            VRFCoordinatorV2_5Mock(vrfCoordinator).fundSubscription(
                subscriptionId,
                LOCAL_FUND_AMOUNT
            );
        } else {
            revert("Chain not supported");
        }
        vm.stopBroadcast();
        return subscriptionId;
    }

    function fundSubscriptionUsingConfig() public {
        HelperConfig helperConfig = new HelperConfig();
        (
            ,
            ,
            address vrfCoordinator,
            ,
            uint256 subscriptionId,
            ,
            uint256 deployerKey
        ) = helperConfig.activeNetworkConfig();

        fundSubscription(vrfCoordinator, subscriptionId, deployerKey);
    }

    function run() external {
        fundSubscriptionUsingConfig();
    }
}

contract AddConsumer is Script {
    function addConsumer(
        address vrfCoordinator,
        uint256 subscriptionId,
        address raffle,
        uint256 deployerKey
    ) public {
        vm.startBroadcast(deployerKey);
        IVRFCoordinatorV2Plus(vrfCoordinator).addConsumer(
            subscriptionId,
            raffle
        );
        vm.stopBroadcast();
    }

    function addConsumerUsingConfig(address raffle) public {
        HelperConfig helperConfig = new HelperConfig();
        (
            ,
            ,
            address vrfCoordinator,
            ,
            uint256 subscriptionId,
            ,
            uint256 deployerKey
        ) = helperConfig.activeNetworkConfig();

        addConsumer(vrfCoordinator, subscriptionId, raffle, deployerKey);
    }

    function run() external {}
}
