;; Mobile-First Microfinance Contract for Emerging Markets
;; Designed for low-data, offline-first usage with SMS/USSD integration
;; Uses timestamp-based tracking and simple operations

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u100))
(define-constant err-not-found (err u101))
(define-constant err-already-exists (err u102))
(define-constant err-invalid-amount (err u103))
(define-constant err-unauthorized (err u104))
(define-constant err-insufficient-balance (err u105))
(define-constant err-account-inactive (err u106))
(define-constant err-daily-limit-exceeded (err u107))
(define-constant err-loan-active (err u108))
(define-constant err-loan-overdue (err u109))
(define-constant err-invalid-pin (err u110))
(define-constant err-account-locked (err u111))

;; Maximum values optimized for mobile/emerging markets
(define-constant max-daily-transactions u5)
(define-constant max-daily-amount u1000000) ;; 1 STX daily limit
(define-constant min-transaction-amount u1000) ;; 0.001 STX minimum
(define-constant loan-interest-rate u5) ;; 5% interest
(define-constant max-loan-amount u5000000) ;; 5 STX max loan

;; Data Variables
(define-data-var total-users uint u0)
(define-data-var total-transactions uint u0)
(define-data-var loan-nonce uint u0)

;; Data Maps

;; User accounts (optimized for mobile - minimal data)
(define-map user-accounts
    principal
    {
        phone-hash: (buff 32), ;; Hashed phone number for privacy
        balance: uint,
        is-active: bool,
        is-verified: bool,
        is-locked: bool,
        created-at: uint,
        last-activity: uint,
        total-sent: uint,
        total-received: uint,
        failed-pin-attempts: uint
    }
)

;; Daily transaction tracking (resets every 24 hours)
(define-map daily-limits
    {user: principal, day: uint} ;; day = timestamp / 86400
    {
        transaction-count: uint,
        total-amount: uint
    }
)

;; Transaction history (lightweight for mobile)
(define-map transactions
    uint ;; transaction-id
    {
        from: principal,
        to: principal,
        amount: uint,
        tx-type: (string-ascii 20), ;; "send", "receive", "loan", "repay"
        timestamp: uint,
        day: uint ;; for easy daily queries
    }
)

;; Simple peer-to-peer loans
(define-map loans
    uint ;; loan-id
    {
        borrower: principal,
        lender: principal,
        principal-amount: uint,
        interest-amount: uint,
        total-due: uint,
        amount-repaid: uint,
        issued-at: uint,
        due-at: uint,
        status: (string-ascii 20) ;; "active", "repaid", "overdue"
    }
)

;; Active loan tracking (one loan per user at a time)
(define-map active-loans
    principal ;; borrower
    uint ;; loan-id
)

;; Savings goals (for financial inclusion)
(define-map savings-goals
    principal
    {
        target-amount: uint,
        saved-amount: uint,
        goal-name: (string-ascii 50),
        created-at: uint,
        target-date: uint,
        is-active: bool
    }
)

;; Agent/merchant accounts (for cash-in/cash-out points)
(define-map agents
    principal
    {
        name: (string-ascii 50),
        location-hash: (buff 32), ;; Hashed location
        total-served: uint,
        commission-earned: uint,
        is-active: bool,
        registered-at: uint
    }
)

;; Read-only functions

(define-read-only (get-user-account (user principal))
    (map-get? user-accounts user)
)

(define-read-only (get-balance (user principal))
    (match (map-get? user-accounts user)
        account
        (ok (get balance account))
        (err err-not-found)
    )
)

(define-read-only (get-daily-usage (user principal) (day uint))
    (default-to 
        {transaction-count: u0, total-amount: u0}
        (map-get? daily-limits {user: user, day: day})
    )
)

(define-read-only (get-transaction (tx-id uint))
    (map-get? transactions tx-id)
)

(define-read-only (get-loan (loan-id uint))
    (map-get? loans loan-id)
)

(define-read-only (get-active-loan (borrower principal))
    (match (map-get? active-loans borrower)
        loan-id
        (map-get? loans loan-id)
        none
    )
)

(define-read-only (get-savings-goal (user principal))
    (map-get? savings-goals user)
)

(define-read-only (calculate-day (timestamp uint))
    (/ timestamp u86400) ;; Convert timestamp to day number
)

(define-read-only (is-agent (user principal))
    (is-some (map-get? agents user))
)

;; Public functions

;; Register new user (mobile-friendly)
(define-public (register-user (phone-hash (buff 32)) (timestamp uint))
    (begin
        (asserts! (is-none (map-get? user-accounts tx-sender)) err-already-exists)
        
        (map-set user-accounts tx-sender {
            phone-hash: phone-hash,
            balance: u0,
            is-active: true,
            is-verified: false,
            is-locked: false,
            created-at: timestamp,
            last-activity: timestamp,
            total-sent: u0,
            total-received: u0,
            failed-pin-attempts: u0
        })
        
        (var-set total-users (+ (var-get total-users) u1))
        (ok true)
    )
)

;; Deposit funds (cash-in via agent or direct)
(define-public (deposit (amount uint) (timestamp uint))
    (let
        (
            (account (unwrap! (map-get? user-accounts tx-sender) err-not-found))
        )
        (asserts! (>= amount min-transaction-amount) err-invalid-amount)
        (asserts! (get is-active account) err-account-inactive)
        (asserts! (not (get is-locked account)) err-account-locked)
        
        ;; Transfer STX to contract
        (try! (stx-transfer? amount tx-sender (as-contract tx-sender)))
        
        ;; Update account
        (map-set user-accounts tx-sender (merge account {
            balance: (+ (get balance account) amount),
            total-received: (+ (get total-received account) amount),
            last-activity: timestamp
        }))
        
        (ok true)
    )
)

;; Simple peer-to-peer transfer (optimized for mobile)
(define-public (send-money (recipient principal) (amount uint) (timestamp uint))
    (let
        (
            (sender-account (unwrap! (map-get? user-accounts tx-sender) err-not-found))
            (recipient-account (unwrap! (map-get? user-accounts recipient) err-not-found))
            (day (calculate-day timestamp))
            (daily-usage (get-daily-usage tx-sender day))
            (tx-id (+ (var-get total-transactions) u1))
        )
        (asserts! (get is-active sender-account) err-account-inactive)
        (asserts! (get is-active recipient-account) err-account-inactive)
        (asserts! (not (get is-locked sender-account)) err-account-locked)
        (asserts! (>= amount min-transaction-amount) err-invalid-amount)
        (asserts! (>= (get balance sender-account) amount) err-insufficient-balance)
        
        ;; Check daily limits (protect users from fraud)
        (asserts! (< (get transaction-count daily-usage) max-daily-transactions) err-daily-limit-exceeded)
        (asserts! (< (+ (get total-amount daily-usage) amount) max-daily-amount) err-daily-limit-exceeded)
        
        ;; Update sender
        (map-set user-accounts tx-sender (merge sender-account {
            balance: (- (get balance sender-account) amount),
            total-sent: (+ (get total-sent sender-account) amount),
            last-activity: timestamp
        }))
        
        ;; Update recipient
        (map-set user-accounts recipient (merge recipient-account {
            balance: (+ (get balance recipient-account) amount),
            total-received: (+ (get total-received recipient-account) amount),
            last-activity: timestamp
        }))
        
        ;; Update daily limits
        (map-set daily-limits {user: tx-sender, day: day} {
            transaction-count: (+ (get transaction-count daily-usage) u1),
            total-amount: (+ (get total-amount daily-usage) amount)
        })
        
        ;; Record transaction
        (map-set transactions tx-id {
            from: tx-sender,
            to: recipient,
            amount: amount,
            tx-type: "send",
            timestamp: timestamp,
            day: day
        })
        
        (var-set total-transactions tx-id)
        (ok tx-id)
    )
)

;; Withdraw funds (cash-out via agent)
(define-public (withdraw (amount uint) (timestamp uint))
    (let
        (
            (account (unwrap! (map-get? user-accounts tx-sender) err-not-found))
        )
        (asserts! (get is-active account) err-account-inactive)
        (asserts! (not (get is-locked account)) err-account-locked)
        (asserts! (>= amount min-transaction-amount) err-invalid-amount)
        (asserts! (>= (get balance account) amount) err-insufficient-balance)
        
        ;; Transfer STX from contract to user
        (try! (as-contract (stx-transfer? amount tx-sender tx-sender)))
        
        ;; Update account
        (map-set user-accounts tx-sender (merge account {
            balance: (- (get balance account) amount),
            last-activity: timestamp
        }))
        
        (ok true)
    )
)

;; Request microloan
(define-public (request-loan (amount uint) (duration-days uint) (timestamp uint))
    (let
        (
            (borrower-account (unwrap! (map-get? user-accounts tx-sender) err-not-found))
            (loan-id (+ (var-get loan-nonce) u1))
            (interest (/ (* amount loan-interest-rate) u100))
            (total-due (+ amount interest))
            (due-at (+ timestamp (* duration-days u86400)))
        )
        (asserts! (get is-active borrower-account) err-account-inactive)
        (asserts! (get is-verified borrower-account) err-unauthorized) ;; Only verified users can borrow
        (asserts! (is-none (map-get? active-loans tx-sender)) err-loan-active)
        (asserts! (>= amount min-transaction-amount) err-invalid-amount)
        (asserts! (<= amount max-loan-amount) err-invalid-amount)
        (asserts! (> duration-days u0) err-invalid-amount)
        
        ;; Create loan (initially without lender - waiting for funding)
        (map-set loans loan-id {
            borrower: tx-sender,
            lender: contract-owner, ;; Platform initially funds
            principal-amount: amount,
            interest-amount: interest,
            total-due: total-due,
            amount-repaid: u0,
            issued-at: timestamp,
            due-at: due-at,
            status: "active"
        })
        
        ;; Mark as active loan
        (map-set active-loans tx-sender loan-id)
        
        ;; Credit borrower's account
        (map-set user-accounts tx-sender (merge borrower-account {
            balance: (+ (get balance borrower-account) amount),
            last-activity: timestamp
        }))
        
        (var-set loan-nonce loan-id)
        (ok loan-id)
    )
)

;; Repay loan (can be partial or full)
(define-public (repay-loan (amount uint) (timestamp uint))
    (let
        (
            (loan-id (unwrap! (map-get? active-loans tx-sender) err-not-found))
            (loan (unwrap! (map-get? loans loan-id) err-not-found))
            (borrower-account (unwrap! (map-get? user-accounts tx-sender) err-not-found))
            (remaining-due (- (get total-due loan) (get amount-repaid loan)))
            (payment-amount (if (<= remaining-due amount) remaining-due amount))
        )
        (asserts! (is-eq (get status loan) "active") err-not-found)
        (asserts! (>= (get balance borrower-account) payment-amount) err-insufficient-balance)
        
        ;; Update borrower account
        (map-set user-accounts tx-sender (merge borrower-account {
            balance: (- (get balance borrower-account) payment-amount),
            last-activity: timestamp
        }))
        
        ;; Update loan
        (let
            (
                (new-amount-repaid (+ (get amount-repaid loan) payment-amount))
                (is-fully-repaid (>= new-amount-repaid (get total-due loan)))
            )
            (map-set loans loan-id (merge loan {
                amount-repaid: new-amount-repaid,
                status: (if is-fully-repaid "repaid" "active")
            }))
            
            ;; Remove from active loans if fully repaid
            (if is-fully-repaid
                (map-delete active-loans tx-sender)
                true
            )
        )
        
        (ok payment-amount)
    )
)

;; Set savings goal
(define-public (create-savings-goal 
    (target-amount uint) 
    (goal-name (string-ascii 50))
    (target-date uint)
    (timestamp uint))
    (let
        (
            (account (unwrap! (map-get? user-accounts tx-sender) err-not-found))
        )
        (asserts! (get is-active account) err-account-inactive)
        (asserts! (> target-amount u0) err-invalid-amount)
        (asserts! (> target-date timestamp) err-invalid-amount)
        
        (map-set savings-goals tx-sender {
            target-amount: target-amount,
            saved-amount: u0,
            goal-name: goal-name,
            created-at: timestamp,
            target-date: target-date,
            is-active: true
        })
        
        (ok true)
    )
)

;; Add to savings goal
(define-public (add-to-savings (amount uint) (timestamp uint))
    (let
        (
            (account (unwrap! (map-get? user-accounts tx-sender) err-not-found))
            (goal (unwrap! (map-get? savings-goals tx-sender) err-not-found))
        )
        (asserts! (get is-active goal) err-account-inactive)
        (asserts! (>= (get balance account) amount) err-insufficient-balance)
        
        ;; Update savings goal
        (map-set savings-goals tx-sender (merge goal {
            saved-amount: (+ (get saved-amount goal) amount)
        }))
        
        (ok true)
    )
)

;; Register as agent/merchant
(define-public (register-agent 
    (name (string-ascii 50))
    (location-hash (buff 32))
    (timestamp uint))
    (begin
        (asserts! (is-none (map-get? agents tx-sender)) err-already-exists)
        
        (map-set agents tx-sender {
            name: name,
            location-hash: location-hash,
            total-served: u0,
            commission-earned: u0,
            is-active: true,
            registered-at: timestamp
        })
        
        (ok true)
    )
)

;; Verify user (KYC - can be done by agents)
(define-public (verify-user (user principal))
    (let
        (
            (account (unwrap! (map-get? user-accounts user) err-not-found))
        )
        (asserts! (or (is-eq tx-sender contract-owner) (is-agent tx-sender)) err-unauthorized)
        
        (map-set user-accounts user (merge account {
            is-verified: true
        }))
        
        (ok true)
    )
)

;; Lock account (security feature)
(define-public (lock-account (user principal))
    (let
        (
            (account (unwrap! (map-get? user-accounts user) err-not-found))
        )
        (asserts! (or (is-eq tx-sender user) (is-eq tx-sender contract-owner)) err-unauthorized)
        
        (map-set user-accounts user (merge account {
            is-locked: true
        }))
        
        (ok true)
    )
)

;; Unlock account
(define-public (unlock-account (user principal))
    (let
        (
            (account (unwrap! (map-get? user-accounts user) err-not-found))
        )
        (asserts! (is-eq tx-sender contract-owner) err-owner-only)
        
        (map-set user-accounts user (merge account {
            is-locked: false,
            failed-pin-attempts: u0
        }))
        
        (ok true)
    )
)