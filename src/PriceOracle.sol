// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

/// @notice Chainlink AggregatorV3 interface (subset).
interface IAggregatorV3 {
    function latestRoundData() external view returns (
        uint80 roundId, int256 answer, uint256 startedAt, uint256 updatedAt, uint80 answeredInRound
    );
    function decimals() external view returns (uint8);
}

interface IERC20Meta {
    function decimals() external view returns (uint8);
    function balanceOf(address) external view returns (uint256);
}

/// @title PriceOracleAdapter
/// @notice Portfolio valuation + tokenized-stock premium checks for vaults.
/// @dev Wraps Chainlink feeds with staleness/validity guards. Valuation is
///      informational (UI, alerts, premium warnings); it never gates release,
///      so oracle failure cannot trap inheritance funds.
contract PriceOracleAdapter {
    error NotOwner();
    error ZeroAddress();
    error StalePrice(address feed, uint256 updatedAt);
    error InvalidPrice(address feed, int256 answer);
    error NoFeed(address token);

    event FeedSet(address indexed token, address indexed feed);
    event EthFeedSet(address indexed feed);
    event MaxStalenessSet(uint256 seconds_);

    address public immutable owner;
    address public ethUsdFeed;
    uint256 public maxStaleness = 1 days;
    mapping(address => address) public feedOf; // token -> USD feed
    /// @notice Reference underlying price (8dp USD) for premium checks, e.g. NVDA close.
    mapping(address => uint256) public underlyingRef8;
    event UnderlyingRefSet(address indexed token, uint256 ref8);

    constructor(address ethUsdFeed_) {
        owner = msg.sender;
        ethUsdFeed = ethUsdFeed_;
    }

    modifier onlyOwner() { if (msg.sender != owner) revert NotOwner(); _; }

    function setEthFeed(address feed) external onlyOwner { ethUsdFeed = feed; emit EthFeedSet(feed); }
    function setFeed(address token, address feed) external onlyOwner {
        if (token == address(0)) revert ZeroAddress();
        feedOf[token] = feed; emit FeedSet(token, feed);
    }
    function setUnderlyingRef(address token, uint256 ref8) external onlyOwner {
        underlyingRef8[token] = ref8; emit UnderlyingRefSet(token, ref8);
    }
    function setMaxStaleness(uint256 s) external onlyOwner { maxStaleness = s; emit MaxStalenessSet(s); }

    /// @notice USD price with 8 decimals.
    function price8(address feed) public view returns (uint256) {
        if (feed == address(0)) revert NoFeed(feed);
        (, int256 answer,, uint256 updatedAt,) = IAggregatorV3(feed).latestRoundData();
        if (answer <= 0) revert InvalidPrice(feed, answer);
        if (block.timestamp - updatedAt > maxStaleness) revert StalePrice(feed, updatedAt);
        uint8 d = IAggregatorV3(feed).decimals();
        uint256 a = uint256(answer);
        if (d == 8) return a;
        if (d < 8) return a * (10 ** (8 - d));
        return a / (10 ** (d - 8));
    }

    function ethPrice8() external view returns (uint256) { return price8(ethUsdFeed); }
    function tokenPrice8(address token) external view returns (uint256) { return price8(feedOf[token]); }

    /// @notice Value (USD, 8dp) of `amount` wei of ETH.
    function ethValue8(uint256 amountWei) public view returns (uint256) {
        return (amountWei * price8(ethUsdFeed)) / 1e18;
    }

    /// @notice Value (USD, 8dp) of a token amount held by `holder`.
    function tokenValue8(address token, uint256 amount) public view returns (uint256) {
        uint8 d = IERC20Meta(token).decimals();
        return (amount * price8(feedOf[token])) / (10 ** d);
    }

    /// @notice Total vault portfolio value: ETH inheritance + listed tokens.
    function portfolioValue8(uint256 ethAmount, address[] calldata tokens, uint256[] calldata amounts)
        external view returns (uint256 total)
    {
        total = ethValue8(ethAmount);
        for (uint256 i = 0; i < tokens.length; i++) {
            total += tokenValue8(tokens[i], amounts[i]);
        }
    }

    /// @notice Premium/discount of tokenized stock vs underlying reference, in bps (signed).
    function premiumBps(address token) external view returns (int256) {
        uint256 ref = underlyingRef8[token];
        if (ref == 0) revert NoFeed(token);
        uint256 p = price8(feedOf[token]);
        return (int256(p) - int256(ref)) * 10_000 / int256(ref);
    }
}

/// @notice Settable Chainlink-style mock feed.
contract MockOracle is IAggregatorV3 {
    event AnswerUpdated(int256 indexed current, uint256 indexed roundId, uint256 updatedAt);
    int256 public answer;
    uint256 public updatedAt;
    uint8 public override decimals = 8;
    constructor(int256 answer_) { answer = answer_; updatedAt = block.timestamp; }
    function setAnswer(int256 a) external { answer = a; updatedAt = block.timestamp; emit AnswerUpdated(a, 1, block.timestamp); }
    function setUpdatedAt(uint256 t) external { updatedAt = t; }
    function latestRoundData() external view returns (uint80, int256, uint256, uint256, uint80) {
        return (1, answer, updatedAt, updatedAt, 1);
    }
}
