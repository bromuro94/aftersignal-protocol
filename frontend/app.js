"use strict";
/* AfterSignal v2 frontend — static, no dependencies.
   Live paths: injected wallet (window.ethereum), heartbeat tx 0x3defb962,
   vault ETH balance via public Base Sepolia RPC. Everything else demo-labeled. */
const BASE_SEPOLIA = 84532;
const RPC_URL = "https://sepolia.base.org";
const HEARTBEAT_SELECTOR = "0x3defb962"; // heartbeat()
const DAY = 86400000;
const COLORS = ["#4ade80", "#38bdf8", "#fbbf24", "#c084fc", "#fb7185", "#2dd4bf", "#f97316", "#a3e635"];
const $ = (id) => document.getElementById(id);
const isAddress = (a) => /^0x[0-9a-fA-F]{40}$/.test((a || "").trim());
const short = (a) => (isAddress(a) ? a.slice(0, 6) + "…" + a.slice(-4) : a || "—");
const fmtUSD = (n) => n.toLocaleString("en-US", { style: "currency", currency: "USD" });
const fmtDate = (t) => new Date(t).toLocaleDateString("en-GB", { day: "numeric", month: "short", year: "numeric" });

const state = {
  demo: true,
  account: null,
  chainId: null,
  inactivityDays: 90,
  graceDays: 14,
  lastHeartbeat: Date.now() - 68 * DAY, // demo: Warning tier
  beneficiaries: [
    { address: "0x1111111111111111111111111111111111111111", pct: 50 },
    { address: "0x2222222222222222222222222222222222222222", pct: 30 },
    { address: "0x3333333333333333333333333333333333333333", pct: 20 },
  ],
  guardians: [
    { address: "0xAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA", name: "Guardian A (demo)", status: "attested" },
    { address: "0xBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBB", name: "Guardian B (demo)", status: "idle" },
    { address: "0xCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCC", name: "Guardian C (demo)", status: "idle" },
  ],
  threshold: 2,
  attestations: 1,
  vetoes: 0,
  liveEth: null,
  portfolio: [
    { symbol: "ETH", name: "Ether", amount: 1.25, price: 3420.0, underlying: 3420.0 },
    { symbol: "mAAPL", name: "Tokenized Apple", amount: 12.5, price: 237.4, underlying: 232.9 },
    { symbol: "mTSLA", name: "Tokenized Tesla", amount: 8.0, price: 251.2, underlying: 248.5 },
    { symbol: "mSPY", name: "Tokenized S&P 500 ETF", amount: 4.2, price: 598.7, underlying: 601.3 },
  ],
  feed: [],
  wizardStep: 0,
};

let toastTimer = null;
function toast(msg, isError) {
  const el = $("toast");
  el.textContent = msg;
  el.className = "toast" + (isError ? " error" : "");
  clearTimeout(toastTimer);
  toastTimer = setTimeout(() => el.classList.add("hidden"), 4600);
}
function addFeed(tag, title, detail) {
  state.feed.unshift({ tag, title, detail: detail || "", at: Date.now() });
  renderFeed();
}
function renderFeed() {
  $("feedMode").textContent = state.demo ? "Simulated events" : "Live session events";
  $("activityFeed").innerHTML = state.feed.length
    ? state.feed.map((e) =>
        "<li><time>" + new Date(e.at).toLocaleString("en-GB", { day: "numeric", month: "short", hour: "2-digit", minute: "2-digit" }) +
        "</time><span class='tag'>" + e.tag + "</span><div><p>" + e.title + "</p>" +
        (e.detail ? "<small>" + e.detail + "</small>" : "") + "</div></li>").join("")
    : "<li><p class='muted'>No events yet in this session.</p></li>";
}

/* ---------- countdown / tier / timeline ---------- */
function timing() {
  const deadline = state.lastHeartbeat + state.inactivityDays * DAY;
  const graceEnd = deadline + state.graceDays * DAY;
  return { deadline, graceEnd };
}
function tierOf(now) {
  const { deadline, graceEnd } = timing();
  if (now >= graceEnd) return "releasable";
  if (now >= deadline) return "grace";
  const frac = (now - state.lastHeartbeat) / (state.inactivityDays * DAY);
  if (frac >= 0.75) return "warning";
  if (frac >= 0.45) return "watch";
  return "safe";
}
function fmtCountdown(ms) {
  if (ms <= 0) return "Passed";
  const s = Math.floor(ms / 1000);
  const d = Math.floor(s / 86400), h = Math.floor((s % 86400) / 3600), m = Math.floor((s % 3600) / 60), sec = s % 60;
  return d > 0 ? d + "d " + h + "h " + m + "m" : h + "h " + m + "m " + sec + "s";
}
function renderStatus() {
  const now = Date.now();
  const { deadline, graceEnd } = timing();
  const tier = tierOf(now);
  const labels = { safe: "Safe", watch: "Watch", warning: "Warning", grace: "Grace period", releasable: "Releasable" };
  const badge = $("tierBadge");
  badge.textContent = labels[tier];
  badge.className = "tier " + tier;
  $("countDeadline").textContent = fmtCountdown(deadline - now);
  $("countGrace").textContent = fmtCountdown(graceEnd - now);
  $("deadlineDate").textContent = fmtDate(deadline);
  $("graceDate").textContent = fmtDate(graceEnd);
  $("lastHeartbeat").textContent = fmtDate(state.lastHeartbeat);
  const agoDays = Math.max(0, Math.floor((now - state.lastHeartbeat) / DAY));
  $("heartbeatAgo").textContent = agoDays + " day" + (agoDays === 1 ? "" : "s") + " ago" + (state.demo ? " (simulated)" : "");
  const total = graceEnd - state.lastHeartbeat;
  const pct = Math.min(100, Math.max(0, ((now - state.lastHeartbeat) / total) * 100));
  $("progressBar").style.width = pct + "%";
  $("tlFill").style.width = pct + "%";
  $("tlStart").textContent = fmtDate(state.lastHeartbeat);
  $("tlDeadline").textContent = fmtDate(deadline) + " · +" + state.inactivityDays + "d";
  $("tlGrace").textContent = fmtDate(graceEnd) + " · +" + state.graceDays + "d grace";
  const setDot = (id, at) => { $(id).className = "dot" + (now >= at ? " passed" : (at - now < 7 * DAY ? " current" : "")); };
  setDot("tlDeadlineDot", deadline); setDot("tlGraceDot", graceEnd); setDot("tlReleaseDot", graceEnd);
  const msgs = {
    safe: "Owner is active. The vault stays locked; each heartbeat resets the clock.",
    watch: "No heartbeat for a while. A heartbeat now resets the inactivity clock.",
    warning: "Approaching the deadline. Send a heartbeat, or guardians should check on the owner.",
    grace: "Deadline passed — grace period is running. Guardians may attest the owner is alive or veto release.",
    releasable: "Grace ended with no heartbeat or veto. The Reactive RSC can release; beneficiaries claim via pull payments.",
  };
  $("statusText").textContent = msgs[tier];
  const noveltyCountdown = $("noveltyCountdown");
  if (noveltyCountdown) noveltyCountdown.textContent = fmtCountdown(deadline - now) + (state.demo ? " (simulated)" : "");
}

/* ---------- beneficiaries ---------- */
function validateBeneficiaries(list) {
  const errors = [];
  const seen = new Set();
  let sum = 0;
  list.forEach((b, i) => {
    if (!isAddress(b.address)) errors.push("Row " + (i + 1) + ": invalid address");
    else if (seen.has(b.address.toLowerCase())) errors.push("Row " + (i + 1) + ": duplicate address");
    else seen.add(b.address.toLowerCase());
    const pct = Number(b.pct);
    if (!Number.isFinite(pct) || pct <= 0 || pct > 100) errors.push("Row " + (i + 1) + ": % must be 1–100");
    else sum += pct;
  });
  if (!list.length) errors.push("Add at least one beneficiary");
  if (Math.abs(sum - 100) > 0.001) errors.push("Splits total " + sum + "% — must equal exactly 100%");
  return { ok: errors.length === 0, errors, sum };
}
function beneficiaryRowsHTML(list, prefix) {
  return list.map((b, i) =>
    "<div class='person-row'><span class='swatch' style='background:" + COLORS[i % COLORS.length] + "'></span>" +
    "<input class='mono " + (isAddress(b.address) ? "" : "invalid") + "' data-" + prefix + "-addr='" + i + "' value='" + b.address + "' placeholder='0x… beneficiary address' aria-label='Beneficiary " + (i + 1) + " address' spellcheck='false'>" +
    "<input type='number' min='0' max='100' step='0.5' data-" + prefix + "-pct='" + i + "' value='" + b.pct + "' aria-label='Beneficiary " + (i + 1) + " percent'>" +
    "<button class='icon-btn' data-" + prefix + "-remove='" + i + "' aria-label='Remove beneficiary " + (i + 1) + "'>×</button></div>").join("");
}
function renderBeneficiaries() {
  $("beneficiaryList").innerHTML = beneficiaryRowsHTML(state.beneficiaries, "ben");
  $("wizardBeneficiaries").innerHTML = beneficiaryRowsHTML(state.beneficiaries, "wizben");
  const v = validateBeneficiaries(state.beneficiaries);
  $("splitBar").innerHTML = state.beneficiaries.map((b, i) =>
    "<div style='background:" + COLORS[i % COLORS.length] + ";width:" + Math.max(0, Math.min(100, Number(b.pct) || 0)) + "%' title='" + short(b.address) + " — " + b.pct + "%'></div>").join("");
  const msg = v.ok ? "✓ Splits valid — 100% across " + state.beneficiaries.length + " beneficiaries." : v.errors.join(" · ");
  [$("splitValidation"), $("wizardSplitValidation")].forEach((el) => { el.textContent = msg; el.className = "validation " + (v.ok ? "ok" : "err"); });
  bindBeneficiaryInputs("ben"); bindBeneficiaryInputs("wizben");
}
function bindBeneficiaryInputs(prefix) {
  document.querySelectorAll("[data-" + prefix + "-addr]").forEach((input) => {
    input.addEventListener("input", () => { state.beneficiaries[Number(input.dataset[prefix + "Addr"])].address = input.value.trim(); renderBeneficiariesSoft(prefix); });
  });
  document.querySelectorAll("[data-" + prefix + "-pct]").forEach((input) => {
    input.addEventListener("input", () => { state.beneficiaries[Number(input.dataset[prefix + "Pct"])].pct = Number(input.value); renderBeneficiariesSoft(prefix); });
  });
  document.querySelectorAll("[data-" + prefix + "-remove]").forEach((btn) => {
    btn.addEventListener("click", () => {
      if (state.beneficiaries.length <= 1) return toast("Keep at least one beneficiary.", true);
      state.beneficiaries.splice(Number(btn.dataset[prefix + "Remove"]), 1);
      renderBeneficiaries();
    });
  });
}
/* Re-render validation/bar without stealing focus from the input being typed in. */
function renderBeneficiariesSoft(activePrefix) {
  const v = validateBeneficiaries(state.beneficiaries);
  $("splitBar").innerHTML = state.beneficiaries.map((b, i) =>
    "<div style='background:" + COLORS[i % COLORS.length] + ";width:" + Math.max(0, Math.min(100, Number(b.pct) || 0)) + "%'></div>").join("");
  const msg = v.ok ? "✓ Splits valid — 100% across " + state.beneficiaries.length + " beneficiaries." : v.errors.join(" · ");
  [$("splitValidation"), $("wizardSplitValidation")].forEach((el) => { el.textContent = msg; el.className = "validation " + (v.ok ? "ok" : "err"); });
  const other = activePrefix === "ben" ? "wizardBeneficiaries" : "beneficiaryList";
  $(other).innerHTML = beneficiaryRowsHTML(state.beneficiaries, activePrefix === "ben" ? "wizben" : "ben");
  bindBeneficiaryInputs(activePrefix === "ben" ? "wizben" : "ben");
}

/* ---------- guardians ---------- */
function renderGuardians() {
  $("guardianThreshold").textContent = state.threshold + "-of-" + state.guardians.length;
  $("guardianState").textContent = state.attestations + " attestation(s), " + state.vetoes + " veto(es); threshold " + state.threshold + ".";
  $("guardianList").innerHTML = state.guardians.map((g) =>
    "<div class='guardian'><div><b>" + g.name + "</b><small class='mono'>" + short(g.address) + "</small></div>" +
    "<span class='status-chip " + g.status + "'>" + (g.status === "attested" ? "Attested alive" : g.status === "vetoed" ? "Vetoed" : "No action") + "</span></div>").join("");
  $("wizardGuardians").innerHTML = state.guardians.map((g, i) =>
    "<div class='person-row' style='grid-template-columns:1fr 34px'><input class='mono " + (isAddress(g.address) ? "" : "invalid") + "' data-guard-addr='" + i + "' value='" + g.address + "' placeholder='0x… guardian address' aria-label='Guardian " + (i + 1) + " address' spellcheck='false'>" +
    "<button class='icon-btn' data-guard-remove='" + i + "' aria-label='Remove guardian " + (i + 1) + "'>×</button></div>").join("");
  document.querySelectorAll("[data-guard-addr]").forEach((input) => {
    input.addEventListener("input", () => {
      const g = state.guardians[Number(input.dataset.guardAddr)];
      g.address = input.value.trim(); g.name = "Guardian " + short(g.address);
      input.classList.toggle("invalid", !isAddress(g.address));
      validateWizardGuardians();
    });
    input.addEventListener("change", renderGuardians);
  });
  document.querySelectorAll("[data-guard-remove]").forEach((btn) => {
    btn.addEventListener("click", () => {
      if (state.guardians.length <= 1) return toast("Keep at least one guardian.", true);
      state.guardians.splice(Number(btn.dataset.guardRemove), 1);
      if (state.threshold > state.guardians.length) state.threshold = state.guardians.length;
      $("wizardThreshold").value = state.threshold;
      renderGuardians();
    });
  });
  validateWizardGuardians();
}
function validateWizardGuardians() {
  const el = $("wizardGuardianValidation");
  if (!el) return true;
  const seen = new Set(); const errors = [];
  state.guardians.forEach((g, i) => {
    if (!isAddress(g.address)) errors.push("Guardian " + (i + 1) + ": invalid address");
    else if (seen.has(g.address.toLowerCase())) errors.push("Guardian " + (i + 1) + ": duplicate");
    else seen.add(g.address.toLowerCase());
  });
  if (state.threshold < 1 || state.threshold > state.guardians.length) errors.push("Threshold must be between 1 and " + state.guardians.length);
  el.textContent = errors.length ? errors.join(" · ") : "✓ " + state.threshold + "-of-" + state.guardians.length + " guardian set valid.";
  el.className = "validation " + (errors.length ? "err" : "ok");
  return errors.length === 0;
}

/* ---------- portfolio ---------- */
function renderPortfolio() {
  const rows = state.portfolio.map((a) => {
    const amount = a.symbol === "ETH" && state.liveEth !== null ? state.liveEth : a.amount;
    const value = amount * a.price;
    const premium = a.underlying ? ((a.price - a.underlying) / a.underlying) * 100 : 0;
    return { ...a, amount, value, premium };
  });
  const total = rows.reduce((s, r) => s + r.value, 0);
  $("portfolioBody").innerHTML = rows.map((r) =>
    "<tr><td class='asset'><b>" + r.symbol + "</b><small>" + r.name + (r.symbol === "ETH" && state.liveEth !== null ? " · live balance" : state.demo ? " · simulated" : "") + "</small></td>" +
    "<td>" + r.amount.toLocaleString("en-US", { maximumFractionDigits: 4 }) + "</td>" +
    "<td>" + fmtUSD(r.price) + "</td><td>" + fmtUSD(r.underlying) + "</td>" +
    "<td class='" + (r.premium >= 0 ? "premium-up" : "premium-down") + "'>" + (r.premium >= 0 ? "+" : "") + r.premium.toFixed(2) + "%</td>" +
    "<td><b>" + fmtUSD(r.value) + "</b></td><td>" + (total ? ((r.value / total) * 100).toFixed(1) : "0") + "%</td></tr>").join("");
  $("portfolioTotal").textContent = fmtUSD(total);
  $("portfolioNote").textContent = state.demo
    ? "Simulated balances and prices in demo mode. Premium = tokenized price vs underlying reference."
    : "ETH amount is live when read from RPC; token balances/prices remain simulated until token contracts are configured.";
  $("ethBalance").textContent = state.liveEth !== null ? state.liveEth.toFixed(6) + " ETH" : (state.demo ? "1.250000 ETH" : "—");
  $("ethBalanceNote").textContent = state.liveEth !== null ? "(live, Base Sepolia RPC)" : state.demo ? "(demo)" : "(enter vault address and read)";
}

/* ---------- wallet ---------- */
function renderWallet() {
  const badge = $("networkBadge");
  $("walletAddr").textContent = state.account ? short(state.account) : "Not connected";
  $("ownerAddr").textContent = state.account ? short(state.account) : (state.demo ? "0x0wner…demo" : "—");
  $("connectBtn").textContent = state.account ? short(state.account) : "Connect wallet";
  if (!state.account) { badge.textContent = "Not connected"; badge.className = "pill muted"; $("networkWarn").classList.add("hidden"); return; }
  if (state.chainId === BASE_SEPOLIA) { badge.textContent = "Base Sepolia · 84532"; badge.className = "pill ok"; $("networkWarn").classList.add("hidden"); }
  else { badge.textContent = "Chain " + state.chainId + " — wrong network"; badge.className = "pill bad"; $("networkWarn").classList.remove("hidden"); }
}
async function connectWallet() {
  if (!window.ethereum) return toast("No injected wallet found. Install MetaMask or open in a wallet browser — demo mode still works.", true);
  try {
    const accounts = await window.ethereum.request({ method: "eth_requestAccounts" });
    state.account = accounts[0] || null;
    state.chainId = parseInt(await window.ethereum.request({ method: "eth_chainId" }), 16);
    renderWallet();
    if (state.chainId !== BASE_SEPOLIA) toast("Connected, but on chain " + state.chainId + ". Switch to Base Sepolia (84532).", true);
    else { toast("Wallet connected on Base Sepolia: " + short(state.account)); addFeed("Wallet", "Wallet connected", short(state.account) + " on Base Sepolia"); }
  } catch (e) { toast("Wallet connection rejected or failed: " + (e.message || e), true); }
}
async function switchChain() {
  if (!window.ethereum) return toast("No injected wallet found.", true);
  try {
    await window.ethereum.request({ method: "wallet_switchEthereumChain", params: [{ chainId: "0x14a34" }] }); // 84532
  } catch (e) { toast("Could not switch network: " + (e.message || e), true); }
}

/* ---------- heartbeat + balance ---------- */
async function sendHeartbeat() {
  const vault = $("vaultAddress").value.trim();
  if (state.account && isAddress(vault)) {
    if (state.chainId !== BASE_SEPOLIA) return toast("Switch to Base Sepolia (84532) before sending a heartbeat.", true);
    try {
      const hash = await window.ethereum.request({
        method: "eth_sendTransaction",
        params: [{ from: state.account, to: vault, data: HEARTBEAT_SELECTOR }],
      });
      state.lastHeartbeat = Date.now(); renderStatus();
      addFeed("Heartbeat", "Heartbeat transaction sent", hash);
      toast("Heartbeat sent: " + hash.slice(0, 14) + "…");
    } catch (e) { toast("Heartbeat transaction rejected or failed: " + (e.message || e), true); }
    return;
  }
  state.lastHeartbeat = Date.now(); renderStatus();
  addFeed("Heartbeat", "Demo heartbeat recorded", "Connect wallet + set vault address to send heartbeat() on-chain");
  toast("Demo mode — simulated heartbeat. Clock reset. Connect a wallet and enter a vault address for a real heartbeat() transaction.");
}
async function readBalance() {
  const vault = $("vaultAddress").value.trim();
  if (!isAddress(vault)) return toast("Enter a valid vault address (0x + 40 hex chars) to read its live ETH balance.", true);
  $("readBalanceBtn").disabled = true;
  try {
    const res = await fetch(RPC_URL, {
      method: "POST", headers: { "Content-Type": "application/json" },
      body: JSON.stringify({ jsonrpc: "2.0", id: 1, method: "eth_getBalance", params: [vault, "latest"] }),
    });
    const json = await res.json();
    if (json.error || !json.result) throw new Error((json.error && json.error.message) || "RPC returned no result");
    state.liveEth = Number(BigInt(json.result)) / 1e18;
    renderPortfolio();
    addFeed("Balance", "Live vault balance read", short(vault) + " holds " + state.liveEth.toFixed(6) + " ETH (Base Sepolia)");
    toast("Live balance: " + state.liveEth.toFixed(6) + " ETH");
  } catch (e) { toast("Balance read failed: " + (e.message || e), true); }
  finally { $("readBalanceBtn").disabled = false; }
}

/* ---------- wizard ---------- */
function renderWizard() {
  document.querySelectorAll(".wizard-pane").forEach((p) => p.classList.toggle("hidden", Number(p.dataset.pane) !== state.wizardStep));
  document.querySelectorAll("#wizardSteps li").forEach((li, i) => {
    li.className = i === state.wizardStep ? "active" : i < state.wizardStep ? "done" : "";
  });
  $("wizardBack").disabled = state.wizardStep === 0;
  $("wizardNext").textContent = state.wizardStep === 3 ? (state.demo ? "Create vault (demo)" : "Create vault") : "Continue";
  $("wizardTimingSummary").textContent = "If no heartbeat for " + state.inactivityDays + " days, a " + state.graceDays +
    "-day grace period opens (guardian veto window). Release becomes possible " + (state.inactivityDays + state.graceDays) + " days after the last heartbeat.";
  if (state.wizardStep === 3) {
    $("wizardReview").innerHTML = "<div class='review-grid'>" +
      "<div><h3>Beneficiaries</h3><ul>" + state.beneficiaries.map((b) => "<li class='mono'>" + short(b.address) + " — " + b.pct + "%</li>").join("") + "</ul></div>" +
      "<div><h3>Guardians</h3><p>" + state.threshold + "-of-" + state.guardians.length + " threshold</p><ul>" + state.guardians.map((g) => "<li class='mono'>" + short(g.address) + "</li>").join("") + "</ul></div>" +
      "<div><h3>Timing</h3><p>Inactivity " + state.inactivityDays + "d · grace " + state.graceDays + "d · release after " + (state.inactivityDays + state.graceDays) + "d of silence</p></div>" +
      "<div><h3>Release</h3><p>Reactive RSC callback on Base Sepolia; beneficiaries claim by pull payment.</p></div></div>";
  }
}
function wizardNext() {
  if (state.wizardStep === 0 && !validateBeneficiaries(state.beneficiaries).ok)
    return toast("Fix beneficiary splits first: valid unique addresses totaling exactly 100%.", true);
  if (state.wizardStep === 1 && !validateWizardGuardians())
    return toast("Fix the guardian set and threshold first.", true);
  if (state.wizardStep === 2) syncTimingFromWizard();
  if (state.wizardStep === 3) {
    addFeed("Vault", state.demo ? "Demo vault created (simulated)" : "Vault creation requested",
      state.beneficiaries.length + " beneficiaries · " + state.threshold + "-of-" + state.guardians.length + " guardians · " + state.inactivityDays + "d + " + state.graceDays + "d grace");
    toast(state.demo ? "Demo mode — vault creation simulated. No transaction sent." : "Configuration ready. Deploy/configure the vault contract, then paste its address in the dashboard.");
    document.getElementById("dashboard").scrollIntoView({ behavior: "smooth" });
    return;
  }
  state.wizardStep++; renderWizard();
}
function syncTimingFromWizard() {
  state.inactivityDays = Math.max(1, Number($("wizardInactivity").value) || 90);
  state.graceDays = Math.max(0, Number($("wizardGrace").value) || 0);
  $("inactivityDays").value = state.inactivityDays; $("graceDays").value = state.graceDays;
  renderStatus();
}

/* ---------- Reactive activity (simulated in demo mode) ---------- */
const reactive = {
  paused: false,
  visible: false,
  counted: false,
  tick: 0,
  /* Simulated demo totals — never presented as live chain data. */
  metrics: {
    reactiveTx: 12847,
    callbacksRequested: 3912,
    callbacksExecuted: 3897,
    vaultsWatched: 248,
    chainsMonitored: 3,
    guardianSignals: 864,
    priceAlerts: 127,
    crossChainHeartbeats: 5431,
  },
  fleet: [
    { name: "DeadlineWatcher", status: "active", statusLabel: "Active",
      role: "Watches inactivity deadlines and grace windows; requests the release callback when both expire.",
      subscriptions: ["Vault deadline events · Base Sepolia", "CRON schedule · Reactive Lasna"],
      reactions: 4210, lastReactionAt: Date.now() - 2 * 60000,
      lastReaction: "CRON scan checked watched vault deadlines" },
    { name: "GuardianMirror", status: "active", statusLabel: "Active",
      role: "Mirrors guardian attestations and vetoes across chains so every vault copy sees the same signals.",
      subscriptions: ["GuardianAttested / GuardianVetoed · Base Sepolia", "GuardianAttested / GuardianVetoed · Arbitrum Sepolia"],
      reactions: 864, lastReactionAt: Date.now() - 9 * 60000,
      lastReaction: "Attestation mirrored to Reactive Lasna" },
    { name: "ActivityDetector", status: "active", statusLabel: "Active",
      role: "Detects owner activity and heartbeats, resetting inactivity concern before deadlines approach.",
      subscriptions: ["Heartbeat events · Base Sepolia", "Owner activity events · Arbitrum Sepolia"],
      reactions: 3186, lastReactionAt: Date.now() - 4 * 60000,
      lastReaction: "Owner heartbeat detected; clock reset" },
    { name: "PriceWatcher", status: "watching", statusLabel: "Watching",
      role: "Tracks tokenized-stock premiums against underlying references and alerts on threshold breaches.",
      subscriptions: ["Price oracle updates · Base Sepolia", "Premium threshold checks · Reactive Lasna"],
      reactions: 127, lastReactionAt: Date.now() - 17 * 60000,
      lastReaction: "mTSLA premium crossed alert threshold" },
    { name: "HeartbeatAggregator", status: "active", statusLabel: "Active",
      role: "Aggregates cross-chain heartbeats into one liveness signal the deadline logic can trust.",
      subscriptions: ["Heartbeat events · Base Sepolia + Arbitrum Sepolia", "CRON aggregation window · Reactive Lasna"],
      reactions: 4460, lastReactionAt: Date.now() - 1 * 60000,
      lastReaction: "Heartbeat aggregated from Arbitrum Sepolia" },
  ],
  reactions: [],
};
const REACTION_TEMPLATES = [
  { rsc: "HeartbeatAggregator", route: "Arbitrum Sepolia → Reactive Lasna",
    title: "Cross-chain heartbeat aggregated", detail: "Owner liveness confirmed; inactivity clock reset (simulated)",
    inc: { crossChainHeartbeats: 1 } },
  { rsc: "DeadlineWatcher", route: "Reactive Lasna CRON",
    title: "Deadline scan completed", detail: "Watched vaults checked against deadline + grace windows (simulated)",
    inc: {} },
  { rsc: "GuardianMirror", route: "Base Sepolia → Reactive Lasna",
    title: "Guardian attestation mirrored", detail: "Callback requested and executed on destination (simulated)",
    inc: { guardianSignals: 1, callbacksRequested: 1, callbacksExecuted: 1 } },
  { rsc: "ActivityDetector", route: "Base Sepolia → Reactive Lasna",
    title: "Owner activity detected", detail: "Heartbeat event reacted to; warning tier cleared (simulated)",
    inc: { crossChainHeartbeats: 1 } },
  { rsc: "PriceWatcher", route: "Base Sepolia → Reactive Lasna",
    title: "Price alert raised", detail: "Tokenized-stock premium moved past its alert threshold (simulated)",
    inc: { priceAlerts: 1, callbacksRequested: 1, callbacksExecuted: 1 } },
  { rsc: "DeadlineWatcher", route: "Reactive Lasna → Base Sepolia",
    title: "Grace-window callback executed", detail: "Vault entered grace; guardians notified to attest or veto (simulated)",
    inc: { callbacksRequested: 1, callbacksExecuted: 1 } },
  { rsc: "GuardianMirror", route: "Arbitrum Sepolia → Base Sepolia",
    title: "Guardian veto mirrored", detail: "Release blocked pending threshold review (simulated)",
    inc: { guardianSignals: 1, callbacksRequested: 1, callbacksExecuted: 1 } },
  { rsc: "HeartbeatAggregator", route: "Base Sepolia → Reactive Lasna",
    title: "Heartbeat window closed", detail: "Liveness signals aggregated for this CRON window (simulated)",
    inc: { crossChainHeartbeats: 1 } },
];
const fmtInt = (n) => Math.round(n).toLocaleString("en-US");
function relTime(at) {
  const s = Math.max(0, Math.floor((Date.now() - at) / 1000));
  if (s < 45) return "just now";
  const m = Math.floor(s / 60);
  return m < 60 ? m + "m ago" : Math.floor(m / 60) + "h ago";
}
function setCounterValues(values) {
  document.querySelectorAll("[data-metric]").forEach((el) => {
    const v = values[el.dataset.metric];
    el.textContent = v === null || v === undefined ? "—" : fmtInt(v);
  });
  const m = reactive.metrics;
  $("callbackSuccessRate").textContent = state.demo
    ? (m.callbacksRequested ? ((m.callbacksExecuted / m.callbacksRequested) * 100).toFixed(1) : "—") + "% success rate · simulated"
    : "Awaiting live indexer — no simulated numbers shown";
}
function animateCounters() {
  if (!state.demo) return setCounterValues({});
  const target = { ...reactive.metrics };
  const reduced = window.matchMedia && window.matchMedia("(prefers-reduced-motion: reduce)").matches;
  if (reduced) return setCounterValues(target);
  const start = performance.now(), duration = 1400;
  const frame = (now) => {
    if (!state.demo) return setCounterValues({});
    const p = Math.min(1, (now - start) / duration);
    const eased = 1 - Math.pow(1 - p, 3);
    const current = {};
    Object.keys(target).forEach((k) => { current[k] = target[k] * eased; });
    setCounterValues(current);
    if (p < 1) requestAnimationFrame(frame);
  };
  requestAnimationFrame(frame);
}
function renderFleet() {
  $("rscFleet").innerHTML = reactive.fleet.map((rsc) =>
    "<article class='card fleet-card'><div class='fleet-head'><h4>" + rsc.name + "</h4>" +
    "<span class='rsc-status " + (state.demo ? rsc.status : "offline") + "'>" + (state.demo ? rsc.statusLabel : "Not connected") + "</span></div>" +
    "<p>" + rsc.role + "</p>" +
    "<dl class='fleet-meta'>" +
    "<div><dt>Subscriptions (" + rsc.subscriptions.length + ")</dt><dd><ul>" +
      rsc.subscriptions.map((s) => "<li>" + s + "</li>").join("") + "</ul></dd></div>" +
    "<div><dt>Last reaction" + (state.demo ? " (simulated)" : "") + "</dt><dd>" +
      (state.demo ? relTime(rsc.lastReactionAt) + " — " + rsc.lastReaction : "Awaiting live indexer") + "</dd></div>" +
    "<div><dt>Reactions" + (state.demo ? " (simulated)" : "") + "</dt><dd>" +
      (state.demo ? fmtInt(rsc.reactions) : "—") + "</dd></div>" +
    "</dl></article>").join("");
}
function renderReactionFeed(scrollToEnd) {
  const feed = $("reactionFeed");
  if (!state.demo) {
    feed.innerHTML = "<li><p class='muted'>Live reaction feed not connected. Turn demo mode on for the clearly labeled simulated feed.</p></li>";
    return;
  }
  feed.innerHTML = reactive.reactions.map((e) =>
    "<li><time>" + new Date(e.at).toLocaleTimeString("en-GB", { hour: "2-digit", minute: "2-digit", second: "2-digit" }) +
    "</time><span class='tag'>" + e.rsc + "</span><div><p>" + e.title + "</p><small>" + e.detail +
    "</small></div><span class='route'>" + e.route + "</span></li>").join("");
  if (scrollToEnd) feed.scrollTop = feed.scrollHeight;
}
function renderReactiveMode(animate) {
  $("reactiveModeBadge").textContent = state.demo ? "Simulated metrics (demo)" : "Live metrics not connected";
  $("reactiveModeBadge").className = "pill" + (state.demo ? " warn-pill" : " muted");
  $("reactiveModeNote").textContent = state.demo
    ? "Demo mode: every number and feed entry below is simulated and labeled as such."
    : "Demo mode is off: simulated numbers are hidden until a live Reactive indexer is connected.";
  $("reactionFeedMode").textContent = state.demo ? (reactive.paused ? "Simulated · paused" : "Simulated · live-ish") : "Not connected";
  $("reactionFeedNote").textContent = state.demo
    ? "Simulated live feed — new reactions are appended as the demo fleet reacts."
    : "No live indexer connected, so no reactions are shown rather than inventing them.";
  $("reactionPauseBtn").disabled = !state.demo;
  $("reactionPauseBtn").textContent = reactive.paused ? "Resume feed" : "Pause feed";
  $("reactionPauseBtn").setAttribute("aria-pressed", String(reactive.paused));
  renderFleet();
  renderReactionFeed(false);
  if (!state.demo) setCounterValues({});
  else if (animate === false) setCounterValues(reactive.metrics);
  else if (reactive.visible) animateCounters();
  else setCounterValues(Object.fromEntries(Object.keys(reactive.metrics).map((k) => [k, 0])));
}
function tickReaction() {
  if (!state.demo || reactive.paused) return;
  const t = REACTION_TEMPLATES[reactive.tick % REACTION_TEMPLATES.length];
  reactive.tick++;
  reactive.metrics.reactiveTx += 1 + (reactive.tick % 3);
  Object.entries(t.inc).forEach(([k, v]) => { reactive.metrics[k] += v; });
  const rsc = reactive.fleet.find((f) => f.name === t.rsc);
  if (rsc) { rsc.reactions++; rsc.lastReactionAt = Date.now(); rsc.lastReaction = t.title; }
  reactive.reactions.push({ rsc: t.rsc, route: t.route, title: t.title, detail: t.detail, at: Date.now() });
  if (reactive.reactions.length > 30) reactive.reactions.splice(0, reactive.reactions.length - 30);
  setCounterValues(reactive.metrics);
  renderFleet();
  renderReactionFeed(true);
}
function initReactive() {
  const now = Date.now();
  reactive.reactions = [
    { ...REACTION_TEMPLATES[4], at: now - 17 * 60000 },
    { ...REACTION_TEMPLATES[2], at: now - 9 * 60000 },
    { ...REACTION_TEMPLATES[3], at: now - 4 * 60000 },
    { ...REACTION_TEMPLATES[1], at: now - 2 * 60000 },
    { ...REACTION_TEMPLATES[0], at: now - 60000 },
  ];
  $("reactionPauseBtn").addEventListener("click", () => {
    reactive.paused = !reactive.paused;
    renderReactiveMode(false);
  });
  renderReactiveMode();
  const counters = $("reactiveCounters");
  if ("IntersectionObserver" in window) {
    const observer = new IntersectionObserver((entries) => {
      if (entries.some((e) => e.isIntersecting)) {
        reactive.visible = true;
        if (state.demo && !reactive.counted) { reactive.counted = true; animateCounters(); }
        observer.disconnect();
      }
    }, { threshold: 0.25 });
    observer.observe(counters);
  } else {
    reactive.visible = true; reactive.counted = true; animateCounters();
  }
  setInterval(tickReaction, 4200);
}

/* ---------- Novelty: proof-of-life mesh, graduated release, encrypted will, policies (all simulated) ---------- */
const novelty = {
  triggeredAt: null,
  challenged: false,
  shares: 0,
  unlocked: false,
  polFeed: [],
  signals: {
    wallet: { label: "Any-chain wallet activity", at: Date.now() - 68 * DAY },
    guardian: { label: "Guardian attestation", at: Date.now() - 12 * DAY },
    signed: { label: "Signed-message heartbeat", at: Date.now() - 68 * DAY },
    voice: { label: "Voice check-in hash", at: Date.now() - 74 * DAY },
  },
  policies: {
    ETH: { mode: "in-kind", slippage: 1, premiumCheck: false, premiumThreshold: 1.5 },
    mAAPL: { mode: "liquidate", slippage: 1, premiumCheck: true, premiumThreshold: 1.5 },
    mTSLA: { mode: "in-kind", slippage: 1, premiumCheck: true, premiumThreshold: 2 },
    mSPY: { mode: "liquidate", slippage: 0.5, premiumCheck: true, premiumThreshold: 1 },
  },
};
function signalAge(at) {
  const days = Math.floor((Date.now() - at) / DAY);
  if (days <= 0) return "just now (simulated)";
  return days + " day" + (days === 1 ? "" : "s") + " ago (simulated)";
}
function renderPol() {
  let fresh = 0;
  Object.entries(novelty.signals).forEach(([key, signal]) => {
    const isFresh = Date.now() - signal.at <= 30 * DAY;
    if (isFresh) fresh++;
    const status = $("polStatus-" + key);
    status.textContent = isFresh ? "Fresh" : "Stale";
    status.className = "status-chip " + (isFresh ? "fresh" : "stale");
    $("polLast-" + key).textContent = signalAge(signal.at);
  });
  $("polScore").textContent = fresh + "/4 fresh signals (" + Math.round((fresh / 4) * 100) + "%, simulated)";
}
function renderPolFeed() {
  $("polFeed").innerHTML = novelty.polFeed.length
    ? novelty.polFeed.map((e) =>
        "<li><time>" + new Date(e.at).toLocaleString("en-GB", { day: "numeric", month: "short", hour: "2-digit", minute: "2-digit" }) +
        "</time><span class='tag'>Proof of life</span><div><p>" + e.title + "</p><small>" + e.detail + "</small></div></li>").join("")
    : "<li><p class='muted'>No check-ins yet in this demo session.</p></li>";
}
function simulateCheckIn(key) {
  if (!state.demo) return toast("Turn demo mode on to simulate a proof-of-life check-in.", true);
  const signal = novelty.signals[key];
  if (!signal) return;
  signal.at = Date.now();
  if (key === "voice") $("polVoiceHash").textContent = "0x" + Date.now().toString(16).slice(-4) + "…demo";
  state.lastHeartbeat = Date.now();
  renderStatus(); renderPol();
  const detail = "Simulated " + signal.label.toLowerCase() + " signal — inactivity countdown reset";
  novelty.polFeed.unshift({ title: signal.label + " check-in (demo)", detail, at: Date.now() });
  renderPolFeed();
  addFeed("Proof of life", signal.label + " check-in simulated (demo)", "Inactivity countdown reset; no transaction sent");
  toast("Demo check-in simulated via " + signal.label + ". Countdown reset — no transaction sent.");
}
function renderRelease() {
  const t = novelty.triggeredAt;
  $("releaseState").textContent = t
    ? "Trigger simulated on " + fmtDate(t) + " (T0). Tranche 1 is claimable; later tranches unlock on schedule unless challenged."
    : "Not triggered — schedule shown relative to a future trigger (T0). Simulated.";
  const windows = [[0, 30], [30, 90], [90, 180]];
  windows.forEach(([from, to], i) => {
    $("trancheDate" + (i + 1)).textContent = t
      ? fmtDate(t + from * DAY) + " → " + fmtDate(t + to * DAY)
      : "T0" + (from ? "+" + from + "d" : "") + " → T0+" + to + "d";
  });
  const setTranche = (n, text, cls) => {
    const el = $("trancheStatus" + n);
    el.textContent = text;
    el.className = "status-chip" + (cls ? " " + cls : "");
  };
  if (!t) { setTranche(1, "Pending trigger"); setTranche(2, "Pending trigger"); setTranche(3, "Pending trigger"); }
  else if (novelty.challenged) {
    setTranche(1, "Claimable", "claimable");
    setTranche(2, "Frozen — challenged", "challenged");
    setTranche(3, "Frozen — challenged", "challenged");
  } else {
    setTranche(1, "Claimable now", "claimable");
    setTranche(2, "Locked until " + fmtDate(t + 30 * DAY), "locked");
    setTranche(3, "Locked until " + fmtDate(t + 90 * DAY), "locked");
  }
  const challenge = $("challengeStatus");
  challenge.textContent = novelty.challenged
    ? "Guardian challenge simulated: tranches 2 and 3 are frozen pending guardian review. Tranche 1 already released for immediate expenses. (Demo)"
    : t ? "Guardian challenge windows: days 0–7, 23–30 and 83–90 from T0. No challenge simulated yet."
    : "";
  challenge.className = "validation " + (novelty.challenged ? "err" : "");
}
function renderWill() {
  $("keyShareBar").style.width = Math.min(100, (novelty.shares / 2) * 100) + "%";
  $("keyShareText").textContent = Math.min(novelty.shares, 2) + " of 2 required shares submitted (" +
    novelty.shares + "-of-3 guardians, simulated).";
  ["A", "B", "C"].forEach((letter, i) => {
    const el = $("shareStatus" + letter);
    const submitted = i < novelty.shares;
    el.textContent = submitted ? "Share submitted" : "Share withheld";
    el.className = "status-chip" + (submitted ? " submitted" : "");
  });
  [1, 2, 3].forEach((n) => {
    $("letter" + n).classList.toggle("unlocked", novelty.unlocked);
    const status = $("letterStatus" + n);
    status.textContent = novelty.unlocked ? "Unlocked (demo)" : "Sealed";
    status.className = "status-chip" + (novelty.unlocked ? " unlocked" : "");
  });
  $("willState").textContent = novelty.unlocked
    ? "Demo unlock complete: simulated trigger + 2-of-3 guardian shares met, so the placeholder letters above are readable. No real decryption happened."
    : novelty.triggeredAt
      ? "Trigger simulated — letters stay sealed until 2-of-3 guardian key shares are submitted (" + Math.min(novelty.shares, 2) + "/2 so far)."
      : "Letters are sealed. They unlock in this demo only after a simulated trigger plus 2-of-3 guardian key shares.";
}
function maybeUnlockWill() {
  if (novelty.triggeredAt && novelty.shares >= 2 && !novelty.unlocked) {
    novelty.unlocked = true;
    addFeed("Encrypted will", "Letters unlocked (demo)", "Simulated trigger + 2-of-3 guardian key shares; placeholder text only");
    toast("Demo letters unlocked — simulated trigger and 2-of-3 key shares met. No real decryption happened.");
  }
  renderWill();
}
function policyPreview(asset, policy) {
  const premium = asset.underlying ? ((asset.price - asset.underlying) / asset.underlying) * 100 : 0;
  if (policy.mode === "in-kind")
    return { premium, html: "<span class='go'>Transfer in-kind</span> — beneficiaries receive " + asset.symbol + " by split" };
  if (policy.premiumCheck && Math.abs(premium) > policy.premiumThreshold)
    return { premium, html: "<span class='hold'>Hold liquidation</span> — premium " + (premium >= 0 ? "+" : "") + premium.toFixed(2) +
      "% breaches the " + policy.premiumThreshold + "% check; fall back to in-kind until it normalizes" };
  return { premium, html: "<span class='go'>Liquidate</span> — sell with max " + policy.slippage + "% slippage, distribute proceeds by split" };
}
function renderPolicies() {
  let inKind = 0, liquidate = 0, holds = 0;
  $("policyBody").innerHTML = state.portfolio.map((asset) => {
    const policy = novelty.policies[asset.symbol] ||
      (novelty.policies[asset.symbol] = { mode: "in-kind", slippage: 1, premiumCheck: true, premiumThreshold: 1.5 });
    const preview = policyPreview(asset, policy);
    if (policy.mode === "in-kind") inKind++; else liquidate++;
    if (preview.html.includes("Hold liquidation")) holds++;
    return "<tr><td class='asset'><b>" + asset.symbol + "</b><small>" + asset.name + " · simulated</small></td>" +
      "<td><span class='segmented' role='group' aria-label='" + asset.symbol + " release policy'>" +
        "<button data-policy-mode='" + asset.symbol + ":in-kind' class='" + (policy.mode === "in-kind" ? "active" : "") + "' aria-pressed='" + (policy.mode === "in-kind") + "'>In-kind</button>" +
        "<button data-policy-mode='" + asset.symbol + ":liquidate' class='" + (policy.mode === "liquidate" ? "active" : "") + "' aria-pressed='" + (policy.mode === "liquidate") + "'>Liquidate</button></span></td>" +
      "<td><select class='policy-select' data-policy-slippage='" + asset.symbol + "' aria-label='" + asset.symbol + " slippage cap'" +
        (policy.mode === "in-kind" ? " disabled title='Only applies when liquidating'" : "") + ">" +
        [0.5, 1, 2, 5].map((v) => "<option value='" + v + "'" + (policy.slippage === v ? " selected" : "") + ">" + v + "%</option>").join("") +
        "</select></td>" +
      "<td><span class='premium-toggle'><button class='switch" + (policy.premiumCheck ? " on" : "") + "' role='switch' aria-checked='" + policy.premiumCheck +
        "' aria-label='" + asset.symbol + " premium check' data-policy-premium='" + asset.symbol + "'><span></span></button>±" + policy.premiumThreshold + "%</span></td>" +
      "<td class='" + (preview.premium >= 0 ? "premium-up" : "premium-down") + "'>" + (preview.premium >= 0 ? "+" : "") + preview.premium.toFixed(2) + "%</td>" +
      "<td class='execution-preview'>" + preview.html + "</td></tr>";
  }).join("");
  $("policySummary").textContent = "Demo policy preview: " + inKind + " asset(s) transfer in-kind, " + liquidate +
    " liquidate" + (holds ? ", " + holds + " liquidation(s) currently held by the premium check" : "") + ". Nothing is saved on-chain.";
  document.querySelectorAll("[data-policy-mode]").forEach((btn) => btn.addEventListener("click", () => {
    const [symbol, mode] = btn.dataset.policyMode.split(":");
    novelty.policies[symbol].mode = mode;
    renderPolicies();
    addFeed("Policy", symbol + " release policy set to " + (mode === "in-kind" ? "transfer in-kind" : "liquidate") + " (demo)", "Local preview only — nothing saved on-chain");
  }));
  document.querySelectorAll("[data-policy-slippage]").forEach((select) => select.addEventListener("change", () => {
    novelty.policies[select.dataset.policySlippage].slippage = Number(select.value);
    renderPolicies();
    addFeed("Policy", select.dataset.policySlippage + " slippage cap set to " + select.value + "% (demo)", "Local preview only — nothing saved on-chain");
  }));
  document.querySelectorAll("[data-policy-premium]").forEach((btn) => btn.addEventListener("click", () => {
    const policy = novelty.policies[btn.dataset.policyPremium];
    policy.premiumCheck = !policy.premiumCheck;
    renderPolicies();
    addFeed("Policy", btn.dataset.policyPremium + " premium check " + (policy.premiumCheck ? "enabled" : "disabled") + " (demo)", "Local preview only — nothing saved on-chain");
  }));
}
function renderNoveltyMode() {
  $("noveltyModeBadge").textContent = state.demo ? "Simulated novelty demo" : "Demo off — simulations disabled";
  $("noveltyModeBadge").className = "pill" + (state.demo ? " warn-pill" : " muted");
  $("noveltyModeNote").textContent = state.demo
    ? "Demo mode: every signal, letter, date and policy below is simulated and labeled as such — nothing here sends a transaction."
    : "Demo mode is off: simulation buttons are disabled and no simulated signal, trigger or unlock will be presented as real.";
  document.querySelectorAll(".novelty-demo-btn").forEach((btn) => { btn.disabled = !state.demo; });
}
function initNovelty() {
  novelty.polFeed = [
    { title: "Guardian attestation check-in (demo)", detail: "Simulated guardian attestation signal — countdown reset at the time", at: novelty.signals.guardian.at },
    { title: "Voice check-in hash anchored (demo)", detail: "Simulated hash-only check-in; no audio left the device", at: novelty.signals.voice.at },
  ];
  document.querySelectorAll("[data-pol]").forEach((btn) =>
    btn.addEventListener("click", () => simulateCheckIn(btn.dataset.pol)));
  $("simulateTriggerBtn").addEventListener("click", () => {
    if (!state.demo) return;
    if (novelty.triggeredAt) return toast("Release trigger already simulated — reset to run it again (demo).");
    novelty.triggeredAt = Date.now(); novelty.challenged = false;
    renderRelease(); maybeUnlockWill();
    addFeed("Graduated release", "Release trigger simulated (demo)", "Tranche 1 (25%) claimable; 25% at +30d, 50% at +90d");
    toast("Demo trigger simulated. Tranche 1 (25%) is claimable; later tranches stay locked behind challenge windows.");
  });
  $("simulateChallengeBtn").addEventListener("click", () => {
    if (!state.demo) return;
    if (!novelty.triggeredAt) return toast("Simulate the release trigger first, then a guardian can challenge it (demo).", true);
    if (novelty.challenged) return toast("Guardian challenge already simulated (demo).");
    novelty.challenged = true;
    renderRelease();
    addFeed("Graduated release", "Guardian challenge simulated (demo)", "Tranches 2 and 3 frozen pending guardian review");
    toast("Demo guardian challenge recorded — tranches 2 and 3 frozen pending review.");
  });
  $("resetReleaseBtn").addEventListener("click", () => {
    novelty.triggeredAt = null; novelty.challenged = false; novelty.unlocked = false;
    renderRelease(); renderWill();
    toast("Graduated-release demo reset. Letters re-sealed.");
  });
  $("submitShareBtn").addEventListener("click", () => {
    if (!state.demo) return;
    if (novelty.shares >= 3) return toast("All 3 guardian shares already submitted (demo).");
    novelty.shares++;
    addFeed("Encrypted will", "Guardian key share submitted (demo)", novelty.shares + "-of-3 shares; 2 required" +
      (novelty.triggeredAt ? "" : "; still awaiting a trigger"));
    maybeUnlockWill();
    if (!novelty.unlocked) toast("Demo key share submitted: " + novelty.shares + "-of-3 (2 required" +
      (novelty.triggeredAt ? ")." : ", plus a trigger)."));
  });
  $("unlockWillBtn").addEventListener("click", () => {
    if (!state.demo) return;
    if (!novelty.triggeredAt) novelty.triggeredAt = Date.now();
    novelty.shares = Math.max(novelty.shares, 2);
    renderRelease(); maybeUnlockWill();
  });
  $("resetWillBtn").addEventListener("click", () => {
    novelty.shares = 0; novelty.unlocked = false;
    renderWill();
    toast("Encrypted-will demo re-sealed: key shares reset to 0-of-3.");
  });
  renderPol(); renderPolFeed(); renderRelease(); renderWill(); renderPolicies(); renderNoveltyMode();
}

/* ---------- demo mode / scenarios ---------- */
function setDemo(on) {
  state.demo = on;
  const t = $("demoToggle");
  t.classList.toggle("on", on); t.setAttribute("aria-checked", String(on));
  $("demoBanner").classList.toggle("hidden", !on);
  renderPortfolio(); renderFeed(); renderWallet(); renderWizard(); renderReactiveMode(); renderNoveltyMode(); renderStatus();
  toast(on ? "Demo mode on — simulated data, clearly labeled." : "Demo mode off — live wallet/RPC paths only; token data stays simulated until configured.");
}
function setScenario(name) {
  if (!state.demo) setDemo(true);
  const offsets = { safe: 8, warning: 68, grace: state.inactivityDays + 5, releasable: state.inactivityDays + state.graceDays + 2 };
  state.lastHeartbeat = Date.now() - (offsets[name] || 8) * DAY;
  renderStatus();
  addFeed("Demo", "Scenario set: " + name, "Simulated last heartbeat " + offsets[name] + " days ago");
}

/* ---------- init ---------- */
function init() {
  state.feed = [
    { tag: "Heartbeat", title: "Owner heartbeat recorded (simulated)", detail: "Inactivity clock reset", at: Date.now() - 68 * DAY },
    { tag: "Guardian", title: "Guardian A attested owner alive (simulated)", detail: "1 of 2 required attestations", at: Date.now() - 12 * DAY },
    { tag: "Deposit", title: "Tokenized stocks deposited (simulated)", detail: "mAAPL, mTSLA and mSPY added to the vault", at: Date.now() - 80 * DAY },
    { tag: "Reactive", title: "RSC subscription active (simulated)", detail: "Watching vault events + CRON on Reactive Lasna", at: Date.now() - 90 * DAY },
  ];
  renderBeneficiaries(); renderGuardians(); renderPortfolio(); renderStatus(); renderWallet(); renderFeed(); renderWizard(); initReactive(); initNovelty();
  setInterval(renderStatus, 1000);

  $("connectBtn").addEventListener("click", connectWallet);
  $("switchChainBtn").addEventListener("click", switchChain);
  $("heartbeatBtn").addEventListener("click", sendHeartbeat);
  $("readBalanceBtn").addEventListener("click", readBalance);
  $("demoToggle").addEventListener("click", () => setDemo(!state.demo));
  document.querySelectorAll("[data-scenario]").forEach((b) => b.addEventListener("click", () => setScenario(b.dataset.scenario)));
  $("addBeneficiaryBtn").addEventListener("click", () => { state.beneficiaries.push({ address: "", pct: 0 }); renderBeneficiaries(); });
  $("wizardAddBeneficiary").addEventListener("click", () => { state.beneficiaries.push({ address: "", pct: 0 }); renderBeneficiaries(); });
  $("wizardAddGuardian").addEventListener("click", () => { state.guardians.push({ address: "", name: "New guardian", status: "idle" }); renderGuardians(); });
  $("wizardThreshold").addEventListener("input", (e) => { state.threshold = Number(e.target.value) || 1; renderGuardians(); });
  $("wizardInactivity").addEventListener("input", syncTimingFromWizard);
  $("wizardGrace").addEventListener("input", syncTimingFromWizard);
  $("wizardBack").addEventListener("click", () => { if (state.wizardStep > 0) { state.wizardStep--; renderWizard(); } });
  $("wizardNext").addEventListener("click", wizardNext);
  $("applyConfigBtn").addEventListener("click", () => {
    state.inactivityDays = Math.max(1, Number($("inactivityDays").value) || 90);
    state.graceDays = Math.max(0, Number($("graceDays").value) || 0);
    $("wizardInactivity").value = state.inactivityDays; $("wizardGrace").value = state.graceDays;
    renderStatus(); renderWizard();
    toast("Timing applied: " + state.inactivityDays + "d inactivity + " + state.graceDays + "d grace.");
  });
  $("attestBtn").addEventListener("click", () => {
    const g = state.guardians.find((x) => x.status !== "attested");
    if (!g) return toast("All guardians have already attested (demo).");
    g.status = "attested"; state.attestations = state.guardians.filter((x) => x.status === "attested").length;
    renderGuardians();
    addFeed("Guardian", g.name + " attested owner alive (demo)", state.attestations + "-of-" + state.threshold + " required");
    toast(state.attestations >= state.threshold ? "Attestation threshold reached (demo) — release concern cleared." : "Attestation recorded (demo): " + state.attestations + "/" + state.threshold + ".");
  });
  $("vetoBtn").addEventListener("click", () => {
    const g = state.guardians.find((x) => x.status !== "vetoed");
    if (!g) return toast("All guardians have already vetoed (demo).");
    g.status = "vetoed"; state.vetoes = state.guardians.filter((x) => x.status === "vetoed").length;
    renderGuardians();
    addFeed("Guardian", g.name + " vetoed release (demo)", state.vetoes + " veto(es) recorded");
    toast(state.vetoes >= state.threshold ? "Veto threshold reached (demo) — release blocked." : "Veto recorded (demo): " + state.vetoes + "/" + state.threshold + ".");
  });
  if (window.ethereum && window.ethereum.on) {
    window.ethereum.on("accountsChanged", (accounts) => { state.account = accounts[0] || null; renderWallet(); });
    window.ethereum.on("chainChanged", (chainId) => { state.chainId = parseInt(chainId, 16); renderWallet(); });
  }
}
document.addEventListener("DOMContentLoaded", init);
