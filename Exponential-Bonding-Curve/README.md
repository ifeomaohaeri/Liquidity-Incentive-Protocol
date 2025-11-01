# Decentralized Liquidity Pool Protocol

A sophisticated automated market maker (AMM) smart contract implementing decentralized token exchanges through liquidity pools with dynamic pricing algorithms, yield generation, and time-locked staking mechanisms.

## Overview

This protocol provides capital-efficient token swaps while allowing liquidity providers to earn fees and staking rewards. It supports multiple bonding curve algorithms and includes comprehensive safety features for secure decentralized trading.

## Key Features

### Core Functionality

- **Automated Market Making**: Decentralized token exchange without traditional order books
- **Multiple Bonding Curves**: Support for linear, exponential, and constant product pricing algorithms
- **Liquidity Provision**: Users can provide liquidity and earn trading fees
- **Time-Locked Staking**: Earn additional rewards by locking tokens for specified periods
- **Dynamic Pricing**: Algorithmic price discovery based on pool reserves and bonding curves
- **Slippage Protection**: Configurable minimum output amounts to protect traders
- **Transaction Deadlines**: Time-bound transactions to prevent stale executions

### Security Features

- **Protocol Pause Mechanism**: Emergency stop functionality for critical situations
- **Overflow Protection**: Safe arithmetic operations with overflow detection
- **Access Controls**: Owner-only functions for critical protocol parameters
- **Input Validation**: Comprehensive checks on all transaction parameters
- **Maximum Limits**: Configurable caps on transaction sizes and pool counts

## Technical Specifications

### Constants

- **Max Basis Points**: 10,000 (100%)
- **Min Liquidity Threshold**: 1,000 tokens
- **Max Pools Allowed**: 1,000
- **Staking APY**: 5% (500 basis points)
- **Curve Precision Multiplier**: 1,000,000
- **Max Swap Amount**: 1,000,000,000,000,000,000
- **Staking Period**: 144 - 525,600 blocks (approximately 1 day to 1 year)

### Supported Bonding Curves

1. **Linear Curve**: Price increases proportionally with supply
2. **Exponential Curve**: Price increases exponentially with supply
3. **Constant Product Curve**: Traditional AMM formula (x * y = k)

## Core Functions

### Pool Management

#### create-pool

Creates a new liquidity pool with specified parameters.

**Parameters:**
- `token-a`: First token principal
- `token-b`: Second token principal
- `amount-a`: Initial amount of token A
- `amount-b`: Initial amount of token B
- `fee-bps`: Trading fee in basis points
- `curve-name`: Bonding curve type ("linear", "exponential", or "constant")
- `param-a`: Curve parameter alpha
- `param-b`: Curve parameter beta

**Returns:** Pool ID

**Requirements:**
- Tokens must be different
- Amounts must be positive and within limits
- Fee rate must be valid (0-10000 basis points)
- Curve parameters must be valid
- Trading pair must not already exist

#### add-liquidity

Adds liquidity to an existing pool.

**Parameters:**
- `pool-id`: Target pool identifier
- `amount-a`: Amount of token A to add
- `amount-b`: Amount of token B to add
- `min-lp-tokens`: Minimum LP tokens to receive (slippage protection)

**Returns:** Amount of LP tokens minted

#### remove-liquidity

Removes liquidity from a pool by burning LP tokens.

**Parameters:**
- `pool-id`: Target pool identifier
- `lp-tokens`: Amount of LP tokens to burn
- `min-amount-a`: Minimum amount of token A to receive
- `min-amount-b`: Minimum amount of token B to receive

**Returns:** Amounts of both tokens withdrawn

### Trading

#### swap-tokens

Executes a token swap with exact input amount.

**Parameters:**
- `pool-id`: Target pool identifier
- `token-in`: Token being sold
- `amount-in`: Amount of input token
- `min-amount-out`: Minimum output amount (slippage protection)
- `deadline`: Block height deadline for transaction

**Returns:** Amount of output token received

**Fee Structure:**
- Trading fees are calculated per pool configuration
- Fees are automatically collected and tracked
- Protocol fee rate is configurable by owner

### Staking

#### stake-tokens

Creates a time-locked staking position.

**Parameters:**
- `token`: Token to stake
- `amount`: Amount to stake
- `lock-blocks`: Number of blocks to lock tokens

**Returns:** Position ID

**Rewards:**
- Calculated based on staking duration
- APY: 5% (500 basis points)
- Rewards distributed proportionally to lock period

#### unstake-tokens

Unlocks staked tokens after lock period expires.

**Parameters:**
- `position-id`: Staking position identifier

**Returns:** Staked amount and reward amount

**Requirements:**
- Lock period must have expired
- Position must exist for caller

## Read-Only Functions

### get-pool-info

Retrieves complete pool configuration and state.

**Parameters:**
- `pool-id`: Pool identifier

**Returns:** Pool data including reserves, LP supply, fees, and curve parameters

### get-lp-position

Retrieves liquidity provider position details.

**Parameters:**
- `provider`: Provider principal
- `pool-id`: Pool identifier

**Returns:** LP balance, deposit block, and rewards earned

### get-stake-info

Retrieves staking position details.

**Parameters:**
- `staker`: Staker principal
- `position-id`: Position identifier

**Returns:** Stake amount, token, unlock height, and reward rate

### get-swap-quote

Calculates expected output for a swap without executing.

**Parameters:**
- `pool-id`: Pool identifier
- `token-in`: Input token
- `amount-in`: Input amount

**Returns:** Expected output amount

### Additional Read Functions

- `get-pool-count`: Returns total number of pools
- `get-fee-rate`: Returns current protocol fee rate
- `is-paused`: Checks if protocol is paused
- `get-total-fees`: Returns cumulative fees collected
- `get-pair-info`: Retrieves trading pair configuration

## Administrative Functions

### pause-protocol

Pauses all protocol operations (owner only).

### unpause-protocol

Resumes protocol operations (owner only).

### set-protocol-fee

Updates protocol-wide trading fee rate (owner only).

**Parameters:**
- `new-fee-bps`: New fee rate in basis points

## Error Codes

- **1000**: Unauthorized access
- **1001**: Insufficient balance
- **1002**: Invalid amount
- **1003**: Pool does not exist
- **1004**: Pool already exists
- **1005**: Slippage exceeded
- **1006**: Insufficient liquidity
- **1007**: Invalid token pair
- **1008**: Staking period not ended
- **1009**: No stake found
- **1010**: Invalid curve parameters
- **1011**: Zero liquidity
- **1012**: Invalid fee rate
- **1013**: Protocol paused
- **1014**: Invalid pool ID
- **1015**: Deadline exceeded
- **1016**: Arithmetic overflow
- **1017**: Invalid curve type

## Usage Examples

### Creating a Pool

```clarity
(contract-call? .liquidity-pool create-pool
  'SP000000000000000000002Q6VF78.token-a
  'SP000000000000000000002Q6VF78.token-b
  u1000000
  u1000000
  u30
  "constant"
  u1000000
  u0
)
```

### Adding Liquidity

```clarity
(contract-call? .liquidity-pool add-liquidity
  u1
  u500000
  u500000
  u450000
)
```

### Swapping Tokens

```clarity
(contract-call? .liquidity-pool swap-tokens
  u1
  'SP000000000000000000002Q6VF78.token-a
  u100000
  u95000
  u1000
)
```

### Staking Tokens

```clarity
(contract-call? .liquidity-pool stake-tokens
  'SP000000000000000000002Q6VF78.token-a
  u10000000
  u14400
)
```

## Safety Considerations

### For Liquidity Providers

- Always set appropriate slippage tolerance
- Understand impermanent loss risks
- Monitor pool composition regularly
- Consider curve type impact on returns

### For Traders

- Use deadline parameters to prevent stale transactions
- Set reasonable minimum output amounts
- Check swap quotes before executing
- Be aware of price impact on large trades

### For Stakers

- Understand lock periods are enforced
- Rewards are calculated based on block time
- Tokens cannot be withdrawn before unlock height
- Consider opportunity cost of locked liquidity

## Best Practices

1. **Quote Before Trading**: Always use `get-swap-quote` to estimate output
2. **Set Slippage Protection**: Use `min-amount-out` parameters appropriately
3. **Monitor Gas Costs**: Consider transaction complexity
4. **Verify Pool Parameters**: Check curve type and fees before interacting
5. **Use Deadlines**: Always set reasonable deadline blocks
6. **Track Positions**: Monitor LP and staking positions regularly

## Architecture

### Data Structures

- **pools**: Core pool state and configuration
- **lp-positions**: Liquidity provider balances and rewards
- **staking-positions**: Time-locked stake details
- **trading-pairs**: Token pair to pool ID mapping
- **token-balances**: Reserve tracking by pool
- **fee-balances**: Accumulated protocol fees

### Key Algorithms

- **Constant Product Formula**: x * y = k for swap calculations
- **Newton-Raphson Method**: Integer square root for LP token minting
- **Proportional Distribution**: Fair LP token allocation based on deposits
- **Time-Weighted Rewards**: Staking rewards based on lock duration

## Limitations

- Maximum of 1,000 pools
- Staking limited to 1 year maximum
- No flash loan support
- Single token pair per pool direction
- Fixed APY for staking rewards