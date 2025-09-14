;; Universal Points Ledger
;; Manages creation, transfer, and redemption of loyalty points across multiple merchant networks

(define-constant ERR-NOT-AUTHORIZED (err u401))
(define-constant ERR-INSUFFICIENT-POINTS (err u402))
(define-constant ERR-MERCHANT-NOT-FOUND (err u404))
(define-constant ERR-INVALID-AMOUNT (err u400))
(define-constant ERR-TRANSFER-FAILED (err u500))

(define-data-var total-merchants uint u0)
(define-data-var total-points-issued uint u0)
(define-data-var total-points-redeemed uint u0)

;; Customer point balances
(define-map customer-balances
    { customer: principal, merchant: principal }
    { points: uint, last-updated: uint }
)

;; Merchant configurations
(define-map merchants
    { merchant: principal }
    {
        name: (string-ascii 50),
        exchange-rate: uint, ;; points per STX
        active: bool,
        total-issued: uint,
        total-redeemed: uint,
        registered-at: uint
    }
)

;; Point transaction history
(define-map transactions
    { tx-id: uint }
    {
        from: (optional principal),
        to: principal,
        merchant: principal,
        amount: uint,
        tx-type: (string-ascii 10), ;; "issue", "redeem", "transfer"
        timestamp: uint
    }
)

(define-data-var transaction-counter uint u0)

;; Register merchant
(define-public (register-merchant (name (string-ascii 50)) (exchange-rate uint))
    (let ((merchant tx-sender))
        (asserts! (> exchange-rate u0) ERR-INVALID-AMOUNT)
        (map-set merchants { merchant: merchant }
            {
                name: name,
                exchange-rate: exchange-rate,
                active: true,
                total-issued: u0,
                total-redeemed: u0,
                registered-at: block-height
            }
        )
        (var-set total-merchants (+ (var-get total-merchants) u1))
        (ok true)
    )
)

;; Issue points to customer
(define-public (issue-points (customer principal) (amount uint))
    (let ((merchant tx-sender)
          (merchant-data (unwrap! (map-get? merchants { merchant: merchant }) ERR-MERCHANT-NOT-FOUND))
          (current-balance (default-to { points: u0, last-updated: u0 }
                                     (map-get? customer-balances { customer: customer, merchant: merchant })))
          (tx-id (+ (var-get transaction-counter) u1)))
        
        (asserts! (> amount u0) ERR-INVALID-AMOUNT)
        (asserts! (get active merchant-data) ERR-NOT-AUTHORIZED)
        
        ;; Update customer balance
        (map-set customer-balances { customer: customer, merchant: merchant }
            {
                points: (+ (get points current-balance) amount),
                last-updated: block-height
            }
        )
        
        ;; Update merchant stats
        (map-set merchants { merchant: merchant }
            (merge merchant-data {
                total-issued: (+ (get total-issued merchant-data) amount)
            })
        )
        
        ;; Record transaction
        (map-set transactions { tx-id: tx-id }
            {
                from: none,
                to: customer,
                merchant: merchant,
                amount: amount,
                tx-type: "issue",
                timestamp: block-height
            }
        )
        
        ;; Update global counters
        (var-set transaction-counter tx-id)
        (var-set total-points-issued (+ (var-get total-points-issued) amount))
        
        (ok tx-id)
    )
)

;; Redeem points from customer
(define-public (redeem-points (customer principal) (amount uint))
    (let ((merchant tx-sender)
          (merchant-data (unwrap! (map-get? merchants { merchant: merchant }) ERR-MERCHANT-NOT-FOUND))
          (current-balance (unwrap! (map-get? customer-balances { customer: customer, merchant: merchant })
                                  ERR-INSUFFICIENT-POINTS))
          (tx-id (+ (var-get transaction-counter) u1)))
        
        (asserts! (> amount u0) ERR-INVALID-AMOUNT)
        (asserts! (get active merchant-data) ERR-NOT-AUTHORIZED)
        (asserts! (>= (get points current-balance) amount) ERR-INSUFFICIENT-POINTS)
        
        ;; Update customer balance
        (map-set customer-balances { customer: customer, merchant: merchant }
            {
                points: (- (get points current-balance) amount),
                last-updated: block-height
            }
        )
        
        ;; Update merchant stats
        (map-set merchants { merchant: merchant }
            (merge merchant-data {
                total-redeemed: (+ (get total-redeemed merchant-data) amount)
            })
        )
        
        ;; Record transaction
        (map-set transactions { tx-id: tx-id }
            {
                from: (some customer),
                to: merchant,
                merchant: merchant,
                amount: amount,
                tx-type: "redeem",
                timestamp: block-height
            }
        )
        
        ;; Update global counters
        (var-set transaction-counter tx-id)
        (var-set total-points-redeemed (+ (var-get total-points-redeemed) amount))
        
        (ok tx-id)
    )
)

;; Transfer points between merchants for same customer
(define-public (transfer-points (customer principal) (from-merchant principal) (to-merchant principal) (amount uint))
    (let ((from-balance (unwrap! (map-get? customer-balances { customer: customer, merchant: from-merchant })
                                ERR-INSUFFICIENT-POINTS))
          (to-balance (default-to { points: u0, last-updated: u0 }
                                 (map-get? customer-balances { customer: customer, merchant: to-merchant })))
          (from-merchant-data (unwrap! (map-get? merchants { merchant: from-merchant }) ERR-MERCHANT-NOT-FOUND))
          (to-merchant-data (unwrap! (map-get? merchants { merchant: to-merchant }) ERR-MERCHANT-NOT-FOUND))
          (tx-id (+ (var-get transaction-counter) u1)))
        
        (asserts! (> amount u0) ERR-INVALID-AMOUNT)
        (asserts! (>= (get points from-balance) amount) ERR-INSUFFICIENT-POINTS)
        (asserts! (get active from-merchant-data) ERR-NOT-AUTHORIZED)
        (asserts! (get active to-merchant-data) ERR-NOT-AUTHORIZED)
        
        ;; Calculate conversion rate (simplified - same rate for now)
        (let ((converted-amount amount))
            
            ;; Update from-merchant balance
            (map-set customer-balances { customer: customer, merchant: from-merchant }
                {
                    points: (- (get points from-balance) amount),
                    last-updated: block-height
                }
            )
            
            ;; Update to-merchant balance
            (map-set customer-balances { customer: customer, merchant: to-merchant }
                {
                    points: (+ (get points to-balance) converted-amount),
                    last-updated: block-height
                }
            )
            
            ;; Record transaction
            (map-set transactions { tx-id: tx-id }
                {
                    from: (some from-merchant),
                    to: to-merchant,
                    merchant: from-merchant, ;; Use from-merchant as primary
                    amount: amount,
                    tx-type: "transfer",
                    timestamp: block-height
                }
            )
            
            (var-set transaction-counter tx-id)
            (ok tx-id)
        )
    )
)

;; Update merchant status
(define-public (update-merchant-status (active bool))
    (let ((merchant tx-sender)
          (merchant-data (unwrap! (map-get? merchants { merchant: merchant }) ERR-MERCHANT-NOT-FOUND)))
        
        (map-set merchants { merchant: merchant }
            (merge merchant-data { active: active })
        )
        (ok true)
    )
)

;; Read-only functions
(define-read-only (get-customer-balance (customer principal) (merchant principal))
    (map-get? customer-balances { customer: customer, merchant: merchant })
)

(define-read-only (get-merchant-info (merchant principal))
    (map-get? merchants { merchant: merchant })
)

(define-read-only (get-transaction (tx-id uint))
    (map-get? transactions { tx-id: tx-id })
)

(define-read-only (get-network-stats)
    {
        total-merchants: (var-get total-merchants),
        total-points-issued: (var-get total-points-issued),
        total-points-redeemed: (var-get total-points-redeemed),
        total-transactions: (var-get transaction-counter)
    }
)

(define-read-only (get-customer-total-points (customer principal))
    ;; Simplified - would need to iterate through all merchants in practice
    (var-get total-points-issued)
)