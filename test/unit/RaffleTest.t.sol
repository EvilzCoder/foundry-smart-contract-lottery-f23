//SPDX-License-Identifier: UNLICENSED

pragma solidity ^0.8.18;

import {Test, console} from "forge-std/Test.sol";
import {DeployRaffle} from "../../script/DeployRaffle.s.sol";
import {Raffle} from "../../src/Raffle.sol";
import {HelperConfig} from "../../script/HelperConfig.s.sol";
import {Vm} from "forge-std/Vm.sol";
import {VRFCoordinatorV2_5Mock} from "@chainlink/contracts/src/v0.8/vrf/mocks/VRFCoordinatorV2_5Mock.sol";
import {IVRFCoordinatorV2PlusInternal} from "@chainlink/contracts/src/v0.8/vrf/dev/interfaces/IVRFCoordinatorV2PlusInternal.sol";

interface IVRFCoordinatorV2_5Fork is IVRFCoordinatorV2PlusInternal {
    error NoCorrespondingRequest();

    function owner() external view returns (address);

    function registerProvingKey(
        uint256[2] calldata publicProvingKey,
        uint64 maxGas
    ) external;
}

contract RaffleTest is Test {
    uint256 entranceFee;
    uint256 interval;
    address vrfCoordinator;
    bytes32 keyHash;
    uint256 subscriptionId;
    uint32 callbackGasLimit;
    uint256 deployerKey;

    address public PLAYER = makeAddr("player");
    uint256 public constant STARTING_USER_BALANCE = 10 ether;
    Raffle public raffle;
    HelperConfig public helperConfig;

    function setUp() external {
        // Load the off-chain script through a cheatcode: deploying its embedded
        // mock/helper bytecode with CREATE can exceed the fork's block gas limit.
        address scriptAddress = makeAddr("raffle-deploy-script");
        vm.etch(scriptAddress, vm.getDeployedCode("DeployRaffle.s.sol:DeployRaffle"));
        vm.allowCheatcodes(scriptAddress);
        DeployRaffle deployer = DeployRaffle(scriptAddress);
        (raffle, helperConfig) = deployer.run();

        (
            entranceFee,
            interval,
            vrfCoordinator,
            keyHash,
            subscriptionId,
            callbackGasLimit,
            deployerKey
        ) = helperConfig.activeNetworkConfig();
        vm.deal(PLAYER, STARTING_USER_BALANCE);
    }

    function testRaffleInitializesInOpenState() public view {
        assert(raffle.getRaffleState() == Raffle.RaffleState.OPEN);
    }

    function testRaffleRevertsWhenYouDontPayEnough() public {
        vm.prank(PLAYER);
        console.log("Player Balance: ", PLAYER.balance);
        vm.expectRevert(Raffle.Raffle__NotEnoughETHEntered.selector);
        raffle.enterRaffle();
    }

    function testrecordPlayerWhenTheyEnterRaffle() public {
        vm.prank(PLAYER);

        raffle.enterRaffle{value: entranceFee}();
        address playerRecorded = raffle.getPlayer(0);
        assert(playerRecorded == PLAYER);
    }

    function testEmitsEventOnEntrance() public {
        vm.prank(PLAYER);
        vm.expectEmit(true, false, false, false, address(raffle));
        emit Raffle.EnterRaffle(PLAYER);
        raffle.enterRaffle{value: entranceFee}();
    }

    function testCantEnterWhenRaffleIsCalculating() public {
        vm.prank(PLAYER);
        raffle.enterRaffle{value: entranceFee}();

        vm.warp(block.timestamp + interval + 1);
        vm.roll(block.number + 1);
        raffle.performUpkeep("");

        vm.expectRevert(Raffle.Raffle__NotOpened.selector);

        vm.prank(PLAYER);
        raffle.enterRaffle{value: entranceFee}();
    }

    function testCheckUpkeepReturnsFalseIfItHasNoBalance() public {
        vm.warp(block.timestamp + interval + 1);
        vm.roll(block.number + 1);
        (bool upkeepNeeded, ) = raffle.checkUpkeep("");
        assert(!upkeepNeeded);
    }

    function testCheckUpkeepReturnsFalseIfRaffleNotOpen() public {
        vm.warp(block.timestamp + interval + 1);
        vm.roll(block.number + 1);
        vm.prank(PLAYER);
        raffle.enterRaffle{value: entranceFee}();
        raffle.performUpkeep("");
        (bool upkeepNeeded, ) = raffle.checkUpkeep("");
        assert(!upkeepNeeded);
    }

    function testPerformUpkeepCanOnlyRunIfCheckUpkeepIsTrue() public {
        vm.warp(block.timestamp + interval + 1);
        vm.roll(block.number + 1);
        vm.prank(PLAYER);
        raffle.enterRaffle{value: entranceFee}();
        (bool upkeepNeeded, ) = raffle.checkUpkeep("");
        assert(upkeepNeeded);
        raffle.performUpkeep("");
    }

    function testPerformUpkeepRevertsIfCheckUpkeepIsFalse() public {
        vm.expectRevert(
            abi.encodeWithSelector(
                Raffle.Raffle__UpkeepNotNeeded.selector,
                address(raffle).balance,
                0,
                0
            )
        );
        raffle.performUpkeep("");
    }

    modifier raffleEnteredAndTimePassed() {
        vm.warp(block.timestamp + interval + 1);
        vm.roll(block.number + 1);
        vm.prank(PLAYER);
        raffle.enterRaffle{value: entranceFee}();
        _;
    }

    function testPerformUpkeepUpdatesRaffleStateAndEmitsRequestId()
        public
        raffleEnteredAndTimePassed
    {
        vm.recordLogs();
        raffle.performUpkeep("");
        Vm.Log[] memory entries = vm.getRecordedLogs();
        bytes32 requestId = entries[1].topics[1];
        Raffle.RaffleState raffleState = raffle.getRaffleState();
        assert(uint256(requestId) > 0);
        assert(raffleState == Raffle.RaffleState.PENDING);
    }

    function testFulfillRandomWordsCanOnlyBeCalledAfterPerformUpkeep(
        uint256 randomRequestId
    ) public raffleEnteredAndTimePassed {
        if (block.chainid == 31337) {
            vm.expectRevert(VRFCoordinatorV2_5Mock.InvalidRequest.selector);
            VRFCoordinatorV2_5Mock(vrfCoordinator).fulfillRandomWords(
                randomRequestId,
                address(raffle)
            );
        } else {
            IVRFCoordinatorV2_5Fork coordinator = IVRFCoordinatorV2_5Fork(
                vrfCoordinator
            );
            Vm.Wallet memory oracle = vm.createWallet("fork-test-oracle");
            uint256[2] memory publicKey = [
                oracle.publicKeyX,
                oracle.publicKeyY
            ];

            vm.prank(coordinator.owner());
            coordinator.registerProvingKey(publicKey, 500 gwei);

            IVRFCoordinatorV2PlusInternal.Proof memory proof;
            proof.pk = publicKey;
            proof.seed = randomRequestId;
            IVRFCoordinatorV2PlusInternal.RequestCommitment memory commitment;

            vm.expectRevert(
                IVRFCoordinatorV2_5Fork.NoCorrespondingRequest.selector
            );
            coordinator.fulfillRandomWords(proof, commitment, false);
        }
    }

    function testFulfillRandomWordsPicksAWinnerResetsAndSendsMoney()
        public
        raffleEnteredAndTimePassed
    {
        uint256 additionalEntrants = 5;
        uint256 startingIndex = 1;

        for (
            uint256 i = startingIndex;
            i < startingIndex + additionalEntrants;
            i++
        ) {
            address player = makeAddr(vm.toString(i));
            hoax(player, STARTING_USER_BALANCE);
            raffle.enterRaffle{value: entranceFee}();
        }

        uint256 previousTimeStamp = raffle.getLastTimeStamp();
        uint256 prize = address(raffle).balance;
        address expectedWinner = raffle.getPlayer(1);
        uint256 winnerStartingBalance = expectedWinner.balance;

        vm.recordLogs();
        raffle.performUpkeep("");
        Vm.Log[] memory entries = vm.getRecordedLogs();
        bytes32 requestId = entries[1].topics[1];

        uint256[] memory randomWords = new uint256[](1);
        randomWords[0] = 7; // 7 % 6 players selects player 1.
        if (block.chainid == 31337) {
            VRFCoordinatorV2_5Mock(vrfCoordinator)
                .fulfillRandomWordsWithOverride(
                    uint256(requestId),
                    address(raffle),
                    randomWords
                );
        } else {
            assertTrue(
                IVRFCoordinatorV2PlusInternal(vrfCoordinator)
                    .s_requestCommitments(uint256(requestId)) != bytes32(0)
            );
            // Simulate the callback after a real forked request. This checks
            // raffle behavior, not VRF proof verification or coordinator billing.
            vm.prank(vrfCoordinator);
            raffle.rawFulfillRandomWords(uint256(requestId), randomWords);
        }

        assert(raffle.getRaffleState() == Raffle.RaffleState.OPEN);
        assertEq(raffle.getRecentWinner(), expectedWinner);
        assert(raffle.getLengthOfPlayers() == 0);
        assert(previousTimeStamp < raffle.getLastTimeStamp());
        assertEq(expectedWinner.balance, winnerStartingBalance + prize);
        assertEq(address(raffle).balance, 0);
    }
}
