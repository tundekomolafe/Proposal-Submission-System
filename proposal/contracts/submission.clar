;; Proposal Submission System Smart Contract
;; A comprehensive system for creating, voting, and managing proposals

;; Error constants
(define-constant ERR-NOT-AUTHORIZED (err u100))
(define-constant ERR-PROPOSAL-NOT-FOUND (err u101))
(define-constant ERR-ALREADY-VOTED (err u102))
(define-constant ERR-PROPOSAL-EXPIRED (err u103))
(define-constant ERR-INVALID-DURATION (err u104))
(define-constant ERR-INSUFFICIENT-STAKE (err u105))
(define-constant ERR-PROPOSAL-ACTIVE (err u106))
(define-constant ERR-INVALID-STATUS (err u107))
(define-constant ERR-INVALID-INPUT (err u108))

;; Constants
(define-constant CONTRACT-OWNER tx-sender)
(define-constant MIN-PROPOSAL-DURATION u144) ;; ~1 day in blocks
(define-constant MAX-PROPOSAL-DURATION u14400) ;; ~100 days
(define-constant MIN-STAKE u1000000) ;; 1 STX in microSTX
(define-constant VOTING-THRESHOLD u51) ;; 51% threshold
(define-constant MAX-VOTING-POWER u1000000)
(define-constant MAX-TITLE-LENGTH u100)
(define-constant MAX-DESC-LENGTH u500)

;; Data variables
(define-data-var proposal-counter uint u0)
(define-data-var min-voting-power uint u1)
(define-data-var governance-token principal .governance-token)

;; Proposal status enum: 0=active, 1=passed, 2=rejected, 3=executed
(define-data-var proposal-status-active uint u0)
(define-data-var proposal-status-passed uint u1)
(define-data-var proposal-status-rejected uint u2)
(define-data-var proposal-status-executed uint u3)

;; Data structures
(define-map proposals uint {
  proposer: principal,
  title: (string-ascii 100),
  description: (string-utf8 500),
  end-block: uint,
  yes-votes: uint,
  no-votes: uint,
  total-votes: uint,
  status: uint,
  stake-amount: uint,
  created-at: uint
})

(define-map proposal-voters {proposal-id: uint, voter: principal} {
  vote: bool,
  voting-power: uint,
  voted-at: uint
})

(define-map user-voting-power principal uint)
(define-map user-proposals principal (list 100 uint))

;; Input validation functions
(define-private (is-valid-principal (user principal))
  (not (is-eq user (as-contract tx-sender))))

(define-private (is-valid-voting-power (power uint))
  (and (> power u0) (<= power MAX-VOTING-POWER)))

(define-private (is-valid-title (title (string-ascii 100)))
  (and (> (len title) u0) (<= (len title) MAX-TITLE-LENGTH)))

(define-private (is-valid-description (description (string-utf8 500)))
  (and (> (len description) u0) (<= (len description) MAX-DESC-LENGTH)))

(define-private (is-valid-vote-choice (support bool))
  (or (is-eq support true) (is-eq support false)))

;; Read-only functions
(define-read-only (get-proposal (proposal-id uint))
  (map-get? proposals proposal-id))

(define-read-only (get-proposal-count)
  (var-get proposal-counter))

(define-read-only (has-voted (proposal-id uint) (voter principal))
  (is-some (map-get? proposal-voters {proposal-id: proposal-id, voter: voter})))

(define-read-only (get-vote (proposal-id uint) (voter principal))
  (map-get? proposal-voters {proposal-id: proposal-id, voter: voter}))

(define-read-only (get-voting-power (user principal))
  (default-to u0 (map-get? user-voting-power user)))

(define-read-only (get-user-proposals (user principal))
  (default-to (list) (map-get? user-proposals user)))

(define-read-only (is-proposal-active (proposal-id uint))
  (match (map-get? proposals proposal-id)
    proposal (and 
      (is-eq (get status proposal) (var-get proposal-status-active))
      (<= block-height (get end-block proposal)))
    false))

(define-read-only (calculate-vote-result (yes-votes uint) (no-votes uint))
  (let ((total-votes (+ yes-votes no-votes)))
    (if (is-eq total-votes u0)
      u0
      (/ (* yes-votes u100) total-votes))))

;; Private functions
(define-private (update-user-proposals (user principal) (proposal-id uint))
  (let ((current-proposals (get-user-proposals user)))
    (map-set user-proposals user (unwrap-panic (as-max-len? (append current-proposals proposal-id) u100)))))

(define-private (finalize-proposal (proposal-id uint))
  (match (map-get? proposals proposal-id)
    proposal (let (
      (vote-percentage (calculate-vote-result (get yes-votes proposal) (get no-votes proposal)))
      (new-status (if (>= vote-percentage VOTING-THRESHOLD) 
                    (var-get proposal-status-passed) 
                    (var-get proposal-status-rejected))))
      (map-set proposals proposal-id (merge proposal {status: new-status}))
      (ok new-status))
    ERR-PROPOSAL-NOT-FOUND))

;; Public functions with proper input validation
(define-public (set-voting-power (user principal) (power uint))
  (begin
    (asserts! (is-eq tx-sender CONTRACT-OWNER) ERR-NOT-AUTHORIZED)
    (asserts! (is-valid-principal user) ERR-INVALID-INPUT)
    (asserts! (is-valid-voting-power power) ERR-INVALID-INPUT)
    (map-set user-voting-power user power)
    (ok true)))

(define-public (create-proposal 
  (title (string-ascii 100)) 
  (description (string-utf8 500)) 
  (duration uint))
  (let (
    (proposal-id (+ (var-get proposal-counter) u1))
    (end-block (+ block-height duration))
    (user-power (get-voting-power tx-sender))
    (validated-title title)
    (validated-description description))
    
    ;; Input validation
    (asserts! (is-valid-title validated-title) ERR-INVALID-INPUT)
    (asserts! (is-valid-description validated-description) ERR-INVALID-INPUT)
    (asserts! (>= duration MIN-PROPOSAL-DURATION) ERR-INVALID-DURATION)
    (asserts! (<= duration MAX-PROPOSAL-DURATION) ERR-INVALID-DURATION)
    (asserts! (>= user-power (var-get min-voting-power)) ERR-NOT-AUTHORIZED)
    
    ;; Transfer stake
    (try! (stx-transfer? MIN-STAKE tx-sender (as-contract tx-sender)))
    
    ;; Create proposal with validated inputs
    (map-set proposals proposal-id {
      proposer: tx-sender,
      title: validated-title,
      description: validated-description,
      end-block: end-block,
      yes-votes: u0,
      no-votes: u0,
      total-votes: u0,
      status: (var-get proposal-status-active),
      stake-amount: MIN-STAKE,
      created-at: block-height
    })
    
    ;; Update counters and mappings
    (var-set proposal-counter proposal-id)
    (update-user-proposals tx-sender proposal-id)
    (ok proposal-id)))

(define-public (vote (proposal-id uint) (support bool))
  (let (
    (voter-power (get-voting-power tx-sender))
    (proposal (unwrap! (map-get? proposals proposal-id) ERR-PROPOSAL-NOT-FOUND))
    (validated-vote support))
    
    ;; Input validation
    (asserts! (is-valid-vote-choice validated-vote) ERR-INVALID-INPUT)
    (asserts! (is-proposal-active proposal-id) ERR-PROPOSAL-EXPIRED)
    (asserts! (> voter-power u0) ERR-NOT-AUTHORIZED)
    (asserts! (not (has-voted proposal-id tx-sender)) ERR-ALREADY-VOTED)
    
    ;; Record vote with validated input
    (map-set proposal-voters 
      {proposal-id: proposal-id, voter: tx-sender}
      {vote: validated-vote, voting-power: voter-power, voted-at: block-height})
    
    ;; Update proposal vote counts
    (let (
      (new-yes-votes (if validated-vote (+ (get yes-votes proposal) voter-power) (get yes-votes proposal)))
      (new-no-votes (if validated-vote (get no-votes proposal) (+ (get no-votes proposal) voter-power)))
      (new-total-votes (+ (get total-votes proposal) voter-power)))
      
      (map-set proposals proposal-id 
        (merge proposal {
          yes-votes: new-yes-votes,
          no-votes: new-no-votes,
          total-votes: new-total-votes
        }))
      (ok true))))

(define-public (execute-proposal (proposal-id uint))
  (let ((proposal (unwrap! (map-get? proposals proposal-id) ERR-PROPOSAL-NOT-FOUND)))
    
    (asserts! (not (is-proposal-active proposal-id)) ERR-PROPOSAL-ACTIVE)
    (asserts! (is-eq (get status proposal) (var-get proposal-status-active)) ERR-INVALID-STATUS)
    
    ;; Finalize proposal status
    (let ((final-status (try! (finalize-proposal proposal-id))))
      
      ;; Return stake if proposal passed
      (if (is-eq final-status (var-get proposal-status-passed))
        (begin
          (try! (as-contract (stx-transfer? (get stake-amount proposal) tx-sender (get proposer proposal))))
          (map-set proposals proposal-id (merge proposal {status: (var-get proposal-status-executed)}))
          (ok {executed: true, passed: true}))
        (ok {executed: true, passed: false})))))

(define-public (emergency-cancel (proposal-id uint))
  (let ((proposal (unwrap! (map-get? proposals proposal-id) ERR-PROPOSAL-NOT-FOUND)))
    
    (asserts! (is-eq tx-sender CONTRACT-OWNER) ERR-NOT-AUTHORIZED)
    (asserts! (is-eq (get status proposal) (var-get proposal-status-active)) ERR-INVALID-STATUS)
    
    (map-set proposals proposal-id (merge proposal {status: (var-get proposal-status-rejected)}))
    (ok true)))

;; Initialize contract
(begin
  (map-set user-voting-power CONTRACT-OWNER u100)
  (var-set min-voting-power u1))