;; title: motivation-liquidity-pool
;; version: 1.0.0
;; summary: Swaps willpower for coffee at a variable interest rate
;; description: This contract manages a liquidity pool for motivation tokens with dynamic rates

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u200))
(define-constant err-insufficient-liquidity (err u201))
(define-constant err-insufficient-balance (err u202))
(define-constant err-invalid-amount (err u203))
(define-constant err-pool-not-found (err u204))
(define-constant err-invalid-rate (err u205))
(define-constant err-already-staked (err u206))
(define-constant err-not-staked (err u207))
(define-constant err-lockup-period (err u208))

(define-constant base-rate u100)
(define-constant min-liquidity u1000)
(define-constant max-rate u500)
(define-constant rate-precision u10000)
(define-constant lockup-blocks u144)
(define-constant reward-multiplier u2)

;; Data Variables
(define-data-var total-liquidity uint u0)
(define-data-var total-motivation-supply uint u1000000)
(define-data-var total-willpower-collected uint u0)
(define-data-var current-exchange-rate uint base-rate)
(define-data-var pool-utilization-rate uint u0)
(define-data-var total-swaps-executed uint u0)
(define-data-var total-rewards-distributed uint u0)

;; Data Maps
(define-map liquidity-providers
  { provider: principal }
  {
    liquidity-amount: uint,
    share-percentage: uint,
    rewards-earned: uint,
    last-claim-height: uint,
    total-contributed: uint
  }
)

(define-map motivation-balances
  { user: principal }
  { balance: uint }
)

(define-map willpower-balances
  { user: principal }
  { balance: uint }
)

(define-map stake-positions
  { user: principal, stake-id: uint }
  {
    amount: uint,
    start-height: uint,
    locked-until: uint,
    rewards-accumulated: uint,
    active: bool
  }
)

(define-map user-stake-count
  { user: principal }
  { count: uint }
)

(define-map swap-history
  { swap-id: uint }
  {
    user: principal,
    willpower-amount: uint,
    motivation-received: uint,
    rate: uint,
    timestamp: uint
  }
)

(define-data-var swap-id-nonce uint u0)

;; Private Functions
(define-private (calculate-dynamic-rate)
  (let
    (
      (liquidity (var-get total-liquidity))
      (utilization (var-get pool-utilization-rate))
    )
    (if (< liquidity min-liquidity)
      max-rate
      (let
        (
          (rate-adjustment (/ (* utilization base-rate) rate-precision))
        )
        (if (> rate-adjustment max-rate)
          max-rate
          (+ base-rate rate-adjustment)
        )
      )
    )
  )
)

(define-private (update-utilization-rate)
  (let
    (
      (liquidity (var-get total-liquidity))
      (collected (var-get total-willpower-collected))
    )
    (if (> liquidity u0)
      (var-set pool-utilization-rate (/ (* collected rate-precision) liquidity))
      (var-set pool-utilization-rate u0)
    )
  )
)

(define-private (calculate-swap-amount (willpower-amount uint) (rate uint))
  (/ (* willpower-amount rate-precision) rate)
)

(define-private (calculate-rewards (amount uint) (blocks-elapsed uint))
  (* (* amount blocks-elapsed) reward-multiplier)
)

(define-private (update-provider-rewards (provider principal))
  (let
    (
      (provider-data (unwrap! (map-get? liquidity-providers { provider: provider }) (err u0)))
      (blocks-elapsed (- stacks-block-height (get last-claim-height provider-data)))
      (rewards (calculate-rewards (get liquidity-amount provider-data) blocks-elapsed))
    )
    (map-set liquidity-providers { provider: provider }
      (merge provider-data {
        rewards-earned: (+ (get rewards-earned provider-data) rewards),
        last-claim-height: stacks-block-height
      })
    )
    (ok rewards)
  )
)

;; Public Functions
(define-public (add-liquidity (amount uint))
  (begin
    (asserts! (> amount u0) err-invalid-amount)
    (let
      (
        (current-provider (default-to
          { liquidity-amount: u0, share-percentage: u0, rewards-earned: u0, last-claim-height: stacks-block-height, total-contributed: u0 }
          (map-get? liquidity-providers { provider: tx-sender })
        ))
        (new-liquidity (+ (var-get total-liquidity) amount))
      )
      (map-set liquidity-providers { provider: tx-sender }
        {
          liquidity-amount: (+ (get liquidity-amount current-provider) amount),
          share-percentage: (/ (* (+ (get liquidity-amount current-provider) amount) rate-precision) new-liquidity),
          rewards-earned: (get rewards-earned current-provider),
          last-claim-height: stacks-block-height,
          total-contributed: (+ (get total-contributed current-provider) amount)
        }
      )
      (var-set total-liquidity new-liquidity)
      (update-utilization-rate)
      (ok amount)
    )
  )
)

(define-public (swap-motivation (willpower-amount uint))
  (begin
    (asserts! (> willpower-amount u0) err-invalid-amount)
    (let
      (
        (current-rate (calculate-dynamic-rate))
        (motivation-amount (calculate-swap-amount willpower-amount current-rate))
        (current-balance (default-to { balance: u0 } (map-get? motivation-balances { user: tx-sender })))
        (willpower-balance (default-to { balance: u0 } (map-get? willpower-balances { user: tx-sender })))
        (new-swap-id (+ (var-get swap-id-nonce) u1))
      )
      (asserts! (<= motivation-amount (var-get total-liquidity)) err-insufficient-liquidity)
      (map-set motivation-balances { user: tx-sender }
        { balance: (+ (get balance current-balance) motivation-amount) }
      )
      (map-set willpower-balances { user: tx-sender }
        { balance: (+ (get balance willpower-balance) willpower-amount) }
      )
      (var-set total-liquidity (- (var-get total-liquidity) motivation-amount))
      (var-set total-willpower-collected (+ (var-get total-willpower-collected) willpower-amount))
      (var-set current-exchange-rate current-rate)
      (var-set total-swaps-executed (+ (var-get total-swaps-executed) u1))
      (map-set swap-history { swap-id: new-swap-id }
        {
          user: tx-sender,
          willpower-amount: willpower-amount,
          motivation-received: motivation-amount,
          rate: current-rate,
          timestamp: stacks-block-height
        }
      )
      (var-set swap-id-nonce new-swap-id)
      (update-utilization-rate)
      (ok motivation-amount)
    )
  )
)

(define-public (stake-motivation (amount uint))
  (begin
    (asserts! (> amount u0) err-invalid-amount)
    (let
      (
        (current-balance (default-to { balance: u0 } (map-get? motivation-balances { user: tx-sender })))
        (stake-count (default-to { count: u0 } (map-get? user-stake-count { user: tx-sender })))
        (new-stake-id (+ (get count stake-count) u1))
      )
      (asserts! (>= (get balance current-balance) amount) err-insufficient-balance)
      (map-set motivation-balances { user: tx-sender }
        { balance: (- (get balance current-balance) amount) }
      )
      (map-set stake-positions { user: tx-sender, stake-id: new-stake-id }
        {
          amount: amount,
          start-height: stacks-block-height,
          locked-until: (+ stacks-block-height lockup-blocks),
          rewards-accumulated: u0,
          active: true
        }
      )
      (map-set user-stake-count { user: tx-sender }
        { count: new-stake-id }
      )
      (ok new-stake-id)
    )
  )
)

(define-public (unstake-motivation (stake-id uint))
  (let
    (
      (stake (unwrap! (map-get? stake-positions { user: tx-sender, stake-id: stake-id }) err-not-staked))
      (current-balance (default-to { balance: u0 } (map-get? motivation-balances { user: tx-sender })))
    )
    (asserts! (get active stake) err-not-staked)
    (asserts! (>= stacks-block-height (get locked-until stake)) err-lockup-period)
    (let
      (
        (blocks-staked (- stacks-block-height (get start-height stake)))
        (rewards (calculate-rewards (get amount stake) blocks-staked))
        (total-return (+ (get amount stake) rewards))
      )
      (map-set stake-positions { user: tx-sender, stake-id: stake-id }
        (merge stake { active: false, rewards-accumulated: rewards })
      )
      (map-set motivation-balances { user: tx-sender }
        { balance: (+ (get balance current-balance) total-return) }
      )
      (var-set total-rewards-distributed (+ (var-get total-rewards-distributed) rewards))
      (ok total-return)
    )
  )
)

(define-public (claim-rewards)
  (let
    (
      (rewards (unwrap! (update-provider-rewards tx-sender) err-pool-not-found))
      (current-balance (default-to { balance: u0 } (map-get? motivation-balances { user: tx-sender })))
    )
    (map-set motivation-balances { user: tx-sender }
      { balance: (+ (get balance current-balance) rewards) }
    )
    (var-set total-rewards-distributed (+ (var-get total-rewards-distributed) rewards))
    (ok rewards)
  )
)

(define-public (withdraw-liquidity (amount uint))
  (let
    (
      (provider-data (unwrap! (map-get? liquidity-providers { provider: tx-sender }) err-pool-not-found))
    )
    (asserts! (>= (get liquidity-amount provider-data) amount) err-insufficient-balance)
    (asserts! (> amount u0) err-invalid-amount)
    (map-set liquidity-providers { provider: tx-sender }
      (merge provider-data { liquidity-amount: (- (get liquidity-amount provider-data) amount) })
    )
    (var-set total-liquidity (- (var-get total-liquidity) amount))
    (update-utilization-rate)
    (ok amount)
  )
)

;; Read-Only Functions
(define-read-only (get-current-rate)
  (ok (calculate-dynamic-rate))
)

(define-read-only (get-pool-stats)
  (ok {
    total-liquidity: (var-get total-liquidity),
    utilization-rate: (var-get pool-utilization-rate),
    current-rate: (var-get current-exchange-rate),
    total-swaps: (var-get total-swaps-executed),
    total-rewards: (var-get total-rewards-distributed)
  })
)

(define-read-only (get-motivation-balance (user principal))
  (ok (default-to { balance: u0 } (map-get? motivation-balances { user: user })))
)

(define-read-only (get-willpower-balance (user principal))
  (ok (default-to { balance: u0 } (map-get? willpower-balances { user: user })))
)

(define-read-only (get-provider-info (provider principal))
  (map-get? liquidity-providers { provider: provider })
)

(define-read-only (get-stake-info (user principal) (stake-id uint))
  (map-get? stake-positions { user: user, stake-id: stake-id })
)

(define-read-only (get-swap-info (swap-id uint))
  (map-get? swap-history { swap-id: swap-id })
)

(define-read-only (calculate-swap-preview (willpower-amount uint))
  (let
    (
      (current-rate (calculate-dynamic-rate))
      (motivation-amount (calculate-swap-amount willpower-amount current-rate))
    )
    (ok { motivation-amount: motivation-amount, rate: current-rate })
  )
)

