// SPDX-License-Identifier: MIT
pragma solidity ^0.8.18;

import {Test} from "forge-std/Test.sol";
import {VRFCoordinatorV2_5Mock} from "@chainlink/contracts/src/v0.8/vrf/mocks/VRFCoordinatorV2_5Mock.sol";
import {DeployRaffle} from "../../script/DeployRaffle.s.sol";
import {HelperConfig} from "../../script/HelperConfig.s.sol";
import {FundSubscription, AddConsumer} from "../../script/Interactions.s.sol";
import {Raffle} from "../../src/Raffle.sol";
import {RaffleSetup} from "../../src/RaffleSetup.sol";
import {SepoliaLinkMock} from "../mocks/SepoliaLinkMock.sol";

contract SepoliaConfigFixture {
    HelperConfig.NetworkConfig public activeNetworkConfig;

    constructor(uint256 subId, address coordinator) {
        activeNetworkConfig = HelperConfig.NetworkConfig({
            entranceFee: 0.01 ether,
            interval: 180,
            vrfCoordinator: coordinator,
            keyHash: 0x787d74caea10b2b357790d5b5247c2f63d1d91572a9846f780606e4d953677ae,
            subscriptionId: subId,
            callbackGasLimit: 500000,
            deployerKey: 12345
        });
    }
}

contract SepoliaDeployFixture is DeployRaffle {
    HelperConfig private config;

    function initialize(uint256 subId, address coordinator) external {
        require(address(config) == address(0), "Fixture already initialized");
        config = HelperConfig(address(new SepoliaConfigFixture(subId, coordinator)));
    }

    function getHelperConfig() internal view override returns (HelperConfig) {
        return config;
    }

    function getFundSubscription() internal override returns (FundSubscription) {
        address helper = address(uint160(uint256(keccak256("fixture-funding-script"))));
        vm.etch(helper, vm.getDeployedCode("Interactions.s.sol:FundSubscription"));
        vm.allowCheatcodes(helper);
        return FundSubscription(helper);
    }

    function getAddConsumer() internal override returns (AddConsumer) {
        address helper = address(uint160(uint256(keccak256("fixture-consumer-script"))));
        vm.etch(helper, vm.getDeployedCode("Interactions.s.sol:AddConsumer"));
        vm.allowCheatcodes(helper);
        return AddConsumer(helper);
    }
}

contract SepoliaDeploymentTest is Test {
    address COORDINATOR;
    address constant LINK = 0x779877A7B0D9E8603169DdbD7836e478b4624789;
    uint256 constant TEST_KEY = 12345;
    address deployer;
    VRFCoordinatorV2_5Mock coordinator;
    SepoliaLinkMock link;

    function setUp() external {
        vm.chainId(11155111);
        deployer = vm.addr(TEST_KEY);
        // Use a fresh coordinator: etching the live address leaves fork storage.
        coordinator = new VRFCoordinatorV2_5Mock(0.1 ether, 1e9, 4e15);
        COORDINATOR = address(coordinator);
        vm.etch(LINK, address(new SepoliaLinkMock()).code);
        link = SepoliaLinkMock(LINK);
        deal(LINK, deployer, 1 ether);
        vm.deal(deployer, 10 ether);
    }

    function createSubscription(address owner) internal returns (uint256 subId) {
        vm.prank(owner);
        subId = coordinator.createSubscription();
    }

    function deployScript(uint256 subId) internal returns (SepoliaDeployFixture) {
        // Scripts run off-chain; avoid charging their large embedded helper code
        // against the fork's per-transaction state-gas budget.
        address scriptAddress = makeAddr("sepolia-deploy-script");
        vm.etch(scriptAddress, vm.getDeployedCode("SepoliaDeploymentTest.t.sol:SepoliaDeployFixture"));
        vm.allowCheatcodes(scriptAddress);
        SepoliaDeployFixture script = SepoliaDeployFixture(scriptAddress);
        script.initialize(subId, COORDINATOR);
        return script;
    }

    function testDeployAutomaticallyCreatesSubscriptionAndTransfersRaffleOwnership() external {
        DeployRaffle script = deployScript(0);
        (Raffle raffle, ) = script.run();
        RaffleSetup setup = script.raffleSetup();
        (uint96 balance, , , address owner, address[] memory consumers) = coordinator.getSubscription(setup.subscriptionId());
        assertEq(balance, 0.25 ether);
        assertEq(owner, address(setup));
        assertEq(setup.owner(), deployer);
        assertEq(raffle.owner(), deployer);
        assertEq(raffle.getSubscriptionId(), setup.subscriptionId());
        assertEq(consumers.length, 1);
        assertEq(consumers[0], address(raffle));
        assertEq(link.allowance(deployer, address(setup)), 0);
        assertEq(link.balanceOf(deployer), 0.75 ether);
    }

    function testDeployFundsConfirmedSubscriptionAndAddsConsumer() external {
        uint256 subId = createSubscription(deployer);
        (Raffle raffle, ) = deployScript(subId).run();
        (uint96 balance, , , address owner, address[] memory consumers) = coordinator.getSubscription(subId);
        assertEq(balance, 0.25 ether);
        assertEq(owner, deployer);
        assertEq(consumers.length, 1);
        assertEq(consumers[0], address(raffle));
        assertEq(link.balanceOf(deployer), 0.75 ether);
    }

    function testFundingOnlyTransfersTheMissingAmount() external {
        uint256 subId = createSubscription(deployer);
        coordinator.fundSubscription(subId, 0.1 ether);
        new FundSubscription().fundSubscriptionIfNeeded(COORDINATOR, subId, TEST_KEY);
        (uint96 balance, , , , ) = coordinator.getSubscription(subId);
        assertEq(balance, 0.25 ether);
        assertEq(link.balanceOf(deployer), 0.85 ether);
    }

    function testFundingDoesNotRepeatForFundedSubscription() external {
        uint256 subId = createSubscription(deployer);
        FundSubscription funding = new FundSubscription();
        funding.fundSubscriptionIfNeeded(COORDINATOR, subId, TEST_KEY);
        funding.fundSubscriptionIfNeeded(COORDINATOR, subId, TEST_KEY);
        assertEq(link.balanceOf(deployer), 0.75 ether);
    }

    function testFundingRejectsAnotherOwnerBeforeTransferringLINK() external {
        uint256 subId = createSubscription(makeAddr("other-owner"));
        FundSubscription funding = new FundSubscription();
        vm.expectRevert(bytes("Deployer must own the subscription"));
        funding.fundSubscriptionIfNeeded(COORDINATOR, subId, TEST_KEY);
        assertEq(link.balanceOf(deployer), 1 ether);
    }

    function testDeploymentDoesNotSaveASimulatedIdIntoConfig() external {
        SepoliaDeployFixture script = deployScript(0);
        (Raffle raffle, HelperConfig config) = script.run();
        uint256[] memory ids = coordinator.getActiveSubscriptionIds(0, 1);
        (uint96 balance, , , address owner, address[] memory consumers) = coordinator.getSubscription(ids[0]);
        assertEq(balance, 0.25 ether);
        assertEq(owner, address(script.raffleSetup()));
        assertEq(consumers[0], address(raffle));
        // Only on-chain getters and mined events are authoritative for the new ID.
        (, , , , uint256 configuredId, , ) = config.activeNetworkConfig();
        assertEq(configuredId, 0);
    }
}
