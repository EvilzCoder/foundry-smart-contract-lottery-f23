// SPDX-License-Identifier: MIT
pragma solidity ^0.8.18;

import {ConfirmedOwner} from "@chainlink/contracts/src/v0.8/shared/access/ConfirmedOwner.sol";
import {IVRFCoordinatorV2Plus} from "@chainlink/contracts/src/v0.8/vrf/dev/interfaces/IVRFCoordinatorV2Plus.sol";
import {LinkTokenInterface} from "@chainlink/contracts/src/v0.8/shared/interfaces/LinkTokenInterface.sol";
import {Raffle} from "./Raffle.sol";

/// @notice Owns one VRF subscription and creates its raffle in one transaction.
contract RaffleSetup is ConfirmedOwner {
    IVRFCoordinatorV2Plus public immutable coordinator;
    LinkTokenInterface public immutable link;
    uint256 public subscriptionId;
    Raffle public raffle;
    bool public initialized;
    bool public cancelled;

    event RaffleCreated(address indexed raffle, uint256 indexed subscriptionId);

    constructor(
        address vrfCoordinator,
        address linkToken,
        address admin
    ) ConfirmedOwner(admin) {
        require(vrfCoordinator.code.length > 0, "Invalid coordinator");
        require(linkToken.code.length > 0, "Invalid LINK token");
        coordinator = IVRFCoordinatorV2Plus(vrfCoordinator);
        link = LinkTokenInterface(linkToken);
    }

    function createRaffle(
        uint256 entranceFee,
        uint256 interval,
        bytes32 keyHash,
        uint32 callbackGasLimit,
        uint256 fundAmount
    ) external onlyOwner returns (Raffle createdRaffle) {
        require(!initialized, "Raffle already created");
        initialized = true;

        // This ID is consumed inside this same on-chain transaction.
        subscriptionId = coordinator.createSubscription();
        _fundSubscription(fundAmount);
        createdRaffle = new Raffle(
            entranceFee,
            interval,
            address(coordinator),
            keyHash,
            subscriptionId,
            callbackGasLimit
        );
        raffle = createdRaffle;
        coordinator.addConsumer(subscriptionId, address(createdRaffle));
        createdRaffle.transferOwnership(owner());
        emit RaffleCreated(address(createdRaffle), subscriptionId);
    }

    function fundSubscription(
        uint256 amount
    ) external onlyOwner activeSubscription {
        _fundSubscription(amount);
    }

    function addConsumer(
        address consumer
    ) external onlyOwner activeSubscription {
        coordinator.addConsumer(subscriptionId, consumer);
    }

    function removeConsumer(
        address consumer
    ) external onlyOwner activeSubscription {
        coordinator.removeConsumer(subscriptionId, consumer);
    }

    /// @notice Refunds the subscription to the setup owner, subject to coordinator rules.
    function cancelSubscription() external onlyOwner activeSubscription {
        cancelled = true;
        coordinator.cancelSubscription(subscriptionId, owner());
    }

    /// @notice The new owner must accept on the coordinator using subscriptionId().
    function requestSubscriptionOwnerTransfer(
        address newOwner
    ) external onlyOwner activeSubscription {
        require(newOwner != address(0), "Invalid new owner");
        coordinator.requestSubscriptionOwnerTransfer(subscriptionId, newOwner);
    }

    /// @notice Recover LINK accidentally transferred directly to this setup contract.
    function recoverLink() external onlyOwner {
        require(
            link.transfer(owner(), link.balanceOf(address(this))),
            "LINK recovery failed"
        );
    }

    function _fundSubscription(uint256 amount) private {
        require(amount > 0, "Funding must be positive");
        require(
            link.transferFrom(owner(), address(this), amount),
            "LINK transfer failed"
        );
        require(
            link.transferAndCall(
                address(coordinator),
                amount,
                abi.encode(subscriptionId)
            ),
            "LINK funding failed"
        );
    }

    modifier activeSubscription() {
        require(initialized && !cancelled, "Subscription is not active");
        _;
    }
}
