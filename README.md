# Foundry Raffle

Solidity နဲ့ Foundry သုံးထားတဲ့ lottery project ဖြစ်ပြီး winner ရွေးဖို့ Chainlink VRF v2.5 ကို အသုံးပြုပါတယ်။

## စတင်အသုံးပြုရန်

```powershell
git submodule update --init --recursive
Copy-Item .env.example .env
```

`.env` မှာ `SEPOLIA_RPC_URL` နဲ့ `0x` ပါတဲ့ `PRIVATE_KEY` ထည့်ပါ။ Subscription အသစ် အလိုအလျောက်ဖန်တီးဖို့ `VRF_SUBSCRIPTION_ID=0` ထားပါ။ Foundry နဲ့ Solc 0.8.37 လိုအပ်ပြီး Sepolia အတွက် Amsterdam EVM setting သတ်မှတ်ထားပါတယ်။

## စမ်းသပ်ရန်

```powershell
forge test
forge test --fork-url sepolia --disable-external-identification
```

## Sepolia ပေါ် deploy လုပ်ရန်

Wallet မှာ gas အတွက် Sepolia ETH နဲ့ အနည်းဆုံး `0.25 LINK` ရှိရပါမယ်။

```powershell
forge script script/DeployRaffle.s.sol:DeployRaffle --rpc-url sepolia --broadcast --slow --disable-external-identification
```

Command တစ်ကြိမ်နဲ့ subscription ဖန်တီး၊ LINK ဖြည့်၊ Raffle deploy လုပ်ပြီး consumer ထည့်ပေးပါတယ်။ Subscription ကို wallet ထိန်းချုပ်တဲ့ `RaffleSetup` က ပိုင်ပါတယ်။ ID `0` နဲ့ အသစ်ပြန် run တိုင်း deployment အသစ် ဖန်တီးပါတယ်။

Entry fee က `0.01 ETH`၊ interval က `180 seconds` ဖြစ်ပါတယ်။ Draw အလိုအလျောက်လုပ်ဖို့ Chainlink Automation ကို သီးခြား register လုပ်ရပါမယ်။ လက်ရှိ deployed addresses နဲ့ subscription ID ကို [deployments/sepolia.json](deployments/sepolia.json) မှာ ကြည့်နိုင်ပါတယ်။
# foundry-smart-contract-lottery-f23
