;; Merchant Rewards Gateway
;; Enables businesses to integrate with the loyalty network and manage reward structures

(define-constant ERR-NOT-AUTHORIZED (err u401))
(define-constant ERR-CAMPAIGN-NOT-FOUND (err u404))
(define-constant ERR-INVALID-CAMPAIGN (err u400))
(define-constant ERR-CAMPAIGN-EXPIRED (err u410))
(define-constant ERR-CAMPAIGN-INACTIVE (err u411))

(define-data-var campaign-counter uint u0)
(define-data-var total-campaigns-created uint u0)
(define-data-var total-campaign-budget uint u0)

;; Campaign data structure
(define-map campaigns
    { campaign-id: uint }
    {
        merchant: principal,
        name: (string-ascii 50),
        description: (string-ascii 200),
        points-per-stx: uint,
        budget: uint,
        remaining-budget: uint,
        start-block: uint,
        end-block: uint,
        active: bool,
        total-participants: uint,
        total-points-issued: uint,
        created-at: uint
    }
)

;; Customer campaign participation
(define-map campaign-participants
    { campaign-id: uint, customer: principal }
    { points-earned: uint, last-participated: uint, participation-count: uint }
)

;; Merchant analytics
(define-map merchant-analytics
    { merchant: principal }
    {
        total-campaigns: uint,
        total-budget-allocated: uint,
        total-points-distributed: uint,
        total-customers-engaged: uint,
        avg-campaign-performance: uint,
        last-campaign-created: uint
    }
)

;; Customer engagement tracking
(define-map customer-engagement
    { customer: principal, merchant: principal }
    {
        first-interaction: uint,
        last-interaction: uint,
        total-campaigns-participated: uint,
        total-points-earned: uint,
        engagement-score: uint
    }
)

;; Create reward campaign
(define-public (create-campaign 
    (name (string-ascii 50))
    (description (string-ascii 200))
    (points-per-stx uint)
    (budget uint)
    (duration-blocks uint)
)
    (let ((campaign-id (+ (var-get campaign-counter) u1))
          (merchant tx-sender)
          (start-block block-height)
          (end-block (+ block-height duration-blocks)))
        
        (asserts! (> budget u0) ERR-INVALID-CAMPAIGN)
        (asserts! (> points-per-stx u0) ERR-INVALID-CAMPAIGN)
        (asserts! (> duration-blocks u0) ERR-INVALID-CAMPAIGN)
        
        ;; Create campaign
        (map-set campaigns { campaign-id: campaign-id }
            {
                merchant: merchant,
                name: name,
                description: description,
                points-per-stx: points-per-stx,
                budget: budget,
                remaining-budget: budget,
                start-block: start-block,
                end-block: end-block,
                active: true,
                total-participants: u0,
                total-points-issued: u0,
                created-at: block-height
            }
        )
        
        ;; Update counters
        (var-set campaign-counter campaign-id)
        (var-set total-campaigns-created (+ (var-get total-campaigns-created) u1))
        (var-set total-campaign-budget (+ (var-get total-campaign-budget) budget))
        
        ;; Update merchant analytics
        (let ((current-analytics (default-to
                                 { total-campaigns: u0, total-budget-allocated: u0,
                                   total-points-distributed: u0, total-customers-engaged: u0,
                                   avg-campaign-performance: u0, last-campaign-created: u0 }
                                 (map-get? merchant-analytics { merchant: merchant }))))
            (map-set merchant-analytics { merchant: merchant }
                (merge current-analytics {
                    total-campaigns: (+ (get total-campaigns current-analytics) u1),
                    total-budget-allocated: (+ (get total-budget-allocated current-analytics) budget),
                    last-campaign-created: block-height
                })
            )
        )
        
        (ok campaign-id)
    )
)

;; Participate in campaign (earn points)
(define-public (participate-in-campaign (campaign-id uint) (stx-spent uint))
    (let ((campaign (unwrap! (map-get? campaigns { campaign-id: campaign-id }) ERR-CAMPAIGN-NOT-FOUND))
          (customer tx-sender)
          (points-to-earn (* stx-spent (get points-per-stx campaign)))
          (current-participation (default-to
                                 { points-earned: u0, last-participated: u0, participation-count: u0 }
                                 (map-get? campaign-participants { campaign-id: campaign-id, customer: customer }))))
        
        ;; Validation checks
        (asserts! (get active campaign) ERR-CAMPAIGN-INACTIVE)
        (asserts! (>= block-height (get start-block campaign)) ERR-INVALID-CAMPAIGN)
        (asserts! (<= block-height (get end-block campaign)) ERR-CAMPAIGN-EXPIRED)
        (asserts! (>= (get remaining-budget campaign) points-to-earn) ERR-INVALID-CAMPAIGN)
        (asserts! (> stx-spent u0) ERR-INVALID-CAMPAIGN)
        
        ;; Update campaign participation
        (map-set campaign-participants { campaign-id: campaign-id, customer: customer }
            {
                points-earned: (+ (get points-earned current-participation) points-to-earn),
                last-participated: block-height,
                participation-count: (+ (get participation-count current-participation) u1)
            }
        )
        
        ;; Update campaign stats
        (let ((is-new-participant (is-eq (get participation-count current-participation) u0)))
            (map-set campaigns { campaign-id: campaign-id }
                (merge campaign {
                    remaining-budget: (- (get remaining-budget campaign) points-to-earn),
                    total-participants: (if is-new-participant 
                                       (+ (get total-participants campaign) u1)
                                       (get total-participants campaign)),
                    total-points-issued: (+ (get total-points-issued campaign) points-to-earn)
                })
            )
        )
        
        ;; Update customer engagement
        (let ((current-engagement (default-to
                                  { first-interaction: block-height, last-interaction: u0,
                                    total-campaigns-participated: u0, total-points-earned: u0,
                                    engagement-score: u0 }
                                  (map-get? customer-engagement { customer: customer, merchant: (get merchant campaign) }))))
            (map-set customer-engagement { customer: customer, merchant: (get merchant campaign) }
                (merge current-engagement {
                    last-interaction: block-height,
                    total-campaigns-participated: (+ (get total-campaigns-participated current-engagement) u1),
                    total-points-earned: (+ (get total-points-earned current-engagement) points-to-earn),
                    engagement-score: (+ (get engagement-score current-engagement) u10) ;; Simple scoring
                })
            )
        )
        
        ;; Update merchant analytics
        (let ((merchant-stats (unwrap-panic (map-get? merchant-analytics { merchant: (get merchant campaign) }))))
            (map-set merchant-analytics { merchant: (get merchant campaign) }
                (merge merchant-stats {
                    total-points-distributed: (+ (get total-points-distributed merchant-stats) points-to-earn),
                    total-customers-engaged: (+ (get total-customers-engaged merchant-stats) 
                                               (if (is-eq (get participation-count current-participation) u0) u1 u0))
                })
            )
        )
        
        (ok points-to-earn)
    )
)

;; Update campaign status
(define-public (update-campaign-status (campaign-id uint) (active bool))
    (let ((campaign (unwrap! (map-get? campaigns { campaign-id: campaign-id }) ERR-CAMPAIGN-NOT-FOUND)))
        (asserts! (is-eq (get merchant campaign) tx-sender) ERR-NOT-AUTHORIZED)
        
        (map-set campaigns { campaign-id: campaign-id }
            (merge campaign { active: active })
        )
        (ok true)
    )
)

;; End campaign early
(define-public (end-campaign (campaign-id uint))
    (let ((campaign (unwrap! (map-get? campaigns { campaign-id: campaign-id }) ERR-CAMPAIGN-NOT-FOUND)))
        (asserts! (is-eq (get merchant campaign) tx-sender) ERR-NOT-AUTHORIZED)
        (asserts! (get active campaign) ERR-CAMPAIGN-INACTIVE)
        
        (map-set campaigns { campaign-id: campaign-id }
            (merge campaign { 
                active: false,
                end-block: block-height
            })
        )
        (ok true)
    )
)

;; Extend campaign duration
(define-public (extend-campaign (campaign-id uint) (additional-blocks uint))
    (let ((campaign (unwrap! (map-get? campaigns { campaign-id: campaign-id }) ERR-CAMPAIGN-NOT-FOUND)))
        (asserts! (is-eq (get merchant campaign) tx-sender) ERR-NOT-AUTHORIZED)
        (asserts! (get active campaign) ERR-CAMPAIGN-INACTIVE)
        (asserts! (> additional-blocks u0) ERR-INVALID-CAMPAIGN)
        
        (map-set campaigns { campaign-id: campaign-id }
            (merge campaign { 
                end-block: (+ (get end-block campaign) additional-blocks)
            })
        )
        (ok true)
    )
)

;; Add budget to existing campaign
(define-public (add-campaign-budget (campaign-id uint) (additional-budget uint))
    (let ((campaign (unwrap! (map-get? campaigns { campaign-id: campaign-id }) ERR-CAMPAIGN-NOT-FOUND)))
        (asserts! (is-eq (get merchant campaign) tx-sender) ERR-NOT-AUTHORIZED)
        (asserts! (get active campaign) ERR-CAMPAIGN-INACTIVE)
        (asserts! (> additional-budget u0) ERR-INVALID-CAMPAIGN)
        
        (map-set campaigns { campaign-id: campaign-id }
            (merge campaign { 
                budget: (+ (get budget campaign) additional-budget),
                remaining-budget: (+ (get remaining-budget campaign) additional-budget)
            })
        )
        
        ;; Update global budget tracking
        (var-set total-campaign-budget (+ (var-get total-campaign-budget) additional-budget))
        
        (ok true)
    )
)

;; Read-only functions
(define-read-only (get-campaign (campaign-id uint))
    (map-get? campaigns { campaign-id: campaign-id })
)

(define-read-only (get-campaign-participation (campaign-id uint) (customer principal))
    (map-get? campaign-participants { campaign-id: campaign-id, customer: customer })
)

(define-read-only (get-merchant-analytics (merchant principal))
    (map-get? merchant-analytics { merchant: merchant })
)

(define-read-only (get-customer-engagement (customer principal) (merchant principal))
    (map-get? customer-engagement { customer: customer, merchant: merchant })
)

(define-read-only (get-network-campaign-stats)
    {
        total-campaigns: (var-get total-campaigns-created),
        total-budget-allocated: (var-get total-campaign-budget),
        active-campaigns: (var-get campaign-counter) ;; Simplified
    }
)

(define-read-only (is-campaign-active (campaign-id uint))
    (match (map-get? campaigns { campaign-id: campaign-id })
        campaign (and (get active campaign)
                     (>= block-height (get start-block campaign))
                     (<= block-height (get end-block campaign)))
        false
    )
)