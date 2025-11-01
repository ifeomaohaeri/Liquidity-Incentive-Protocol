;; Decentralized Liquidity Pool Protocol with Dynamic Pricing Algorithms Contract
;; This smart contract implements an automated market maker (AMM) enabling decentralized token exchanges
;; through liquidity pools. It supports multiple bonding curve algorithms (linear, exponential, constant product),
;; liquidity provision with yield generation, time-locked staking mechanisms, and configurable trading fees.
;; The protocol provides capital-efficient swaps while allowing liquidity providers to earn fees and staking rewards.

;; Error constants for transaction validation and execution failures
(define-constant ERR-UNAUTHORIZED-ACCESS (err u1000))
(define-constant ERR-INSUFFICIENT-BALANCE (err u1001))
(define-constant ERR-INVALID-AMOUNT (err u1002))
(define-constant ERR-POOL-NOT-EXISTS (err u1003))
(define-constant ERR-POOL-ALREADY-EXISTS (err u1004))
(define-constant ERR-SLIPPAGE-EXCEEDED (err u1005))
(define-constant ERR-INSUFFICIENT-LIQUIDITY (err u1006))
(define-constant ERR-INVALID-TOKEN-PAIR (err u1007))
(define-constant ERR-STAKING-PERIOD-NOT-ENDED (err u1008))
(define-constant ERR-NO-STAKE-FOUND (err u1009))
(define-constant ERR-INVALID-CURVE-PARAMETERS (err u1010))
(define-constant ERR-ZERO-LIQUIDITY (err u1011))
(define-constant ERR-INVALID-FEE-RATE (err u1012))
(define-constant ERR-PAUSED-PROTOCOL (err u1013))
(define-constant ERR-INVALID-POOL-ID (err u1014))
(define-constant ERR-DEADLINE-EXCEEDED (err u1015))
(define-constant ERR-ARITHMETIC-OVERFLOW (err u1016))
(define-constant ERR-INVALID-CURVE-TYPE (err u1017))

;; Protocol governance and configuration constants
(define-constant contract-owner tx-sender)
(define-constant max-basis-points u10000)
(define-constant min-liquidity-threshold u1000)
(define-constant max-pools-allowed u1000)
(define-constant staking-apy-basis-points u500)
(define-constant curve-precision-multiplier u1000000)
(define-constant uint-max-value u340282366920938463463374607431768211455)
(define-constant max-swap-amount u1000000000000000000)
(define-constant max-staking-blocks u525600)
(define-constant min-staking-blocks u144)

;; Protocol state management variables
(define-data-var protocol-paused bool false)
(define-data-var pools-counter uint u0)
(define-data-var total-fees-collected uint u0)
(define-data-var protocol-fee-rate uint u30)

;; Data structure for liquidity pool information and state
(define-map pools
  { pool-id: uint }
  {
    token-a: principal,
    token-b: principal,
    reserve-a: uint,
    reserve-b: uint,
    total-lp-tokens: uint,
    fee-rate: uint,
    curve-type: (string-ascii 10),
    curve-param-a: uint,
    curve-param-b: uint,
    created-at: uint,
    is-active: bool
  }
)

;; Liquidity provider positions tracking per pool
(define-map lp-positions
  { provider: principal, pool-id: uint }
  {
    lp-balance: uint,
    last-deposit-block: uint,
    rewards-earned: uint
  }
)

;; Time-locked staking positions with reward calculations
(define-map staking-positions
  { staker: principal, position-id: uint }
  {
    amount: uint,
    token: principal,
    unlock-at: uint,
    reward-rate: uint,
    staked-at: uint
  }
)

;; Counter tracking total staking positions per user
(define-map user-stake-count
  { user: principal }
  { count: uint }
)

;; Token reserve balances segregated by pool
(define-map token-balances
  { pool-id: uint, token: principal }
  { balance: uint }
)

;; Trading pair registry mapping to pool identifiers
(define-map trading-pairs
  { token-a: principal, token-b: principal }
  { pool-id: uint, active: bool }
)

;; Accumulated protocol fees by token type
(define-map fee-balances
  { token: principal }
  { amount: uint }
)

;; Validates that transaction sender is the contract owner
(define-private (is-contract-owner)
  (is-eq tx-sender contract-owner)
)

;; Generates the next sequential pool identifier
(define-private (get-next-pool-id)
  (+ (var-get pools-counter) u1)
)

;; Generates the next sequential stake position identifier for a user
(define-private (get-next-stake-id (user principal))
  (+ (default-to u0 (get count (map-get? user-stake-count { user: user }))) u1)
)

;; Performs safe multiplication with overflow detection
;; Returns error if result would exceed maximum uint value
(define-private (safe-multiply (operand-a uint) (operand-b uint))
  (if (or (is-eq operand-a u0) (is-eq operand-b u0))
    (ok u0)
    (if (<= operand-a (/ uint-max-value operand-b))
      (ok (* operand-a operand-b))
      ERR-ARITHMETIC-OVERFLOW
    )
  )
)

;; Performs safe addition with overflow detection
;; Returns error if result would exceed maximum uint value
(define-private (safe-add (operand-a uint) (operand-b uint))
  (if (<= operand-a (- uint-max-value operand-b))
    (ok (+ operand-a operand-b))
    ERR-ARITHMETIC-OVERFLOW
  )
)

;; Calculates integer square root using iterative Newton-Raphson method
;; Used for determining liquidity token amounts in constant product formula
(define-private (sqrt (number uint))
  (if (<= number u1)
    number
    (let (
      (initial number)
      (step-1 (/ (+ number u1) u2))
      (step-2 (/ (+ step-1 (/ number step-1)) u2))
      (step-3 (/ (+ step-2 (/ number step-2)) u2))
      (step-4 (/ (+ step-3 (/ number step-3)) u2))
      (step-5 (/ (+ step-4 (/ number step-4)) u2))
      (step-6 (/ (+ step-5 (/ number step-5)) u2))
      (step-7 (/ (+ step-6 (/ number step-6)) u2))
      (step-8 (/ (+ step-7 (/ number step-7)) u2))
      (step-9 (/ (+ step-8 (/ number step-8)) u2))
      (final (/ (+ step-9 (/ number step-9)) u2))
    )
      final
    )
  )
)

;; Calculates token swap output using constant product market maker formula (x * y = k)
;; Applies trading fees and ensures reserves remain balanced post-swap
(define-private (calculate-swap-amount (input-amount uint) (input-reserve uint) (output-reserve uint) (fee-bps uint))
  (if (and (> input-amount u0) (<= input-amount max-swap-amount) (> input-reserve u0) (> output-reserve u0))
    (let (
      (fee-amount (/ (* input-amount fee-bps) u10000))
      (amount-after-fee (- input-amount fee-amount))
      (numerator (* amount-after-fee output-reserve))
      (denominator (+ input-reserve amount-after-fee))
    )
      (if (> denominator u0)
        (/ numerator denominator)
        u0
      )
    )
    u0
  )
)

;; Validates bonding curve algorithm identifier
;; Supported types: linear, exponential, constant
(define-private (valid-curve-type (curve-name (string-ascii 10)))
  (or 
    (is-eq curve-name "linear")
    (is-eq curve-name "exponential")
    (is-eq curve-name "constant")
  )
)

;; Calculates token price based on configured bonding curve algorithm
;; Linear: price increases proportionally with supply
;; Exponential: price increases exponentially with supply
;; Constant: fixed price determined by alpha parameter
(define-private (calculate-curve-price (amount uint) (curve-name (string-ascii 10)) (param-a uint) (param-b uint) (supply uint))
  (if (is-eq curve-name "linear")
    (/ (* amount param-a) curve-precision-multiplier)
    (if (is-eq curve-name "exponential")
      (let ((base-price (/ (* supply param-a) curve-precision-multiplier)))
        (/ (* amount (+ base-price param-b)) curve-precision-multiplier)
      )
      (/ (* amount param-a) curve-precision-multiplier)
    )
  )
)

;; Validates that actual swap output meets minimum expectations within slippage tolerance
;; Calculates slippage as basis points and compares against user-defined maximum
(define-private (within-slippage (expected uint) (actual uint) (max-slippage-bps uint))
  (let ((slippage (if (> expected actual)
                   (/ (* (- expected actual) u10000) expected)
                   u0)))
    (<= slippage max-slippage-bps)
  )
)

;; Verifies pool identifier exists within valid range
(define-private (valid-pool-id (pool-id uint))
  (and (> pool-id u0) (<= pool-id (var-get pools-counter)))
)

;; Validates that both token amounts are positive and within transaction limits
(define-private (valid-amounts (amount-a uint) (amount-b uint))
  (and 
    (> amount-a u0) 
    (> amount-b u0)
    (<= amount-a max-swap-amount)
    (<= amount-b max-swap-amount)
  )
)

;; Validates single amount is positive and within transaction limits
(define-private (valid-amount (amount uint))
  (and (> amount u0) (<= amount max-swap-amount))
)

;; Verifies token is eligible for staking (cannot stake contract's own token)
(define-private (can-stake-token (token principal))
  (not (is-eq token (as-contract tx-sender)))
)

;; Updates pool reserve balances after liquidity operations or swaps
(define-private (update-reserves (pool-id uint) (new-reserve-a uint) (new-reserve-b uint))
  (if (valid-pool-id pool-id)
    (match (map-get? pools { pool-id: pool-id })
      pool-data
      (ok (map-set pools
        { pool-id: pool-id }
        (merge pool-data {
          reserve-a: new-reserve-a,
          reserve-b: new-reserve-b
        })
      ))
      ERR-POOL-NOT-EXISTS
    )
    ERR-INVALID-POOL-ID
  )
)

;; Pauses all protocol operations in emergency situations
;; Only callable by contract owner
(define-public (pause-protocol)
  (begin
    (asserts! (is-contract-owner) ERR-UNAUTHORIZED-ACCESS)
    (ok (var-set protocol-paused true))
  )
)

;; Resumes protocol operations after pause
;; Only callable by contract owner
(define-public (unpause-protocol)
  (begin
    (asserts! (is-contract-owner) ERR-UNAUTHORIZED-ACCESS)
    (ok (var-set protocol-paused false))
  )
)

;; Updates the protocol-wide trading fee rate
;; Fee rate specified in basis points (1 basis point = 0.01%)
;; Only callable by contract owner
(define-public (set-protocol-fee (new-fee-bps uint))
  (begin
    (asserts! (is-contract-owner) ERR-UNAUTHORIZED-ACCESS)
    (asserts! (<= new-fee-bps max-basis-points) ERR-INVALID-FEE-RATE)
    (ok (var-set protocol-fee-rate new-fee-bps))
  )
)

;; Creates a new liquidity pool with specified token pair and bonding curve configuration
;; Mints initial LP tokens proportional to geometric mean of initial deposits
;; Registers trading pair in both directions to prevent duplicate pools
(define-public (create-pool 
  (token-a principal) 
  (token-b principal) 
  (amount-a uint) 
  (amount-b uint) 
  (fee-bps uint)
  (curve-name (string-ascii 10))
  (param-a uint)
  (param-b uint)
)
  (let (
    (pool-id (get-next-pool-id))
    (amounts-ok (valid-amounts amount-a amount-b))
    (product (unwrap! (safe-multiply amount-a amount-b) ERR-ARITHMETIC-OVERFLOW))
    (initial-lp-tokens (sqrt product))
  )
    (asserts! (not (var-get protocol-paused)) ERR-PAUSED-PROTOCOL)
    (asserts! (not (is-eq token-a token-b)) ERR-INVALID-TOKEN-PAIR)
    (asserts! amounts-ok ERR-INVALID-AMOUNT)
    (asserts! (<= fee-bps max-basis-points) ERR-INVALID-FEE-RATE)
    (asserts! (< (var-get pools-counter) max-pools-allowed) ERR-INVALID-POOL-ID)
    (asserts! (is-none (map-get? trading-pairs { token-a: token-a, token-b: token-b })) ERR-POOL-ALREADY-EXISTS)
    (asserts! (is-none (map-get? trading-pairs { token-a: token-b, token-b: token-a })) ERR-POOL-ALREADY-EXISTS)
    (asserts! (>= initial-lp-tokens min-liquidity-threshold) ERR-ZERO-LIQUIDITY)
    (asserts! (valid-curve-type curve-name) ERR-INVALID-CURVE-TYPE)
    (asserts! (and (> param-a u0) (<= param-a curve-precision-multiplier)) ERR-INVALID-CURVE-PARAMETERS)
    (asserts! (<= param-b curve-precision-multiplier) ERR-INVALID-CURVE-PARAMETERS)

    (try! (stx-transfer? amount-a tx-sender (as-contract tx-sender)))
    (try! (stx-transfer? amount-b tx-sender (as-contract tx-sender)))

    (map-set pools
      { pool-id: pool-id }
      {
        token-a: token-a,
        token-b: token-b,
        reserve-a: amount-a,
        reserve-b: amount-b,
        total-lp-tokens: initial-lp-tokens,
        fee-rate: fee-bps,
        curve-type: curve-name,
        curve-param-a: param-a,
        curve-param-b: param-b,
        created-at: block-height,
        is-active: true
      }
    )

    (map-set lp-positions
      { provider: tx-sender, pool-id: pool-id }
      {
        lp-balance: initial-lp-tokens,
        last-deposit-block: block-height,
        rewards-earned: u0
      }
    )

    (map-set trading-pairs
      { token-a: token-a, token-b: token-b }
      { pool-id: pool-id, active: true }
    )

    (var-set pools-counter pool-id)
    (ok pool-id)
  )
)

;; Adds liquidity to existing pool and mints proportional LP tokens
;; Calculates LP tokens based on smaller ratio to prevent imbalanced deposits
;; Updates provider's position with new LP token balance
(define-public (add-liquidity (pool-id uint) (amount-a uint) (amount-b uint) (min-lp-tokens uint))
  (begin
    (asserts! (not (var-get protocol-paused)) ERR-PAUSED-PROTOCOL)
    (asserts! (valid-pool-id pool-id) ERR-INVALID-POOL-ID)
    (asserts! (valid-amounts amount-a amount-b) ERR-INVALID-AMOUNT)
    
    (let (
      (pool-data (unwrap! (map-get? pools { pool-id: pool-id }) ERR-POOL-NOT-EXISTS))
      (position (default-to 
        { lp-balance: u0, last-deposit-block: u0, rewards-earned: u0 }
        (map-get? lp-positions { provider: tx-sender, pool-id: pool-id })
      ))
      (reserve-a (get reserve-a pool-data))
      (reserve-b (get reserve-b pool-data))
      (total-lp (get total-lp-tokens pool-data))
      (lp-from-a (/ (* amount-a total-lp) reserve-a))
      (lp-from-b (/ (* amount-b total-lp) reserve-b))
      (lp-minted (if (< lp-from-a lp-from-b) lp-from-a lp-from-b))
      (new-reserve-a (unwrap! (safe-add reserve-a amount-a) ERR-ARITHMETIC-OVERFLOW))
      (new-reserve-b (unwrap! (safe-add reserve-b amount-b) ERR-ARITHMETIC-OVERFLOW))
    )
      (asserts! (get is-active pool-data) ERR-POOL-NOT-EXISTS)
      (asserts! (>= lp-minted min-lp-tokens) ERR-SLIPPAGE-EXCEEDED)

      (try! (stx-transfer? amount-a tx-sender (as-contract tx-sender)))
      (try! (stx-transfer? amount-b tx-sender (as-contract tx-sender)))

      (try! (update-reserves pool-id new-reserve-a new-reserve-b))

      (map-set pools
        { pool-id: pool-id }
        (merge pool-data { total-lp-tokens: (+ total-lp lp-minted) })
      )

      (map-set lp-positions
        { provider: tx-sender, pool-id: pool-id }
        {
          lp-balance: (+ (get lp-balance position) lp-minted),
          last-deposit-block: block-height,
          rewards-earned: (get rewards-earned position)
        }
      )

      (ok lp-minted)
    )
  )
)

;; Removes liquidity from pool by burning LP tokens
;; Calculates proportional share of reserves to return to provider
;; Enforces minimum output amounts to protect against unfavorable conditions
(define-public (remove-liquidity (pool-id uint) (lp-tokens uint) (min-amount-a uint) (min-amount-b uint))
  (let (
    (pool-data (unwrap! (map-get? pools { pool-id: pool-id }) ERR-POOL-NOT-EXISTS))
    (position (unwrap! (map-get? lp-positions { provider: tx-sender, pool-id: pool-id }) ERR-INSUFFICIENT-BALANCE))
    (reserve-a (get reserve-a pool-data))
    (reserve-b (get reserve-b pool-data))
    (total-lp (get total-lp-tokens pool-data))
    (amount-a (/ (* lp-tokens reserve-a) total-lp))
    (amount-b (/ (* lp-tokens reserve-b) total-lp))
  )
    (asserts! (not (var-get protocol-paused)) ERR-PAUSED-PROTOCOL)
    (asserts! (valid-pool-id pool-id) ERR-INVALID-POOL-ID)
    (asserts! (> lp-tokens u0) ERR-INVALID-AMOUNT)
    (asserts! (<= lp-tokens (get lp-balance position)) ERR-INSUFFICIENT-BALANCE)
    (asserts! (and (>= amount-a min-amount-a) (>= amount-b min-amount-b)) ERR-SLIPPAGE-EXCEEDED)

    (try! (as-contract (stx-transfer? amount-a tx-sender tx-sender)))
    (try! (as-contract (stx-transfer? amount-b tx-sender tx-sender)))

    (try! (update-reserves pool-id (- reserve-a amount-a) (- reserve-b amount-b)))

    (map-set pools
      { pool-id: pool-id }
      (merge pool-data { total-lp-tokens: (- total-lp lp-tokens) })
    )

    (map-set lp-positions
      { provider: tx-sender, pool-id: pool-id }
      (merge position { lp-balance: (- (get lp-balance position) lp-tokens) })
    )

    (ok { amount-a: amount-a, amount-b: amount-b })
  )
)

;; Executes token swap with exact input amount and minimum output requirement
;; Applies trading fees and updates pool reserves maintaining constant product invariant
;; Enforces deadline to prevent stale transaction execution
(define-public (swap-tokens 
  (pool-id uint) 
  (token-in principal) 
  (amount-in uint) 
  (min-amount-out uint)
  (deadline uint)
)
  (begin
    (asserts! (not (var-get protocol-paused)) ERR-PAUSED-PROTOCOL)
    (asserts! (valid-pool-id pool-id) ERR-INVALID-POOL-ID)
    (asserts! (and (> amount-in u0) (<= amount-in max-swap-amount)) ERR-INVALID-AMOUNT)
    (asserts! (<= block-height deadline) ERR-DEADLINE-EXCEEDED)
    
    (let (
      (pool-data (unwrap! (map-get? pools { pool-id: pool-id }) ERR-POOL-NOT-EXISTS))
      (is-token-a (is-eq token-in (get token-a pool-data)))
      (reserve-in (if is-token-a (get reserve-a pool-data) (get reserve-b pool-data)))
      (reserve-out (if is-token-a (get reserve-b pool-data) (get reserve-a pool-data)))
      (amount-out (calculate-swap-amount amount-in reserve-in reserve-out (get fee-rate pool-data)))
      (fee-collected (/ (* amount-in (get fee-rate pool-data)) u10000))
      (new-reserve-in (+ reserve-in amount-in))
      (new-reserve-out (- reserve-out amount-out))
    )
      (asserts! (get is-active pool-data) ERR-POOL-NOT-EXISTS)
      (asserts! (> amount-out u0) ERR-INSUFFICIENT-LIQUIDITY)
      (asserts! (>= amount-out min-amount-out) ERR-SLIPPAGE-EXCEEDED)
      (asserts! (or (is-eq token-in (get token-a pool-data)) (is-eq token-in (get token-b pool-data))) ERR-INVALID-TOKEN-PAIR)

      (try! (stx-transfer? amount-in tx-sender (as-contract tx-sender)))
      (try! (as-contract (stx-transfer? amount-out tx-sender tx-sender)))

      (if is-token-a
        (try! (update-reserves pool-id new-reserve-in new-reserve-out))
        (try! (update-reserves pool-id new-reserve-out new-reserve-in))
      )

      (var-set total-fees-collected (+ (var-get total-fees-collected) fee-collected))

      (ok amount-out)
    )
  )
)

;; Creates time-locked staking position with specified duration
;; Calculates rewards based on staking duration and configured APY
;; Transfers tokens to contract custody until unlock period expires
(define-public (stake-tokens (token principal) (amount uint) (lock-blocks uint))
  (begin
    (asserts! (not (var-get protocol-paused)) ERR-PAUSED-PROTOCOL)
    (asserts! (and (> amount u0) (<= amount max-swap-amount)) ERR-INVALID-AMOUNT)
    (asserts! (and (>= lock-blocks min-staking-blocks) (<= lock-blocks max-staking-blocks)) ERR-INVALID-AMOUNT)
    (asserts! (can-stake-token token) ERR-INVALID-TOKEN-PAIR)
    
    (let (
      (position-id (get-next-stake-id tx-sender))
      (current-count (default-to u0 (get count (map-get? user-stake-count { user: tx-sender }))))
      (unlock-height (unwrap! (safe-add block-height lock-blocks) ERR-ARITHMETIC-OVERFLOW))
    )
      (try! (stx-transfer? amount tx-sender (as-contract tx-sender)))

      (map-set staking-positions
        { staker: tx-sender, position-id: position-id }
        {
          amount: amount,
          token: token,
          unlock-at: unlock-height,
          reward-rate: staking-apy-basis-points,
          staked-at: block-height
        }
      )

      (map-set user-stake-count
        { user: tx-sender }
        { count: (+ current-count u1) }
      )

      (ok position-id)
    )
  )
)

;; Unlocks staked tokens after lock period expires and distributes rewards
;; Calculates rewards proportional to staking duration and configured rate
;; Removes staking position after successful withdrawal
(define-public (unstake-tokens (position-id uint))
  (let (
    (position (unwrap! (map-get? staking-positions { staker: tx-sender, position-id: position-id }) ERR-NO-STAKE-FOUND))
    (staked-amount (get amount position))
    (unlock-height (get unlock-at position))
    (staked-at (get staked-at position))
    (reward-rate (get reward-rate position))
    (blocks-staked (- block-height staked-at))
    (reward-amount (/ (* staked-amount reward-rate blocks-staked) (* u10000 u144)))
  )
    (asserts! (not (var-get protocol-paused)) ERR-PAUSED-PROTOCOL)
    (asserts! (> position-id u0) ERR-INVALID-AMOUNT)
    (asserts! (>= block-height unlock-height) ERR-STAKING-PERIOD-NOT-ENDED)

    (try! (as-contract (stx-transfer? staked-amount tx-sender tx-sender)))
    (try! (as-contract (stx-transfer? reward-amount tx-sender tx-sender)))

    (map-delete staking-positions { staker: tx-sender, position-id: position-id })

    (ok { amount: staked-amount, reward: reward-amount })
  )
)

;; Retrieves complete pool configuration and current state
;; Returns pool reserves, LP token supply, fee rates, and bonding curve parameters
(define-read-only (get-pool-info (pool-id uint))
  (if (valid-pool-id pool-id)
    (map-get? pools { pool-id: pool-id })
    none
  )
)

;; Retrieves liquidity provider's position details for specific pool
;; Returns LP token balance, deposit timing, and accumulated rewards
(define-read-only (get-lp-position (provider principal) (pool-id uint))
  (if (valid-pool-id pool-id)
    (map-get? lp-positions { provider: provider, pool-id: pool-id })
    none
  )
)

;; Retrieves staking position details including unlock timing and rewards
(define-read-only (get-stake-info (staker principal) (position-id uint))
  (if (> position-id u0)
    (map-get? staking-positions { staker: staker, position-id: position-id })
    none
  )
)

;; Returns total number of pools created in the protocol
(define-read-only (get-pool-count)
  (var-get pools-counter)
)

;; Returns current protocol trading fee rate in basis points
(define-read-only (get-fee-rate)
  (var-get protocol-fee-rate)
)

;; Checks whether protocol operations are currently paused
(define-read-only (is-paused)
  (var-get protocol-paused)
)

;; Returns cumulative trading fees collected by protocol
(define-read-only (get-total-fees)
  (var-get total-fees-collected)
)

;; Calculates expected output amount for a token swap without executing
;; Useful for price quotes and slippage estimation before transaction
(define-read-only (get-swap-quote (pool-id uint) (token-in principal) (amount-in uint))
  (if (and (valid-pool-id pool-id) (valid-amount amount-in))
    (match (map-get? pools { pool-id: pool-id })
      pool-data
      (let (
        (is-token-a (is-eq token-in (get token-a pool-data)))
        (reserve-in (if is-token-a (get reserve-a pool-data) (get reserve-b pool-data)))
        (reserve-out (if is-token-a (get reserve-b pool-data) (get reserve-a pool-data)))
      )
        (if (or (is-eq token-in (get token-a pool-data)) (is-eq token-in (get token-b pool-data)))
          (ok (calculate-swap-amount amount-in reserve-in reserve-out (get fee-rate pool-data)))
          ERR-INVALID-TOKEN-PAIR
        )
      )
      ERR-POOL-NOT-EXISTS
    )
    (if (valid-pool-id pool-id)
      ERR-INVALID-AMOUNT
      ERR-INVALID-POOL-ID
    )
  )
)

;; Retrieves trading pair configuration and associated pool identifier
(define-read-only (get-pair-info (token-a principal) (token-b principal))
  (map-get? trading-pairs { token-a: token-a, token-b: token-b })
)