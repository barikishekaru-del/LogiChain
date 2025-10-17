;; LogiChain - Logistics Rewards Contract
;; This contract manages LOGI token distribution, staking mechanisms,
;; reward calculations, and incentive systems for the LogiChain ecosystem

;; Constants
(define-constant CONTRACT_OWNER tx-sender)
(define-constant ERR_UNAUTHORIZED (err u200))
(define-constant ERR_NOT_FOUND (err u201))
(define-constant ERR_ALREADY_EXISTS (err u202))
(define-constant ERR_INVALID_INPUT (err u203))
(define-constant ERR_INSUFFICIENT_BALANCE (err u204))
(define-constant ERR_INSUFFICIENT_STAKED (err u205))
(define-constant ERR_REWARD_ALREADY_CLAIMED (err u206))
(define-constant ERR_SHIPMENT_NOT_COMPLETED (err u207))
(define-constant ERR_INVALID_RATING (err u208))
(define-constant ERR_STAKE_LOCKED (err u209))

;; Token constants
(define-constant TOKEN_SYMBOL "LOGI")
(define-constant TOKEN_NAME "LogiChain Token")
(define-constant TOTAL_SUPPLY u100000000) ;; 100 million LOGI tokens
(define-constant DECIMALS u6) ;; 6 decimal places

;; Reward structure (in micro-tokens)
(define-constant BASE_SHIPMENT_REWARD u5000000) ;; 5 LOGI
(define-constant BASE_PICKUP_REWARD u10000000) ;; 10 LOGI
(define-constant BASE_TRANSIT_UPDATE_REWARD u2000000) ;; 2 LOGI
(define-constant BASE_DELIVERY_REWARD u50000000) ;; 50 LOGI
(define-constant ON_TIME_BONUS u25000000) ;; 25 LOGI
(define-constant PERFECT_CONDITION_BONUS u15000000) ;; 15 LOGI
(define-constant FIVE_STAR_BONUS u10000000) ;; 10 LOGI
(define-constant VERIFIER_REWARD u5000000) ;; 5 LOGI
(define-constant EXCEPTION_RESOLUTION_REWARD u20000000) ;; 20 LOGI

;; Staking requirements (in micro-tokens)
(define-constant CARRIER_STAKE_REQUIREMENT u1000000000) ;; 1000 LOGI
(define-constant VERIFIER_STAKE_REQUIREMENT u500000000) ;; 500 LOGI
(define-constant PREMIUM_STAKE_REQUIREMENT u5000000000) ;; 5000 LOGI

;; Staking and governance
(define-constant STAKING_REWARD_RATE u6) ;; 6% APY
(define-constant BLOCKS_PER_YEAR u52560) ;; Approximate blocks per year
(define-constant UNSTAKING_COOLDOWN u1440) ;; 1 day cooldown
(define-constant SLASH_PENALTY_RATE u20) ;; 20% penalty for failures

;; Data Variables
(define-data-var contract-admin principal CONTRACT_OWNER)
(define-data-var total-supply-in-circulation uint u0)
(define-data-var total-staked uint u0)
(define-data-var total-rewards-distributed uint u0)
(define-data-var reward-pool-balance uint TOTAL_SUPPLY)
(define-data-var next-stake-id uint u1)

;; Data Maps

;; Token balances - maps principal to token balance
(define-map token-balances
  principal
  uint
)

;; Staking information - maps principal to staking details
(define-map staking-info
  principal
  {
    staked-amount: uint,
    stake-start-block: uint,
    last-reward-claim-block: uint,
    unclaimed-rewards: uint,
    carrier-status: bool,
    verifier-status: bool,
    premium-status: bool,
    unstaking-amount: uint,
    unstaking-block: uint
  }
)

;; Reward claims tracking - maps shipment-id to claim information
(define-map shipment-rewards
  uint ;; shipment-id
  {
    base-reward-claimed: bool,
    pickup-reward-claimed: bool,
    delivery-reward-claimed: bool,
    bonus-rewards-claimed: (list 5 (string-ascii 20)),
    total-rewards-earned: uint,
    claimer: principal,
    last-claim-block: uint
  }
)

;; Performance multipliers - maps principal to performance data
(define-map performance-multipliers
  principal
  {
    total-deliveries: uint,
    successful-deliveries: uint,
    average-rating: uint,
    on-time-percentage: uint,
    current-multiplier: uint,
    last-updated: uint
  }
)

;; Penalty tracking - maps principal to penalty information
(define-map penalty-records
  principal
  {
    total-penalties: uint,
    failed-deliveries: uint,
    late-deliveries: uint,
    customer-complaints: uint,
    slashed-amount: uint,
    last-penalty-date: uint
  }
)

;; Transaction history for transparency
(define-map transaction-history
  uint ;; transaction-id
  {
    from: (optional principal),
    to: principal,
    amount: uint,
    transaction-type: (string-ascii 50),
    block-height: uint,
    shipment-id: (optional uint),
    memo: (string-ascii 200)
  }
)

;; Helper counters
(define-data-var next-transaction-id uint u1)

;; Helper Functions

;; Get current block height
(define-private (get-current-time)
  stacks-block-height
)

;; Calculate staking rewards based on time and rate
(define-private (calculate-staking-rewards (staked-amount uint) (blocks-staked uint))
  (let (
    (annual-reward (/ (* staked-amount STAKING_REWARD_RATE) u100))
    (block-reward (/ annual-reward BLOCKS_PER_YEAR))
  )
    (* block-reward blocks-staked)
  )
)

;; Calculate performance multiplier
(define-private (calculate-performance-multiplier (success-rate uint) (rating uint) (on-time uint))
  (let (
    (base-multiplier u100)
    (success-bonus (if (>= success-rate u90) u20 u0))
    (rating-bonus (if (>= rating u4) u15 u0))
    (punctuality-bonus (if (>= on-time u95) u25 u0))
  )
    (+ base-multiplier success-bonus rating-bonus punctuality-bonus)
  )
)

;; Record transaction for transparency
(define-private (record-transaction 
  (from (optional principal))
  (to principal)
  (amount uint)
  (tx-type (string-ascii 50))
  (shipment-id (optional uint))
  (memo (string-ascii 200))
)
  (let (
    (tx-id (var-get next-transaction-id))
  )
    (map-set transaction-history tx-id {
      from: from,
      to: to,
      amount: amount,
      transaction-type: tx-type,
      block-height: (get-current-time),
      shipment-id: shipment-id,
      memo: memo
    })
    (var-set next-transaction-id (+ tx-id u1))
    tx-id
  )
)

;; Internal token transfer function
(define-private (transfer-tokens-internal (from (optional principal)) (to principal) (amount uint))
  (if (is-some from)
    (let (
      (sender (unwrap-panic from))
      (sender-balance (default-to u0 (map-get? token-balances sender)))
    )
      ;; Check sufficient balance
      (asserts! (>= sender-balance amount) ERR_INSUFFICIENT_BALANCE)
      
      ;; Update balances
      (map-set token-balances sender (- sender-balance amount))
      (map-set token-balances to (+ (default-to u0 (map-get? token-balances to)) amount))
      (ok true)
    )
    ;; Minting tokens (from None means minting from reward pool)
    (begin
      (map-set token-balances to (+ (default-to u0 (map-get? token-balances to)) amount))
      (var-set total-supply-in-circulation (+ (var-get total-supply-in-circulation) amount))
      (var-set reward-pool-balance (- (var-get reward-pool-balance) amount))
      (ok true)
    )
  )
)

;; Public Functions

;; Stake tokens for carrier/verifier status
(define-public (stake-tokens (amount uint) (service-type (string-ascii 20)))
  (let (
    (current-balance (default-to u0 (map-get? token-balances tx-sender)))
    (current-staking (default-to 
      { staked-amount: u0, stake-start-block: u0, last-reward-claim-block: u0,
        unclaimed-rewards: u0, carrier-status: false, verifier-status: false,
        premium-status: false, unstaking-amount: u0, unstaking-block: u0 }
      (map-get? staking-info tx-sender)
    ))
    (current-time (get-current-time))
  )
    ;; Check sufficient balance
    (asserts! (>= current-balance amount) ERR_INSUFFICIENT_BALANCE)
    
    ;; Check minimum amount
    (asserts! (> amount u0) ERR_INVALID_INPUT)
    
    ;; Calculate any unclaimed staking rewards
    (let (
      (unclaimed-rewards (if (> (get staked-amount current-staking) u0)
        (calculate-staking-rewards 
          (get staked-amount current-staking)
          (- current-time (get last-reward-claim-block current-staking))
        )
        u0
      ))
      (new-staked-amount (+ (get staked-amount current-staking) amount))
      (carrier-status (or (get carrier-status current-staking) 
                         (and (is-eq service-type "carrier") (>= new-staked-amount CARRIER_STAKE_REQUIREMENT))))
      (verifier-status (or (get verifier-status current-staking)
                          (and (is-eq service-type "verifier") (>= new-staked-amount VERIFIER_STAKE_REQUIREMENT))))
      (premium-status (>= new-staked-amount PREMIUM_STAKE_REQUIREMENT))
    )
      ;; Transfer tokens from balance to staking
      (unwrap-panic (transfer-tokens-internal (some tx-sender) tx-sender u0)) ;; This just validates balance
      (map-set token-balances tx-sender (- current-balance amount))
      
      ;; Update staking info
      (map-set staking-info tx-sender {
        staked-amount: new-staked-amount,
        stake-start-block: (if (is-eq (get staked-amount current-staking) u0) current-time (get stake-start-block current-staking)),
        last-reward-claim-block: current-time,
        unclaimed-rewards: (+ (get unclaimed-rewards current-staking) unclaimed-rewards),
        carrier-status: carrier-status,
        verifier-status: verifier-status,
        premium-status: premium-status,
        unstaking-amount: u0,
        unstaking-block: u0
      })
      
      ;; Update global staked amount
      (var-set total-staked (+ (var-get total-staked) amount))
      
      ;; Record transaction
      (record-transaction (some tx-sender) tx-sender amount "staking" none "Token staking for logistics services")
      
      (ok { staked-amount: new-staked-amount, carrier-status: carrier-status, verifier-status: verifier-status, premium-status: premium-status })
    )
  )
)

;; Initiate unstaking process (with cooldown)
(define-public (initiate-unstaking (amount uint))
  (let (
    (current-staking (unwrap! (map-get? staking-info tx-sender) ERR_NOT_FOUND))
    (current-time (get-current-time))
  )
    ;; Check sufficient staked amount
    (asserts! (>= (get staked-amount current-staking) amount) ERR_INSUFFICIENT_STAKED)
    
    ;; Update unstaking info
    (map-set staking-info tx-sender (merge current-staking {
      unstaking-amount: amount,
      unstaking-block: current-time
    }))
    
    (ok { unstaking-amount: amount, cooldown-blocks: UNSTAKING_COOLDOWN })
  )
)

;; Complete unstaking after cooldown
(define-public (complete-unstaking)
  (let (
    (current-staking (unwrap! (map-get? staking-info tx-sender) ERR_NOT_FOUND))
    (current-time (get-current-time))
    (unstaking-amount (get unstaking-amount current-staking))
  )
    ;; Check if cooldown period has passed
    (asserts! (> (- current-time (get unstaking-block current-staking)) UNSTAKING_COOLDOWN) ERR_STAKE_LOCKED)
    
    ;; Check if there's an active unstaking request
    (asserts! (> unstaking-amount u0) ERR_INVALID_INPUT)
    
    ;; Calculate any unclaimed staking rewards
    (let (
      (unclaimed-rewards (calculate-staking-rewards 
        (get staked-amount current-staking)
        (- current-time (get last-reward-claim-block current-staking))
      ))
      (new-staked-amount (- (get staked-amount current-staking) unstaking-amount))
      (carrier-status (and (get carrier-status current-staking) (>= new-staked-amount CARRIER_STAKE_REQUIREMENT)))
      (verifier-status (and (get verifier-status current-staking) (>= new-staked-amount VERIFIER_STAKE_REQUIREMENT)))
      (premium-status (>= new-staked-amount PREMIUM_STAKE_REQUIREMENT))
    )
      ;; Transfer tokens back to balance
      (map-set token-balances tx-sender (+ (default-to u0 (map-get? token-balances tx-sender)) unstaking-amount))
      
      ;; Update staking info
      (map-set staking-info tx-sender {
        staked-amount: new-staked-amount,
        stake-start-block: (get stake-start-block current-staking),
        last-reward-claim-block: current-time,
        unclaimed-rewards: (+ (get unclaimed-rewards current-staking) unclaimed-rewards),
        carrier-status: carrier-status,
        verifier-status: verifier-status,
        premium-status: premium-status,
        unstaking-amount: u0,
        unstaking-block: u0
      })
      
      ;; Update global staked amount
      (var-set total-staked (- (var-get total-staked) unstaking-amount))
      
      ;; Record transaction
      (record-transaction none tx-sender unstaking-amount "unstaking" none "Token unstaking completed")
      
      (ok { unstaked-amount: unstaking-amount, remaining-staked: new-staked-amount })
    )
  )
)

;; Claim delivery reward
(define-public (claim-delivery-reward (shipment-id uint))
  (let (
    (existing-claim (default-to 
      { base-reward-claimed: false, pickup-reward-claimed: false, 
        delivery-reward-claimed: false, bonus-rewards-claimed: (list),
        total-rewards-earned: u0, claimer: tx-sender, last-claim-block: u0 }
      (map-get? shipment-rewards shipment-id)
    ))
    (current-time (get-current-time))
  )
    ;; Check if delivery reward already claimed
    (asserts! (not (get delivery-reward-claimed existing-claim)) ERR_REWARD_ALREADY_CLAIMED)
    
    ;; Calculate reward with performance multiplier
    (let (
      (base-reward BASE_DELIVERY_REWARD)
      (performance-info (default-to 
        { total-deliveries: u0, successful-deliveries: u0, average-rating: u0,
          on-time-percentage: u0, current-multiplier: u100, last-updated: u0 }
        (map-get? performance-multipliers tx-sender)
      ))
      (multiplier (get current-multiplier performance-info))
      (total-reward (/ (* base-reward multiplier) u100))
    )
      ;; Transfer reward tokens
      (unwrap-panic (transfer-tokens-internal none tx-sender total-reward))
      
      ;; Update reward claim record
      (map-set shipment-rewards shipment-id (merge existing-claim {
        delivery-reward-claimed: true,
        total-rewards-earned: (+ (get total-rewards-earned existing-claim) total-reward),
        claimer: tx-sender,
        last-claim-block: current-time
      }))
      
      ;; Update global statistics
      (var-set total-rewards-distributed (+ (var-get total-rewards-distributed) total-reward))
      
      ;; Record transaction
      (record-transaction none tx-sender total-reward "delivery-reward" (some shipment-id) "Delivery completion reward")
      
      (ok total-reward)
    )
  )
)

;; Claim bonus reward
(define-public (claim-bonus-reward (shipment-id uint) (bonus-type (string-ascii 20)))
  (let (
    (existing-claim (unwrap! (map-get? shipment-rewards shipment-id) ERR_NOT_FOUND))
    (current-time (get-current-time))
  )
    ;; Check if this bonus already claimed
    (asserts! (is-none (index-of? (get bonus-rewards-claimed existing-claim) bonus-type)) 
      ERR_REWARD_ALREADY_CLAIMED)
    
    ;; Calculate bonus reward
    (let (
      (bonus-reward (if (is-eq bonus-type "on-time")
        ON_TIME_BONUS
        (if (is-eq bonus-type "perfect-condition")
          PERFECT_CONDITION_BONUS
          (if (is-eq bonus-type "five-star")
            FIVE_STAR_BONUS
            (if (is-eq bonus-type "exception-resolution")
              EXCEPTION_RESOLUTION_REWARD
              u0
            )
          )
        )
      ))
    )
      (asserts! (> bonus-reward u0) ERR_INVALID_INPUT)
      
      ;; Transfer bonus reward
      (unwrap-panic (transfer-tokens-internal none tx-sender bonus-reward))
      
      ;; Update claim record
      (let (
        (updated-bonuses (unwrap! (as-max-len? 
          (append (get bonus-rewards-claimed existing-claim) bonus-type) u5) 
          ERR_INVALID_INPUT))
      )
        (map-set shipment-rewards shipment-id (merge existing-claim {
          bonus-rewards-claimed: updated-bonuses,
          total-rewards-earned: (+ (get total-rewards-earned existing-claim) bonus-reward),
          last-claim-block: current-time
        }))
      )
      
      ;; Update global statistics
      (var-set total-rewards-distributed (+ (var-get total-rewards-distributed) bonus-reward))
      
      ;; Record transaction
      (record-transaction none tx-sender bonus-reward "bonus-reward" (some shipment-id) "Performance bonus reward")
      
      (ok bonus-reward)
    )
  )
)

;; Claim staking rewards
(define-public (claim-staking-rewards)
  (let (
    (current-staking (unwrap! (map-get? staking-info tx-sender) ERR_NOT_FOUND))
    (current-time (get-current-time))
  )
    ;; Calculate total rewards
    (let (
      (time-rewards (calculate-staking-rewards 
        (get staked-amount current-staking)
        (- current-time (get last-reward-claim-block current-staking))
      ))
      (total-rewards (+ (get unclaimed-rewards current-staking) time-rewards))
    )
      (asserts! (> total-rewards u0) ERR_INVALID_INPUT)
      
      ;; Transfer rewards
      (unwrap-panic (transfer-tokens-internal none tx-sender total-rewards))
      
      ;; Update staking info
      (map-set staking-info tx-sender (merge current-staking {
        last-reward-claim-block: current-time,
        unclaimed-rewards: u0
      }))
      
      ;; Record transaction
      (record-transaction none tx-sender total-rewards "staking-reward" none "Staking rewards claim")
      
      (ok total-rewards)
    )
  )
)

;; Transfer tokens between users
(define-public (transfer-tokens (recipient principal) (amount uint))
  (let (
    (sender-balance (default-to u0 (map-get? token-balances tx-sender)))
  )
    ;; Check sufficient balance
    (asserts! (>= sender-balance amount) ERR_INSUFFICIENT_BALANCE)
    (asserts! (> amount u0) ERR_INVALID_INPUT)
    
    ;; Transfer tokens
    (unwrap-panic (transfer-tokens-internal (some tx-sender) recipient amount))
    
    ;; Record transaction
    (record-transaction (some tx-sender) recipient amount "transfer" none "Token transfer")
    
    (ok true)
  )
)

;; Update performance multiplier
(define-public (update-performance-multiplier 
  (total-deliveries uint)
  (successful-deliveries uint)
  (average-rating uint)
  (on-time-percentage uint)
)
  (let (
    (current-time (get-current-time))
    (success-rate (if (> total-deliveries u0)
      (/ (* successful-deliveries u100) total-deliveries)
      u0
    ))
    (multiplier (calculate-performance-multiplier success-rate average-rating on-time-percentage))
  )
    ;; Only carrier or admin can update
    (asserts! (or 
      (get carrier-status 
        (default-to { staked-amount: u0, stake-start-block: u0, last-reward-claim-block: u0,
                     unclaimed-rewards: u0, carrier-status: false, verifier-status: false,
                     premium-status: false, unstaking-amount: u0, unstaking-block: u0 }
                   (map-get? staking-info tx-sender)))
      (is-eq tx-sender (var-get contract-admin))
    ) ERR_UNAUTHORIZED)
    
    ;; Update performance data
    (map-set performance-multipliers tx-sender {
      total-deliveries: total-deliveries,
      successful-deliveries: successful-deliveries,
      average-rating: average-rating,
      on-time-percentage: on-time-percentage,
      current-multiplier: multiplier,
      last-updated: current-time
    })
    
    (ok multiplier)
  )
)

;; Slash stake for poor performance
(define-public (slash-stake (carrier principal) (reason (string-ascii 100)))
  (let (
    (current-staking (unwrap! (map-get? staking-info carrier) ERR_NOT_FOUND))
    (penalty-amount (/ (* (get staked-amount current-staking) SLASH_PENALTY_RATE) u100))
    (current-time (get-current-time))
  )
    ;; Only admin can slash stakes
    (asserts! (is-eq tx-sender (var-get contract-admin)) ERR_UNAUTHORIZED)
    
    ;; Update staking info with penalty
    (map-set staking-info carrier (merge current-staking {
      staked-amount: (- (get staked-amount current-staking) penalty-amount)
    }))
    
    ;; Record penalty
    (let (
      (current-penalties (default-to 
        { total-penalties: u0, failed-deliveries: u0, late-deliveries: u0,
          customer-complaints: u0, slashed-amount: u0, last-penalty-date: u0 }
        (map-get? penalty-records carrier)
      ))
    )
      (map-set penalty-records carrier (merge current-penalties {
        total-penalties: (+ (get total-penalties current-penalties) u1),
        slashed-amount: (+ (get slashed-amount current-penalties) penalty-amount),
        last-penalty-date: current-time
      }))
    )
    
    ;; Update global stats
    (var-set total-staked (- (var-get total-staked) penalty-amount))
    
    ;; Record transaction
    (record-transaction (some carrier) carrier penalty-amount "slash-penalty" none reason)
    
    (ok penalty-amount)
  )
)

;; Read-Only Functions

;; Get token balance
(define-read-only (get-token-balance (holder principal))
  (default-to u0 (map-get? token-balances holder))
)

;; Get staking information
(define-read-only (get-staking-info (staker principal))
  (map-get? staking-info staker)
)

;; Get reward claim status for shipment
(define-read-only (get-reward-claim-status (shipment-id uint))
  (map-get? shipment-rewards shipment-id)
)

;; Get performance multiplier
(define-read-only (get-performance-multiplier (carrier principal))
  (map-get? performance-multipliers carrier)
)

;; Get penalty record
(define-read-only (get-penalty-record (carrier principal))
  (map-get? penalty-records carrier)
)

;; Calculate potential reward
(define-read-only (calculate-potential-reward (reward-type (string-ascii 20)) (carrier principal))
  (let (
    (base-reward (if (is-eq reward-type "delivery")
      BASE_DELIVERY_REWARD
      (if (is-eq reward-type "pickup")
        BASE_PICKUP_REWARD
        (if (is-eq reward-type "shipment")
          BASE_SHIPMENT_REWARD
          u0
        )
      )
    ))
    (performance-info (default-to 
      { total-deliveries: u0, successful-deliveries: u0, average-rating: u0,
        on-time-percentage: u0, current-multiplier: u100, last-updated: u0 }
      (map-get? performance-multipliers carrier)
    ))
    (multiplier (get current-multiplier performance-info))
  )
    (/ (* base-reward multiplier) u100)
  )
)

;; Get system token statistics
(define-read-only (get-token-stats)
  {
    total-supply: TOTAL_SUPPLY,
    circulating-supply: (var-get total-supply-in-circulation),
    total-staked: (var-get total-staked),
    reward-pool-balance: (var-get reward-pool-balance),
    total-rewards-distributed: (var-get total-rewards-distributed)
  }
)

;; Check if user is qualified carrier
(define-read-only (is-qualified-carrier (user principal))
  (get carrier-status 
    (default-to { staked-amount: u0, stake-start-block: u0, last-reward-claim-block: u0,
                 unclaimed-rewards: u0, carrier-status: false, verifier-status: false,
                 premium-status: false, unstaking-amount: u0, unstaking-block: u0 }
               (map-get? staking-info user)))
)

;; Check if user is qualified verifier
(define-read-only (is-qualified-verifier (user principal))
  (get verifier-status 
    (default-to { staked-amount: u0, stake-start-block: u0, last-reward-claim-block: u0,
                 unclaimed-rewards: u0, carrier-status: false, verifier-status: false,
                 premium-status: false, unstaking-amount: u0, unstaking-block: u0 }
               (map-get? staking-info user)))
)

;; Get transaction history
(define-read-only (get-transaction (tx-id uint))
  (map-get? transaction-history tx-id)
)

;; title: logistics-rewards
;; version:
;; summary:
;; description:

;; traits
;;

;; token definitions
;;

;; constants
;;

;; data vars
;;

;; data maps
;;

;; public functions
;;

;; read only functions
;;

;; private functions
;;

