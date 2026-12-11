#requires -Version 5.1
# Test harness only. Deployment itself uses a single forge script invocation.
# Start a dedicated node: anvil --port 18545 --chain-id 11155111 --hardfork amsterdam --disable-code-size-limit --gas-limit 200000000 --silent
[CmdletBinding()]
param([string]$RpcUrl = 'http://127.0.0.1:18545')
$ErrorActionPreference = 'Stop'
if (-not ([Uri]$RpcUrl).IsLoopback) { throw 'Integration tests require a loopback Anvil node.' }
$projectRoot = (Resolve-Path (Join-Path $PSScriptRoot '../..')).Path

function Run-TestCommand([string]$Tool, [string[]]$Arguments) {
    if ($Tool -eq 'forge') {
        $Arguments = @($Arguments[0], '--offline') + $Arguments[1..($Arguments.Length - 1)]
        if ($Arguments[0] -eq 'script') { $Arguments += '--disable-external-identification' }
    }
    $ErrorActionPreference = 'Continue'
    $PSNativeCommandUseErrorActionPreference = $false
    $output = & $Tool @Arguments 2>&1 | Out-String
    if ($LASTEXITCODE -ne 0) {
        $safeOutput = $output -replace 'https?://\S+', '<RPC endpoint>'
        $safeOutput = $safeOutput -replace '(?i)0x[0-9a-f]{64}', '<32-byte value>'
        $safeOutput = $safeOutput -replace '\b[0-9]{60,78}\b', '<uint256 value>'
        throw ($Tool + ' ' + $Arguments[0] + " failed.`n" + $safeOutput)
    }
    return $output.Trim()
}
function Assert-Test([bool]$Condition, [string]$Message) {
    if (-not $Condition) { throw $Message }
}
function Call-TestRpc([string]$Method, [object[]]$Parameters) {
    $body = @{ jsonrpc = '2.0'; id = 1; method = $Method; params = @($Parameters) } | ConvertTo-Json -Depth 8 -Compress
    $response = Invoke-RestMethod -Uri $RpcUrl -Method Post -ContentType 'application/json' -Body $body
    if ($response.error) { throw $response.error.message }
    return $response.result
}

$previousKey = $env:PRIVATE_KEY
$previousRpc = $env:SEPOLIA_RPC_URL
$previousId = $env:VRF_SUBSCRIPTION_ID
$previousBroadcast = $env:FOUNDRY_BROADCAST
$testKey = '0xac0974bec39a17e36ba4a6b4d238ff944bacb478cbed5efcae784d7bf4f2ff80'
$owner = '0xf39Fd6e51aad88F6F4ce6aB8827279cffFb92266'
$coordinator = '0x9DdfaCa8183c41ad55329BdeeD9F6A8d53168B1B'
$link = '0x779877A7B0D9E8603169DdbD7836e478b4624789'
Push-Location $projectRoot
try {
    $env:PRIVATE_KEY = $testKey
    $env:SEPOLIA_RPC_URL = $RpcUrl
    $env:VRF_SUBSCRIPTION_ID = '0'
    $env:FOUNDRY_BROADCAST = $null
    Assert-Test ((Call-TestRpc 'web3_clientVersion' @()) -match 'anvil') 'Expected an Anvil test node.'
    Assert-Test ((Run-TestCommand 'cast' @('chain-id', '--rpc-url', $RpcUrl)) -eq '11155111') 'Expected chain ID 11155111.'
    $null = Call-TestRpc 'anvil_reset' @()

    $mockDeployment = Run-TestCommand 'forge' @('create', 'lib/chainlink-evm/contracts/src/v0.8/vrf/mocks/VRFCoordinatorV2_5Mock.sol:VRFCoordinatorV2_5Mock', '--rpc-url', $RpcUrl, '--private-key', $testKey, '--broadcast', '--json', '--constructor-args', '100000000000000000', '1000000000', '4000000000000000')
    $deployed = $mockDeployment | ConvertFrom-Json
    $code = Run-TestCommand 'cast' @('code', $deployed.deployedTo, '--rpc-url', $RpcUrl)
    $null = Call-TestRpc 'anvil_setCode' @($coordinator, $code)
    $code = Run-TestCommand 'forge' @('inspect', 'test/mocks/SepoliaLinkMock.sol:SepoliaLinkMock', 'deployedBytecode')
    $null = Call-TestRpc 'anvil_setCode' @($link, $code)
    $null = Run-TestCommand 'cast' @('send', $link, 'mint(address,uint256)', $owner, '1000000000000000000', '--rpc-url', $RpcUrl, '--private-key', $testKey)

    $fixtureRoot = Join-Path $projectRoot ('cache/solidity-workflow-test/' + [Guid]::NewGuid().ToString('N'))
    $null = New-Item -ItemType Directory -Path $fixtureRoot -Force
    Copy-Item -LiteralPath (Join-Path $projectRoot 'src') -Destination $fixtureRoot -Recurse
    Copy-Item -LiteralPath (Join-Path $projectRoot 'script') -Destination $fixtureRoot -Recurse
    $libraryRoot = ($projectRoot -replace '\\', '/') + '/lib'
    $config = @(
        '[profile.default]', 'src = "src"', 'out = "out"', 'evm_version = "amsterdam"', 'experimental = true',
        ('libs = ["' + $libraryRoot + '"]'), 'remappings = [',
        ('"forge-std/=' + $libraryRoot + '/forge-std/src/",'),
        ('"@chainlink/contracts/=' + $libraryRoot + '/chainlink-evm/contracts/",'),
        ('"@openzeppelin/contracts@4.9.6/=' + $libraryRoot + '/openzeppelin-contracts-4.9.6/contracts/",'),
        ']', '[rpc_endpoints]', 'sepolia = "${SEPOLIA_RPC_URL}"'
    ) -join "`n"
    [IO.File]::WriteAllText((Join-Path $fixtureRoot 'foundry.toml'), $config)
    $fixtureEnv = Join-Path $fixtureRoot '.env'
    $envContent = "SEPOLIA_RPC_URL=$RpcUrl`nPRIVATE_KEY=$testKey`nVRF_SUBSCRIPTION_ID=0`n"
    [IO.File]::WriteAllText($fixtureEnv, $envContent)
    Set-Location $fixtureRoot

    $scriptArgs = @('script', 'script/DeployRaffle.s.sol:DeployRaffle', '--rpc-url', 'sepolia', '--slow', '--non-interactive')
    Write-Host 'Simulating the Solidity deployment...'
    $null = Run-TestCommand 'forge' $scriptArgs
    Assert-Test ((Run-TestCommand 'cast' @('call', $coordinator, 's_currentSubNonce()(uint64)', '--rpc-url', $RpcUrl)) -eq '0') 'Simulation sent a transaction.'

    Write-Host 'Broadcasting one forge script invocation...'
    $null = Run-TestCommand 'forge' ($scriptArgs + '--broadcast')
    $artifact = [IO.File]::ReadAllText((Join-Path $fixtureRoot 'broadcast/DeployRaffle.s.sol/11155111/run-latest.json')) | ConvertFrom-Json
    Assert-Test ($artifact.transactions.Count -eq 4) 'Expected setup deployment, approval, atomic creation and ownership acceptance.'
    Assert-Test ($artifact.receipts.Count -eq 4) 'Expected four confirmed transactions.'
    foreach ($receipt in $artifact.receipts) { Assert-Test ([string]$receipt.status -in @('0x1', '1')) 'A transaction reverted.' }
    $setup = @($artifact.transactions | Where-Object { $_.contractName -eq 'RaffleSetup' })[0].contractAddress
    $raffle = Run-TestCommand 'cast' @('call', $setup, 'raffle()(address)', '--rpc-url', $RpcUrl)
    $subHex = Run-TestCommand 'cast' @('call', $setup, 'subscriptionId()', '--rpc-url', $RpcUrl)
    $subId = [System.Numerics.BigInteger]::Parse('0' + $subHex.Substring(2), [Globalization.NumberStyles]::AllowHexSpecifier).ToString()
    Assert-Test ((Run-TestCommand 'cast' @('call', $raffle, 'getSubscriptionId()', '--rpc-url', $RpcUrl)) -eq $subHex) 'Raffle stored a simulated ID.'
    Assert-Test ((Run-TestCommand 'cast' @('call', $raffle, 'owner()(address)', '--rpc-url', $RpcUrl)) -eq $owner) 'Raffle ownership was not handed to the wallet.'
    Assert-Test ((Run-TestCommand 'cast' @('call', $setup, 'owner()(address)', '--rpc-url', $RpcUrl)) -eq $owner) 'Wallet does not control setup.'
    $subscription = Run-TestCommand 'cast' @('call', $coordinator, 'getSubscription(uint256)(uint96,uint96,uint64,address,address[])', $subId, '--rpc-url', $RpcUrl, '--json')
    Assert-Test ($subscription -match $setup -and $subscription -match $raffle -and $subscription -match '250000000000000000') 'Subscription funding, ownership or consumer is wrong.'
    $topic = Run-TestCommand 'cast' @('keccak', 'SubscriptionCreated(uint256,address)')
    $events = @($artifact.receipts.logs | Where-Object { $_.address -eq $coordinator -and $_.topics[0] -eq $topic })
    Assert-Test ($events.Count -eq 1 -and $events[0].topics[1] -eq $subHex) 'Stored ID does not match the mined SubscriptionCreated event.'
    Assert-Test ((Run-TestCommand 'cast' @('call', $link, 'allowance(address,address)(uint256)', $owner, $setup, '--rpc-url', $RpcUrl)) -eq '0') 'LINK allowance was not consumed.'
    Assert-Test ([IO.File]::ReadAllText($fixtureEnv) -ceq $envContent) 'Deployment altered .env.'
    $runtime = Run-TestCommand 'cast' @('code', $setup, '--rpc-url', $RpcUrl)
    Assert-Test ((($runtime.Length - 2) / 2) -le 24576) 'Setup exceeds the deployed code size limit.'
    $null = Run-TestCommand 'forge' ($scriptArgs + @('--broadcast', '--resume', '--private-key', $testKey))
    Assert-Test ((Run-TestCommand 'cast' @('call', $coordinator, 's_currentSubNonce()(uint64)', '--rpc-url', $RpcUrl)) -eq '1') 'Resume created an extra subscription.'
    Write-Output 'Integration passed: one Solidity command, mined ID, LINK funding, both owners, consumer registration, code size and resume.'
} finally {
    $env:PRIVATE_KEY = $previousKey
    $env:SEPOLIA_RPC_URL = $previousRpc
    $env:VRF_SUBSCRIPTION_ID = $previousId
    $env:FOUNDRY_BROADCAST = $previousBroadcast
    Pop-Location
}
