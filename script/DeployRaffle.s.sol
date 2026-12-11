//SPDX-License-Identifier: UNLICENSED

pragma solidity ^0.8.18;

import {Script, console} from "forge-std/Script.sol";
import {HelperConfig} from "./HelperConfig.s.sol";
import {Raffle} from "../src/Raffle.sol";
import {RaffleSetup} from "../src/RaffleSetup.sol";
import {LinkTokenInterface} from "@chainlink/contracts/src/v0.8/shared/interfaces/LinkTokenInterface.sol";
import {CreateSubscription, FundSubscription, AddConsumer} from "./Interactions.s.sol";

contract DeployRaffle is Script {
    address private constant SEPOLIA_LINK = 0x779877A7B0D9E8603169DdbD7836e478b4624789;
    uint256 private constant FUND_AMOUNT = 0.25 ether;
    RaffleSetup public raffleSetup;

    function getHelperConfig() internal virtual returns (HelperConfig) {
        return new HelperConfig();
    }

    function getFundSubscription() internal virtual returns (FundSubscription) {
        return new FundSubscription();
    }

    function getAddConsumer() internal virtual returns (AddConsumer) {
        return new AddConsumer();
    }

    function run() external returns (Raffle, HelperConfig) {
        return deploy();
    }

    function deploy() internal returns (Raffle, HelperConfig) {
        HelperConfig helperConfig = getHelperConfig();

        (
            uint256 entranceFee,
            uint256 interval,
            address vrfCoordinator,
            bytes32 keyHash,
            uint256 subscriptionId,
            uint32 callbackGasLimit,
            uint256 deployerKey
        ) = helperConfig.activeNetworkConfig();

        if (block.chainid == 11155111 && subscriptionId == 0) {
            Raffle newRaffle = deployWithSetup(
                entranceFee, interval, vrfCoordinator, keyHash, callbackGasLimit, deployerKey
            );
            return (newRaffle, helperConfig);
        }

        if (subscriptionId == 0) {
            subscriptionId = new CreateSubscription().createSubscription(
                vrfCoordinator,
                deployerKey
            );

            getFundSubscription().fundSubscription(
                vrfCoordinator,
                subscriptionId,
                deployerKey
            );
        } else if (block.chainid == 11155111) {
            getFundSubscription().fundSubscriptionIfNeeded(
                vrfCoordinator,
                subscriptionId,
                deployerKey
            );
        }

        vm.startBroadcast(deployerKey);
        Raffle raffle = new Raffle(
            entranceFee,
            interval,
            vrfCoordinator,
            keyHash,
            subscriptionId,
            callbackGasLimit
        );
        vm.stopBroadcast();

        getAddConsumer().addConsumer(
            vrfCoordinator,
            subscriptionId,
            address(raffle),
            deployerKey
        );
        console.log("Raffle address:", address(raffle));
        console.log("VRF subscription ID:", subscriptionId);
        return (raffle, helperConfig);
    }

    function deployWithSetup(
        uint256 entranceFee,
        uint256 interval,
        address vrfCoordinator,
        bytes32 keyHash,
        uint32 callbackGasLimit,
        uint256 deployerKey
    ) internal returns (Raffle raffle) {
        address admin = vm.addr(deployerKey);
        vm.startBroadcast(deployerKey);
        RaffleSetup setup = new RaffleSetup(vrfCoordinator, SEPOLIA_LINK, admin);
        require(LinkTokenInterface(SEPOLIA_LINK).approve(address(setup), FUND_AMOUNT), "LINK approval failed");
        raffle = setup.createRaffle(entranceFee, interval, keyHash, callbackGasLimit, FUND_AMOUNT);
        raffle.acceptOwnership();
        vm.stopBroadcast();
        raffleSetup = setup;

        console.log("Raffle setup address:", address(setup));
        console.log("Raffle address:", address(raffle));
        // The ID shown during simulation is not the mined ID. Read either
        // setup.subscriptionId() or raffle.getSubscriptionId() after deployment.
    }
}
