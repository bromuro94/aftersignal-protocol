import { createPublicClient, createWalletClient, http, parseEther, formatEther, parseAbi } from "../sdk/node_modules/viem/_esm/index.js";
import { privateKeyToAccount } from "../sdk/node_modules/viem/_esm/accounts/index.js";
import { readFileSync, writeFileSync } from "node:fs";
const pk = process.env.PRIVATE_KEY ?? (() => { const w = JSON.parse(readFileSync(process.env.DEPLOYER_WALLET_FILE, "utf8"))[0]; return w.private_key.startsWith("0x") ? w.private_key : "0x" + w.private_key; })();
const acct = privateKeyToAccount(pk);
const RPC={eth:"https://ethereum-sepolia-rpc.publicnode.com",base:"https://sepolia.base.org",lasna:"https://lasna-rpc.rnk.dev/"};
const pub={},wal={};
for(const k in RPC){pub[k]=createPublicClient({transport:http(RPC[k])});wal[k]=createWalletClient({account:acct,transport:http(RPC[k])});}
const FLEET={rsc:"0x5ec81a00e03f5c2770626a98c8ce0ec743616af7",guardianMirror:"0xa222a355b3e34e84457c4db1b39455a7c4c42340",activityDetector:"0x3f1d9c24974f263ee7cfdcb077e66297e9391ee5",priceWatcher:"0xc19e4f09ef42694f76a1f93672b8e594e77b5f78",heartbeatAggregator:"0xba3bd7602ac2553d60b03209530c8a90b7f1ec92"};
const EMITTER="0x2965b75cce7ae8844afda98156fa1780ebc469f4", HUB="0x4c92451c3f9d278bc0bab7e81175227f80f37f2d";
const VAULTS=["0x4bd54C21b7d999093421f3b2064B00ED053deA39","0x7fcE64D5a1FF99c8d27Ac55f6A67bFE049782186","0x6390cBf962563768a1E42024d58E409c6c4D12da","0x7205C3937fa76731E2D8BC2e43C7afEd4DBB39BD","0x45a98Adf80C9Be46aab0013BE6d7Acc9baf0E8bB","0xe3eF1E715E8a26332Cf45F58e1416a06E3B905d7","0x974BDfBE04867F1ea438729Cb8E4549f5825a345","0xdC90786f0023f8B21F733fd84C83322119433726","0x40b785E80504932022A56AF04D6eEe90c1a78a82","0x47709064981473E6641528319E12dC9ec459bfAB"];
const FEEDS=["0x61473467548b0b6fc271883b7abe1a5bbff0faf1","0x0f243ed5f0041abdb3dac6ac23f18c69d78d2b98","0x9c97d5655a9c69069bdc7b9d95bb1da303205a63"];
const abi=parseAbi(["function reactions() view returns (uint256)","function callbacksRequested() view returns (uint256)","function setPaused(bool)","function coverDebt()","function megaBatch(address[] vaults, address[] feeds, int256[] answers)","function totalAlerts() view returns (uint256)","function totalBatches() view returns (uint256)","function request(address) payable"]);
const sleep=ms=>new Promise(r=>setTimeout(r,ms));
const bal=async(k,a=acct.address)=>formatEther(await pub[k].getBalance({address:a}));
async function counters(){let R=0n,C=0n,o={};for(const[k,a]of Object.entries(FLEET)){const r=await pub.lasna.readContract({address:a,abi,functionName:"reactions"});const c=await pub.lasna.readContract({address:a,abi,functionName:"callbacksRequested"});const b=await pub.lasna.getBalance({address:a});o[k]={reactions:Number(r),callbacks:Number(c),lREACT:formatEther(b)};R+=r;C+=c;}return{totalReactions:Number(R),totalCallbacks:Number(C),fleet:o};}
const phase=process.argv[2];
if(phase==="balances"){console.log("eth",await bal("eth"),"base",await bal("base"),"lasna",await bal("lasna"));console.log(JSON.stringify(await counters(),null,1));console.log("emitter batches",Number(await pub.base.readContract({address:EMITTER,abi,functionName:"totalBatches"})));}
if(phase==="load"){
  const batches=Number(process.argv[3]||10);
  const answers=FEEDS.map((_,i)=>BigInt(140e8+i*1e8));
  const hashes=[];
  for(let i=0;i<batches;i++){
    const h=await wal.base.writeContract({address:EMITTER,abi,functionName:"megaBatch",args:[VAULTS,FEEDS,answers]});
    await pub.base.waitForTransactionReceipt({hash:h});
    hashes.push(h); writeFileSync(new URL(".load-continue-hashes.json",import.meta.url),JSON.stringify(hashes,null,1));
    if(i%5===4||i===batches-1){await sleep(8000);const c=await counters();console.log(`batch ${i+1}/${batches} reactions=${c.totalReactions} callbacks=${c.totalCallbacks}`);}
    await sleep(1200);
  }
  for(let i=0;i<18;i++){await sleep(10000);const c=await counters();console.log("settle",i,c.totalReactions,c.totalCallbacks);if(c.totalReactions>=2000)break;}
  console.log(JSON.stringify(await counters(),null,1));
}
if(phase==="topup"){
  const h=await wal.eth.writeContract({address:"0x9b9BB25f1A81078C544C829c5EB7822d747Cf434",abi,functionName:"request",args:[acct.address],value:parseEther("0.018")});
  console.log("convert",h,(await pub.eth.waitForTransactionReceipt({hash:h})).status);
  await sleep(15000); console.log("lasna",await bal("lasna"));
  const shares={guardianMirror:"2.0",heartbeatAggregator:"2.2",activityDetector:"0.5",priceWatcher:"0.4"};
  for(const[k,v]of Object.entries(shares)){
    const fh=await wal.lasna.sendTransaction({to:FLEET[k],value:parseEther(v),type:"legacy",gasPrice:100000000000n});
    console.log("fund",k,v,fh,(await pub.lasna.waitForTransactionReceipt({hash:fh})).status);
    const ch=await wal.lasna.writeContract({address:FLEET[k],abi,functionName:"coverDebt",type:"legacy",gasPrice:100000000000n});
    console.log("coverDebt",k,ch,(await pub.lasna.waitForTransactionReceipt({hash:ch})).status);
  }
  console.log(JSON.stringify(await counters(),null,1));
}
if(phase==="topup2"){
  const h=await wal.base.writeContract({address:"0x2afaFD298b23b62760711756088F75B7409f5967",abi,functionName:"request",args:[acct.address],value:parseEther("0.002")});
  console.log("convert-base",h,(await pub.base.waitForTransactionReceipt({hash:h})).status);
  await sleep(20000); console.log("lasna",await bal("lasna"));
  for(const k of ["guardianMirror","heartbeatAggregator"]){
    const fh=await wal.lasna.sendTransaction({to:FLEET[k],value:parseEther("0.1"),type:"legacy",gasPrice:100000000000n});
    console.log("fund",k,fh,(await pub.lasna.waitForTransactionReceipt({hash:fh})).status);
    const ch=await wal.lasna.writeContract({address:FLEET[k],abi,functionName:"coverDebt",type:"legacy",gasPrice:100000000000n});
    console.log("coverDebt",k,ch,(await pub.lasna.waitForTransactionReceipt({hash:ch})).status);
  }
  console.log(JSON.stringify(await counters(),null,1));
}
if(phase==="pause"){
  const h=await wal.lasna.writeContract({address:FLEET.rsc,abi,functionName:"setPaused",args:[true],type:"legacy",gasPrice:100000000000n});
  console.log("pause",h,(await pub.lasna.waitForTransactionReceipt({hash:h})).status);
  console.log(JSON.stringify(await counters(),null,1));
  console.log("balances eth",await bal("eth"),"base",await bal("base"),"lasna",await bal("lasna"));
  console.log("hub alerts",Number(await pub.base.readContract({address:HUB,abi,functionName:"totalAlerts"})),"hub ETH",await bal("base",HUB));
}
