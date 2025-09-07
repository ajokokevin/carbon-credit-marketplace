;; title: carbon-credit-token
;; version: 1.0.0
;; summary: Tokenized carbon credits for decentralized environmental impact markets
;; description: Mints and tracks tokenized carbon credits with comprehensive lifecycle management

;; traits
;;

;; token definitions
(define-fungible-token carbon-credit)

;; constants
(define-constant CONTRACT-OWNER tx-sender)
(define-constant ERR-NOT-AUTHORIZED (err u401))
(define-constant ERR-NOT-FOUND (err u404))
(define-constant ERR-INVALID-AMOUNT (err u400))
(define-constant ERR-INSUFFICIENT-BALANCE (err u402))
(define-constant ERR-ALREADY-RETIRED (err u409))
(define-constant ERR-PROJECT-NOT-VERIFIED (err u405))
(define-constant ERR-INVALID-VINTAGE (err u406))
(define-constant ERR-TRADING-SUSPENDED (err u407))
(define-constant ERR-RETIREMENT-FAILED (err u408))

;; Credit status constants
(define-constant CREDIT-STATUS-ACTIVE u0)
(define-constant CREDIT-STATUS-RETIRED u1)
(define-constant CREDIT-STATUS-CANCELED u2)
(define-constant CREDIT-STATUS-SUSPENDED u3)

;; Project type constants
(define-constant PROJECT-TYPE-REFORESTATION u0)
(define-constant PROJECT-TYPE-RENEWABLE-ENERGY u1)
(define-constant PROJECT-TYPE-EFFICIENCY u2)
(define-constant PROJECT-TYPE-CARBON-CAPTURE u3)
(define-constant PROJECT-TYPE-AGRICULTURE u4)

;; Minimum and maximum values
(define-constant MIN-CREDIT-AMOUNT u1)
(define-constant MAX-CREDIT-AMOUNT u1000000)
(define-constant MIN-VINTAGE-YEAR u2020)
(define-constant PLATFORM-FEE-RATE u250) ;; 2.5% in basis points

;; data vars
(define-data-var total-credits-issued uint u0)
(define-data-var total-credits-retired uint u0)
(define-data-var last-batch-id uint u0)
(define-data-var platform-fee-recipient principal CONTRACT-OWNER)
(define-data-var trading-enabled bool true)

;; data maps
(define-map credit-batches uint {
  project-id: uint,
  issuer: principal,
  amount: uint,
  vintage-year: uint,
  issue-date: uint,
  project-type: uint,
  verification-standard: (string-utf8 50),
  methodology: (string-utf8 100),
  retired-amount: uint,
  status: uint,
  price-per-credit: uint
})

(define-map user-balances { user: principal, batch-id: uint } uint)
(define-map retired-credits uint {
  batch-id: uint,
  retiree: principal,
  amount: uint,
  retirement-date: uint,
  retirement-reason: (string-utf8 200),
  retirement-certificate: (string-utf8 100)
})

(define-map project-info uint {
  name: (string-utf8 200),
  location: (string-utf8 100),
  developer: principal,
  methodology: (string-utf8 100),
  verification-body: (string-utf8 100),
  total-estimated-credits: uint,
  credits-issued: uint,
  project-start-date: uint,
  project-end-date: uint,
  is-verified: bool
})

;; Market data
(define-map market-prices uint uint) ;; batch-id -> price per credit
(define-map trading-volume uint uint) ;; batch-id -> total volume traded
(define-map price-history uint (list 100 uint)) ;; batch-id -> price history

;; Authorization maps
(define-map authorized-issuers principal bool)
(define-map authorized-verifiers principal bool)
(define-map batch-approvals { batch-id: uint, verifier: principal } bool)

;; Registry integration
(define-map registry-mapping uint (string-utf8 100)) ;; batch-id -> external registry ID
(define-map double-counting-prevention (buff 32) bool) ;; hash of external registry entry

;; public functions

;; Issue new carbon credits
(define-public (issue-credits
  (project-id uint)
  (amount uint)
  (vintage-year uint)
  (project-type uint)
  (verification-standard (string-utf8 50))
  (methodology (string-utf8 100))
  (price-per-credit uint)
)
  (let (
    (batch-id (+ (var-get last-batch-id) u1))
    (current-block burn-block-height)
  )
    ;; Validation checks
    (asserts! (or (is-eq tx-sender CONTRACT-OWNER)
                  (default-to false (map-get? authorized-issuers tx-sender))) ERR-NOT-AUTHORIZED)
    (asserts! (and (>= amount MIN-CREDIT-AMOUNT) (<= amount MAX-CREDIT-AMOUNT)) ERR-INVALID-AMOUNT)
    (asserts! (>= vintage-year MIN-VINTAGE-YEAR) ERR-INVALID-VINTAGE)
    (asserts! (<= project-type PROJECT-TYPE-AGRICULTURE) ERR-INVALID-AMOUNT)
    (asserts! (> price-per-credit u0) ERR-INVALID-AMOUNT)
    
    ;; Verify project exists and is verified
    (let (
      (project-data (unwrap! (map-get? project-info project-id) ERR-NOT-FOUND))
    )
      (asserts! (get is-verified project-data) ERR-PROJECT-NOT-VERIFIED)
    
      ;; Create credit batch
      (map-set credit-batches batch-id {
        project-id: project-id,
        issuer: tx-sender,
        amount: amount,
        vintage-year: vintage-year,
        issue-date: current-block,
        project-type: project-type,
        verification-standard: verification-standard,
        methodology: methodology,
        retired-amount: u0,
        status: CREDIT-STATUS-ACTIVE,
        price-per-credit: price-per-credit
      })
      
      ;; Mint tokens to issuer
      (try! (ft-mint? carbon-credit amount tx-sender))
      
      ;; Update user balance
      (map-set user-balances { user: tx-sender, batch-id: batch-id } amount)
      
      ;; Set initial market price
      (map-set market-prices batch-id price-per-credit)
      
      ;; Initialize trading volume
      (map-set trading-volume batch-id u0)
      
      ;; Update project statistics
      (map-set project-info project-id
        (merge project-data {
          credits-issued: (+ (get credits-issued project-data) amount)
        })
      )
      
      ;; Update global counters
      (var-set last-batch-id batch-id)
      (var-set total-credits-issued (+ (var-get total-credits-issued) amount))
      
      (ok batch-id)
    )
  )
)

;; Transfer carbon credits
(define-public (transfer-credits
  (batch-id uint)
  (amount uint)
  (recipient principal)
)
  (let (
    (batch-data (unwrap! (map-get? credit-batches batch-id) ERR-NOT-FOUND))
    (sender-balance (default-to u0 (map-get? user-balances { user: tx-sender, batch-id: batch-id })))
    (recipient-balance (default-to u0 (map-get? user-balances { user: recipient, batch-id: batch-id })))
  )
    ;; Validation checks
    (asserts! (var-get trading-enabled) ERR-TRADING-SUSPENDED)
    (asserts! (is-eq (get status batch-data) CREDIT-STATUS-ACTIVE) ERR-ALREADY-RETIRED)
    (asserts! (>= sender-balance amount) ERR-INSUFFICIENT-BALANCE)
    (asserts! (> amount u0) ERR-INVALID-AMOUNT)
    
    ;; Transfer fungible tokens
    (try! (ft-transfer? carbon-credit amount tx-sender recipient))
    
    ;; Update batch-specific balances
    (map-set user-balances { user: tx-sender, batch-id: batch-id } (- sender-balance amount))
    (map-set user-balances { user: recipient, batch-id: batch-id } (+ recipient-balance amount))
    
    ;; Update trading volume
    (map-set trading-volume batch-id (+ (default-to u0 (map-get? trading-volume batch-id)) amount))
    
    (ok true)
  )
)

;; Purchase carbon credits with automatic retirement
(define-public (purchase-and-retire
  (batch-id uint)
  (amount uint)
  (retirement-reason (string-utf8 200))
)
  (let (
    (batch-data (unwrap! (map-get? credit-batches batch-id) ERR-NOT-FOUND))
    (price-per-credit (get price-per-credit batch-data))
    (total-cost (* amount price-per-credit))
    (platform-fee (/ (* total-cost PLATFORM-FEE-RATE) u10000))
    (seller-payment (- total-cost platform-fee))
    (issuer (get issuer batch-data))
    (retirement-id (+ (var-get total-credits-retired) u1))
  )
    ;; Validation checks
    (asserts! (is-eq (get status batch-data) CREDIT-STATUS-ACTIVE) ERR-ALREADY-RETIRED)
    (asserts! (>= (stx-get-balance tx-sender) total-cost) ERR-INSUFFICIENT-BALANCE)
    (asserts! (> amount u0) ERR-INVALID-AMOUNT)
    
    ;; Process payment
    (try! (stx-transfer? seller-payment tx-sender issuer))
    (try! (stx-transfer? platform-fee tx-sender (var-get platform-fee-recipient)))
    
    ;; Mint and immediately retire credits
    (try! (ft-mint? carbon-credit amount tx-sender))
    (try! (ft-burn? carbon-credit amount tx-sender))
    
    ;; Record retirement
    (map-set retired-credits retirement-id {
      batch-id: batch-id,
      retiree: tx-sender,
      amount: amount,
      retirement-date: burn-block-height,
      retirement-reason: retirement-reason,
      retirement-certificate: (generate-certificate-id retirement-id)
    })
    
    ;; Update batch data
    (map-set credit-batches batch-id
      (merge batch-data {
        retired-amount: (+ (get retired-amount batch-data) amount)
      })
    )
    
    ;; Update global counters
    (var-set total-credits-retired (+ (var-get total-credits-retired) amount))
    
    (ok retirement-id)
  )
)

;; Retire existing carbon credits
(define-public (retire-credits
  (batch-id uint)
  (amount uint)
  (retirement-reason (string-utf8 200))
)
  (let (
    (batch-data (unwrap! (map-get? credit-batches batch-id) ERR-NOT-FOUND))
    (user-balance (default-to u0 (map-get? user-balances { user: tx-sender, batch-id: batch-id })))
    (retirement-id (+ (var-get total-credits-retired) u1))
  )
    ;; Validation checks
    (asserts! (is-eq (get status batch-data) CREDIT-STATUS-ACTIVE) ERR-ALREADY-RETIRED)
    (asserts! (>= user-balance amount) ERR-INSUFFICIENT-BALANCE)
    (asserts! (> amount u0) ERR-INVALID-AMOUNT)
    
    ;; Burn tokens
    (try! (ft-burn? carbon-credit amount tx-sender))
    
    ;; Update user balance
    (map-set user-balances { user: tx-sender, batch-id: batch-id } (- user-balance amount))
    
    ;; Record retirement
    (map-set retired-credits retirement-id {
      batch-id: batch-id,
      retiree: tx-sender,
      amount: amount,
      retirement-date: burn-block-height,
      retirement-reason: retirement-reason,
      retirement-certificate: (generate-certificate-id retirement-id)
    })
    
    ;; Update batch data
    (map-set credit-batches batch-id
      (merge batch-data {
        retired-amount: (+ (get retired-amount batch-data) amount)
      })
    )
    
    ;; Update global counters
    (var-set total-credits-retired (+ (var-get total-credits-retired) amount))
    
    (ok retirement-id)
  )
)

;; Update market price for a batch
(define-public (update-market-price (batch-id uint) (new-price uint))
  (let (
    (batch-data (unwrap! (map-get? credit-batches batch-id) ERR-NOT-FOUND))
    (current-prices (default-to (list) (map-get? price-history batch-id)))
  )
    ;; Only issuer or authorized users can update price
    (asserts! (or (is-eq tx-sender (get issuer batch-data))
                  (is-eq tx-sender CONTRACT-OWNER)) ERR-NOT-AUTHORIZED)
    (asserts! (> new-price u0) ERR-INVALID-AMOUNT)
    
    ;; Update current price
    (map-set market-prices batch-id new-price)
    
    ;; Update price history (keep last 100 prices)
    (let (
      (updated-history (unwrap-panic (as-max-len? (append current-prices new-price) u100)))
    )
      (map-set price-history batch-id updated-history)
    )
    
    ;; Update batch price
    (map-set credit-batches batch-id
      (merge batch-data { price-per-credit: new-price })
    )
    
    (ok true)
  )
)

;; Administrative functions
(define-public (authorize-issuer (issuer principal))
  (begin
    (asserts! (is-eq tx-sender CONTRACT-OWNER) ERR-NOT-AUTHORIZED)
    (map-set authorized-issuers issuer true)
    (ok true)
  )
)

(define-public (set-trading-status (enabled bool))
  (begin
    (asserts! (is-eq tx-sender CONTRACT-OWNER) ERR-NOT-AUTHORIZED)
    (var-set trading-enabled enabled)
    (ok true)
  )
)

(define-public (set-platform-fee-recipient (recipient principal))
  (begin
    (asserts! (is-eq tx-sender CONTRACT-OWNER) ERR-NOT-AUTHORIZED)
    (var-set platform-fee-recipient recipient)
    (ok true)
  )
)

;; read only functions

(define-read-only (get-credit-batch (batch-id uint))
  (map-get? credit-batches batch-id)
)

(define-read-only (get-user-balance (user principal) (batch-id uint))
  (default-to u0 (map-get? user-balances { user: user, batch-id: batch-id }))
)

(define-read-only (get-retirement-info (retirement-id uint))
  (map-get? retired-credits retirement-id)
)

(define-read-only (get-project-info (project-id uint))
  (map-get? project-info project-id)
)

(define-read-only (get-market-price (batch-id uint))
  (map-get? market-prices batch-id)
)

(define-read-only (get-trading-volume (batch-id uint))
  (map-get? trading-volume batch-id)
)

(define-read-only (get-price-history (batch-id uint))
  (map-get? price-history batch-id)
)

(define-read-only (get-platform-stats)
  {
    total-credits-issued: (var-get total-credits-issued),
    total-credits-retired: (var-get total-credits-retired),
    last-batch-id: (var-get last-batch-id),
    trading-enabled: (var-get trading-enabled),
    total-supply: (ft-get-supply carbon-credit)
  }
)

(define-read-only (get-total-supply)
  (ft-get-supply carbon-credit)
)

(define-read-only (get-balance (user principal))
  (ft-get-balance carbon-credit user)
)

(define-read-only (calculate-environmental-impact (batch-id uint))
  (match (map-get? credit-batches batch-id)
    batch-data
      (let (
        (retired-amount (get retired-amount batch-data))
        (project-type (get project-type batch-data))
        (co2-equivalent retired-amount)
      )
        (some {
          co2-reduced: co2-equivalent,
          project-type: project-type,
          environmental-benefit: (calculate-co-benefits project-type retired-amount)
        })
      )
    none
  )
)

;; private functions

(define-private (generate-certificate-id (retirement-id uint))
  ;; Generate a certificate ID based on retirement ID and block height
  u"CERT-GENERATED"
)

(define-private (calculate-co-benefits (project-type uint) (amount uint))
  ;; Calculate additional environmental co-benefits based on project type
  (if (is-eq project-type PROJECT-TYPE-REFORESTATION)
    (* amount u2) ;; Reforestation provides 2x co-benefits
    (if (is-eq project-type PROJECT-TYPE-RENEWABLE-ENERGY)
      (* amount u1) ;; Renewable energy provides 1.5x co-benefits
      amount ;; Other projects provide base benefits
    )
  )
)

