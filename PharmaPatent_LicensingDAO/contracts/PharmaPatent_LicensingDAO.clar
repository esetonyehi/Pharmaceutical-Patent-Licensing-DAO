;; Pharmaceutical Patent Licensing DAO
;; A decentralized autonomous organization for managing pharmaceutical patents and licensing

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u100))
(define-constant err-not-found (err u101))
(define-constant err-unauthorized (err u102))
(define-constant err-already-exists (err u103))
(define-constant err-invalid-params (err u104))
(define-constant err-insufficient-votes (err u105))
(define-constant err-already-voted (err u106))
(define-constant err-proposal-expired (err u107))
(define-constant err-proposal-active (err u108))
(define-constant err-insufficient-tokens (err u109))
(define-constant err-patent-not-active (err u110))
(define-constant err-license-exists (err u111))
(define-constant err-payment-failed (err u112))

;; Data Variables
(define-data-var patent-counter uint u0)
(define-data-var proposal-counter uint u0)
(define-data-var license-counter uint u0)
(define-data-var min-proposal-tokens uint u1000)
(define-data-var voting-duration uint u604800) ;; 7 days in seconds
(define-data-var quorum-percentage uint u30) ;; 30% required
(define-data-var dao-treasury uint u0)

;; Data Maps

;; Patent Registry
(define-map patents
  { patent-id: uint }
  {
    owner: principal,
    title: (string-ascii 100),
    description: (string-ascii 500),
    ipfs-hash: (string-ascii 64),
    creation-time: uint,
    status: (string-ascii 20), ;; "active", "expired", "revoked"
    royalty-rate: uint, ;; basis points (e.g., 500 = 5%)
    total-licenses: uint
  }
)

;; License Registry
(define-map licenses
  { license-id: uint }
  {
    patent-id: uint,
    licensee: principal,
    issue-time: uint,
    expiry-time: uint,
    payment-amount: uint,
    status: (string-ascii 20) ;; "active", "expired", "revoked"
  }
)

;; Governance Proposals
(define-map proposals
  { proposal-id: uint }
  {
    proposer: principal,
    proposal-type: (string-ascii 50), ;; "add-patent", "revoke-patent", "change-royalty", "treasury-withdrawal"
    target-id: uint,
    new-value: uint,
    description: (string-ascii 500),
    start-time: uint,
    end-time: uint,
    yes-votes: uint,
    no-votes: uint,
    executed: bool,
    status: (string-ascii 20) ;; "active", "passed", "failed", "executed"
  }
)

;; Vote tracking
(define-map votes
  { proposal-id: uint, voter: principal }
  { vote: bool, tokens: uint }
)

;; Member tokens (governance power)
(define-map member-tokens
  { member: principal }
  { balance: uint }
)

;; Patent ownership verification
(define-map patent-owners
  { owner: principal, patent-id: uint }
  { active: bool }
)

;; License lookup by patent and licensee
(define-map patent-licensees
  { patent-id: uint, licensee: principal }
  { license-id: uint }
)

;; Read-only functions

(define-read-only (get-patent (patent-id uint))
  (map-get? patents { patent-id: patent-id })
)

(define-read-only (get-license (license-id uint))
  (map-get? licenses { license-id: license-id })
)

(define-read-only (get-proposal (proposal-id uint))
  (map-get? proposals { proposal-id: proposal-id })
)

(define-read-only (get-member-tokens (member principal))
  (default-to { balance: u0 }
    (map-get? member-tokens { member: member }))
)

(define-read-only (has-voted (proposal-id uint) (voter principal))
  (is-some (map-get? votes { proposal-id: proposal-id, voter: voter }))
)

(define-read-only (get-vote (proposal-id uint) (voter principal))
  (map-get? votes { proposal-id: proposal-id, voter: voter })
)

(define-read-only (get-dao-treasury)
  (var-get dao-treasury)
)

(define-read-only (get-patent-count)
  (var-get patent-counter)
)

(define-read-only (get-proposal-count)
  (var-get proposal-counter)
)

(define-read-only (check-license-status (patent-id uint) (licensee principal))
  (match (map-get? patent-licensees { patent-id: patent-id, licensee: licensee })
    entry (map-get? licenses { license-id: (get license-id entry) })
    none
  )
)

;; Governance token functions

(define-public (mint-tokens (recipient principal) (amount uint))
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (let
      (
        (current-balance (get balance (get-member-tokens recipient)))
      )
      (map-set member-tokens
        { member: recipient }
        { balance: (+ current-balance amount) }
      )
      (ok true)
    )
  )
)

(define-public (transfer-tokens (recipient principal) (amount uint))
  (let
    (
      (sender-balance (get balance (get-member-tokens tx-sender)))
      (recipient-balance (get balance (get-member-tokens recipient)))
    )
    (asserts! (>= sender-balance amount) err-insufficient-tokens)
    (map-set member-tokens { member: tx-sender } { balance: (- sender-balance amount) })
    (map-set member-tokens { member: recipient } { balance: (+ recipient-balance amount) })
    (ok true)
  )
)

;; Patent Management

(define-public (register-patent 
  (title (string-ascii 100))
  (description (string-ascii 500))
  (ipfs-hash (string-ascii 64))
  (royalty-rate uint)
  (current-time uint))
  (let
    (
      (new-patent-id (+ (var-get patent-counter) u1))
    )
    (asserts! (<= royalty-rate u10000) err-invalid-params) ;; Max 100%
    (asserts! (> (len title) u0) err-invalid-params)
    (asserts! (> current-time u0) err-invalid-params)
    
    (map-set patents
      { patent-id: new-patent-id }
      {
        owner: tx-sender,
        title: title,
        description: description,
        ipfs-hash: ipfs-hash,
        creation-time: current-time,
        status: "active",
        royalty-rate: royalty-rate,
        total-licenses: u0
      }
    )
    
    (map-set patent-owners
      { owner: tx-sender, patent-id: new-patent-id }
      { active: true }
    )
    
    (var-set patent-counter new-patent-id)
    (ok new-patent-id)
  )
)

(define-public (update-royalty-rate (patent-id uint) (new-rate uint))
  (let
    (
      (patent (unwrap! (get-patent patent-id) err-not-found))
    )
    (asserts! (is-eq (get owner patent) tx-sender) err-unauthorized)
    (asserts! (<= new-rate u10000) err-invalid-params)
    
    (map-set patents
      { patent-id: patent-id }
      (merge patent { royalty-rate: new-rate })
    )
    (ok true)
  )
)

;; Licensing Functions

(define-public (purchase-license 
  (patent-id uint) 
  (duration uint)
  (current-time uint))
  (let
    (
      (patent (unwrap! (get-patent patent-id) err-not-found))
      (new-license-id (+ (var-get license-counter) u1))
      (payment-amount (* duration (get royalty-rate patent)))
      (expiry-time (+ current-time duration))
    )
    (asserts! (is-eq (get status patent) "active") err-patent-not-active)
    (asserts! (is-none (map-get? patent-licensees 
      { patent-id: patent-id, licensee: tx-sender })) err-license-exists)
    (asserts! (> duration u0) err-invalid-params)
    (asserts! (> current-time u0) err-invalid-params)
    
    ;; Transfer payment to patent owner
    (unwrap! (stx-transfer? payment-amount tx-sender (get owner patent)) err-payment-failed)
    
    ;; Create license
    (map-set licenses
      { license-id: new-license-id }
      {
        patent-id: patent-id,
        licensee: tx-sender,
        issue-time: current-time,
        expiry-time: expiry-time,
        payment-amount: payment-amount,
        status: "active"
      }
    )
    
    ;; Update patent license count
    (map-set patents
      { patent-id: patent-id }
      (merge patent { total-licenses: (+ (get total-licenses patent) u1) })
    )
    
    ;; Map patent to licensee
    (map-set patent-licensees
      { patent-id: patent-id, licensee: tx-sender }
      { license-id: new-license-id }
    )
    
    (var-set license-counter new-license-id)
    (ok new-license-id)
  )
)

(define-public (revoke-license (license-id uint))
  (let
    (
      (license (unwrap! (get-license license-id) err-not-found))
      (patent (unwrap! (get-patent (get patent-id license)) err-not-found))
    )
    (asserts! (is-eq (get owner patent) tx-sender) err-unauthorized)
    
    (map-set licenses
      { license-id: license-id }
      (merge license { status: "revoked" })
    )
    (ok true)
  )
)

;; Governance Functions

(define-public (create-proposal
  (proposal-type (string-ascii 50))
  (target-id uint)
  (new-value uint)
  (description (string-ascii 500))
  (current-time uint))
  (let
    (
      (member-balance (get balance (get-member-tokens tx-sender)))
      (new-proposal-id (+ (var-get proposal-counter) u1))
      (end-time (+ current-time (var-get voting-duration)))
    )
    (asserts! (>= member-balance (var-get min-proposal-tokens)) err-insufficient-tokens)
    (asserts! (> current-time u0) err-invalid-params)
    (asserts! (> (len description) u0) err-invalid-params)
    
    (map-set proposals
      { proposal-id: new-proposal-id }
      {
        proposer: tx-sender,
        proposal-type: proposal-type,
        target-id: target-id,
        new-value: new-value,
        description: description,
        start-time: current-time,
        end-time: end-time,
        yes-votes: u0,
        no-votes: u0,
        executed: false,
        status: "active"
      }
    )
    
    (var-set proposal-counter new-proposal-id)
    (ok new-proposal-id)
  )
)

(define-public (vote-on-proposal (proposal-id uint) (vote-yes bool) (current-time uint))
  (let
    (
      (proposal (unwrap! (get-proposal proposal-id) err-not-found))
      (voter-tokens (get balance (get-member-tokens tx-sender)))
    )
    (asserts! (> voter-tokens u0) err-insufficient-tokens)
    (asserts! (not (has-voted proposal-id tx-sender)) err-already-voted)
    (asserts! (<= current-time (get end-time proposal)) err-proposal-expired)
    (asserts! (is-eq (get status proposal) "active") err-proposal-active)
    
    ;; Record vote
    (map-set votes
      { proposal-id: proposal-id, voter: tx-sender }
      { vote: vote-yes, tokens: voter-tokens }
    )
    
    ;; Update proposal vote counts
    (map-set proposals
      { proposal-id: proposal-id }
      (merge proposal {
        yes-votes: (if vote-yes 
          (+ (get yes-votes proposal) voter-tokens)
          (get yes-votes proposal)),
        no-votes: (if vote-yes 
          (get no-votes proposal)
          (+ (get no-votes proposal) voter-tokens))
      })
    )
    
    (ok true)
  )
)

(define-public (execute-proposal (proposal-id uint) (current-time uint))
  (let
    (
      (proposal (unwrap! (get-proposal proposal-id) err-not-found))
      (total-votes (+ (get yes-votes proposal) (get no-votes proposal)))
    )
    (asserts! (> current-time (get end-time proposal)) err-proposal-active)
    (asserts! (not (get executed proposal)) err-proposal-active)
    (asserts! (is-eq (get status proposal) "active") err-proposal-active)
    
    ;; Check if quorum reached and passed
    (if (and 
          (>= total-votes (var-get min-proposal-tokens))
          (> (get yes-votes proposal) (get no-votes proposal)))
      (begin
        ;; Execute based on proposal type
        (if (is-eq (get proposal-type proposal) "treasury-withdrawal")
          (try! (execute-treasury-withdrawal 
            (get new-value proposal) 
            (get proposer proposal)))
          true
        )
        
        (map-set proposals
          { proposal-id: proposal-id }
          (merge proposal { executed: true, status: "executed" })
        )
        (ok true)
      )
      (begin
        (map-set proposals
          { proposal-id: proposal-id }
          (merge proposal { status: "failed" })
        )
        (ok false)
      )
    )
  )
)

(define-private (execute-treasury-withdrawal (amount uint) (recipient principal))
  (begin
    (asserts! (<= amount (var-get dao-treasury)) err-insufficient-tokens)
    (var-set dao-treasury (- (var-get dao-treasury) amount))
    (stx-transfer? amount (as-contract tx-sender) recipient)
  )
)

;; Treasury Management

(define-public (deposit-to-treasury (amount uint))
  (begin
    (try! (stx-transfer? amount tx-sender (as-contract tx-sender)))
    (var-set dao-treasury (+ (var-get dao-treasury) amount))
    (ok true)
  )
)

;; Admin Functions

(define-public (set-min-proposal-tokens (new-min uint))
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (var-set min-proposal-tokens new-min)
    (ok true)
  )
)

(define-public (set-voting-duration (new-duration uint))
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (asserts! (> new-duration u0) err-invalid-params)
    (var-set voting-duration new-duration)
    (ok true)
  )
)

(define-public (set-quorum-percentage (new-percentage uint))
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (asserts! (<= new-percentage u100) err-invalid-params)
    (var-set quorum-percentage new-percentage)
    (ok true)
  )
)