;; FarmVote - On-Chain Farmer Cooperative Voting System
;; A decentralized voting system for farmer cooperatives

;; =============================================================================
;; CONSTANTS AND ERROR CODES
;; =============================================================================

;; Error codes
(define-constant ERR-UNAUTHORIZED (err u1001))
(define-constant ERR-MEMBER-NOT-FOUND (err u1002))
(define-constant ERR-MEMBER-ALREADY-EXISTS (err u1003))
(define-constant ERR-PROPOSAL-NOT-FOUND (err u1004))
(define-constant ERR-PROPOSAL-EXPIRED (err u1005))
(define-constant ERR-PROPOSAL-NOT-ACTIVE (err u1006))
(define-constant ERR-ALREADY-VOTED (err u1007))
(define-constant ERR-INVALID-VOTE-TYPE (err u1008))
(define-constant ERR-INSUFFICIENT-QUORUM (err u1009))
(define-constant ERR-PROPOSAL-ALREADY-FINALIZED (err u1010))
(define-constant ERR-INVALID-VOTING-PERIOD (err u1011))
(define-constant ERR-MEMBER-SUSPENDED (err u1012))

;; Contract constants
(define-constant CONTRACT-OWNER tx-sender)
(define-constant DEFAULT-VOTING-PERIOD u144) ;; ~24 hours in blocks
(define-constant MIN-VOTING-PERIOD u72)      ;; ~12 hours in blocks
(define-constant MAX-VOTING-PERIOD u1008)    ;; ~7 days in blocks
(define-constant MIN-QUORUM-PERCENTAGE u30)  ;; 30% minimum quorum
(define-constant APPROVAL-THRESHOLD u50)     ;; 50% approval threshold

;; Vote types
(define-constant VOTE-APPROVE u1)
(define-constant VOTE-REJECT u2)
(define-constant VOTE-ABSTAIN u3)

;; Proposal status
(define-constant STATUS-ACTIVE u1)
(define-constant STATUS-APPROVED u2)
(define-constant STATUS-REJECTED u3)
(define-constant STATUS-EXPIRED u4)

;; Member roles
(define-constant ROLE-ADMIN u1)
(define-constant ROLE-MEMBER u2)
(define-constant ROLE-SUSPENDED u3)

;; =============================================================================
;; DATA STRUCTURES
;; =============================================================================

;; Member information
(define-map members
    principal
    {
        role: uint,
        joined-at: uint,
        voting-power: uint,
        active: bool
    }
)

;; Proposal information
(define-map proposals
    uint
    {
        title: (string-ascii 100),
        description: (string-ascii 500),
        creator: principal,
        created-at: uint,
        voting-end: uint,
        status: uint,
        approve-votes: uint,
        reject-votes: uint,
        abstain-votes: uint,
        total-eligible-voters: uint,
        finalized: bool
    }
)

;; Individual votes tracking
(define-map votes
    {proposal-id: uint, voter: principal}
    {
        vote-type: uint,
        voting-power: uint,
        voted-at: uint
    }
)

;; Cooperative settings
(define-data-var next-proposal-id uint u1)
(define-data-var total-members uint u0)
(define-data-var quorum-percentage uint u50)
(define-data-var approval-threshold uint u60)
(define-data-var cooperative-name (string-ascii 50) "Farm Cooperative")

;; =============================================================================
;; ADMINISTRATIVE FUNCTIONS
;; =============================================================================

;; Initialize the cooperative with the contract deployer as first admin
(define-public (initialize-cooperative (name (string-ascii 50)))
    (begin
        (asserts! (is-eq tx-sender CONTRACT-OWNER) ERR-UNAUTHORIZED)
        (var-set cooperative-name name)
        (map-set members CONTRACT-OWNER {
            role: ROLE-ADMIN,
            joined-at: stacks-block-height,
            voting-power: u1,
            active: true
        })
        (var-set total-members u1)
        (ok true)
    )
)

;; Add a new member to the cooperative
(define-public (add-member (member principal) (role uint))
    (let (
        (caller-info (unwrap! (map-get? members tx-sender) ERR-MEMBER-NOT-FOUND))
    )
        (asserts! (is-eq (get role caller-info) ROLE-ADMIN) ERR-UNAUTHORIZED)
        (asserts! (is-none (map-get? members member)) ERR-MEMBER-ALREADY-EXISTS)
        (asserts! (or (is-eq role ROLE-ADMIN) (is-eq role ROLE-MEMBER)) ERR-INVALID-VOTE-TYPE)
        
        (map-set members member {
            role: role,
            joined-at: stacks-block-height,
            voting-power: u1,
            active: true
        })
        (var-set total-members (+ (var-get total-members) u1))
        (ok member)
    )
)

;; Update member status (suspend/activate)
(define-public (update-member-status (member principal) (active bool))
    (let (
        (caller-info (unwrap! (map-get? members tx-sender) ERR-MEMBER-NOT-FOUND))
        (member-info (unwrap! (map-get? members member) ERR-MEMBER-NOT-FOUND))
    )
        (asserts! (is-eq (get role caller-info) ROLE-ADMIN) ERR-UNAUTHORIZED)
        
        (map-set members member (merge member-info {active: active}))
        (ok true)
    )
)

;; Update cooperative settings
(define-public (update-quorum-percentage (new-quorum uint))
    (let (
        (caller-info (unwrap! (map-get? members tx-sender) ERR-MEMBER-NOT-FOUND))
    )
        (asserts! (is-eq (get role caller-info) ROLE-ADMIN) ERR-UNAUTHORIZED)
        (asserts! (>= new-quorum MIN-QUORUM-PERCENTAGE) ERR-INSUFFICIENT-QUORUM)
        (asserts! (<= new-quorum u100) ERR-INSUFFICIENT-QUORUM)
        
        (var-set quorum-percentage new-quorum)
        (ok new-quorum)
    )
)

;; =============================================================================
;; PROPOSAL FUNCTIONS
;; =============================================================================

;; Create a new proposal
(define-public (create-proposal (title (string-ascii 100)) (description (string-ascii 500)) (voting-period uint))
    (let (
        (caller-info (unwrap! (map-get? members tx-sender) ERR-MEMBER-NOT-FOUND))
        (proposal-id (var-get next-proposal-id))
        (voting-end (+ stacks-block-height voting-period))
    )
        (asserts! (get active caller-info) ERR-MEMBER-SUSPENDED)
        (asserts! (>= voting-period MIN-VOTING-PERIOD) ERR-INVALID-VOTING-PERIOD)
        (asserts! (<= voting-period MAX-VOTING-PERIOD) ERR-INVALID-VOTING-PERIOD)
        
        (map-set proposals proposal-id {
            title: title,
            description: description,
            creator: tx-sender,
            created-at: stacks-block-height,
            voting-end: voting-end,
            status: STATUS-ACTIVE,
            approve-votes: u0,
            reject-votes: u0,
            abstain-votes: u0,
            total-eligible-voters: (get-active-member-count),
            finalized: false
        })
        
        (var-set next-proposal-id (+ proposal-id u1))
        (ok proposal-id)
    )
)

;; Cast a vote on a proposal
(define-public (cast-vote (proposal-id uint) (vote-type uint))
    (let (
        (caller-info (unwrap! (map-get? members tx-sender) ERR-MEMBER-NOT-FOUND))
        (proposal-info (unwrap! (map-get? proposals proposal-id) ERR-PROPOSAL-NOT-FOUND))
        (existing-vote (map-get? votes {proposal-id: proposal-id, voter: tx-sender}))
    )
        (asserts! (get active caller-info) ERR-MEMBER-SUSPENDED)
        (asserts! (is-none existing-vote) ERR-ALREADY-VOTED)
        (asserts! (is-eq (get status proposal-info) STATUS-ACTIVE) ERR-PROPOSAL-NOT-ACTIVE)
        (asserts! (<= stacks-block-height (get voting-end proposal-info)) ERR-PROPOSAL-EXPIRED)
        (asserts! (or 
            (is-eq vote-type VOTE-APPROVE)
            (is-eq vote-type VOTE-REJECT)
            (is-eq vote-type VOTE-ABSTAIN)
        ) ERR-INVALID-VOTE-TYPE)
        
        ;; Record the vote
        (map-set votes {proposal-id: proposal-id, voter: tx-sender} {
            vote-type: vote-type,
            voting-power: (get voting-power caller-info),
            voted-at: stacks-block-height
        })
        
        ;; Update proposal vote counts
        (let (
            (updated-proposal (if (is-eq vote-type VOTE-APPROVE)
                (merge proposal-info {approve-votes: (+ (get approve-votes proposal-info) (get voting-power caller-info))})
                (if (is-eq vote-type VOTE-REJECT)
                    (merge proposal-info {reject-votes: (+ (get reject-votes proposal-info) (get voting-power caller-info))})
                    (merge proposal-info {abstain-votes: (+ (get abstain-votes proposal-info) (get voting-power caller-info))})
                )
            ))
        )
            (map-set proposals proposal-id updated-proposal)
            (ok vote-type)
        )
    )
)

;; Finalize a proposal after voting period ends
(define-public (finalize-proposal (proposal-id uint))
    (let (
        (proposal-info (unwrap! (map-get? proposals proposal-id) ERR-PROPOSAL-NOT-FOUND))
    )
        (asserts! (not (get finalized proposal-info)) ERR-PROPOSAL-ALREADY-FINALIZED)
        (asserts! (> stacks-block-height (get voting-end proposal-info)) ERR-PROPOSAL-NOT-ACTIVE)
        
        (let (
            (total-votes (+ (+ (get approve-votes proposal-info) (get reject-votes proposal-info)) (get abstain-votes proposal-info)))
            (required-quorum (/ (* (get total-eligible-voters proposal-info) (var-get quorum-percentage)) u100))
            (approval-votes-needed (/ (* total-votes (var-get approval-threshold)) u100))
            (has-quorum (>= total-votes required-quorum))
            (is-approved (and has-quorum (>= (get approve-votes proposal-info) approval-votes-needed)))
            (final-status (if has-quorum
                (if is-approved STATUS-APPROVED STATUS-REJECTED)
                STATUS-EXPIRED
            ))
        )
            (map-set proposals proposal-id (merge proposal-info {
                status: final-status,
                finalized: true
            }))
            (ok final-status)
        )
    )
)

;; =============================================================================
;; READ-ONLY FUNCTIONS
;; =============================================================================

;; Get member information
(define-read-only (get-member (member principal))
    (map-get? members member)
)

;; Get proposal information
(define-read-only (get-proposal (proposal-id uint))
    (map-get? proposals proposal-id)
)

;; Get vote information
(define-read-only (get-vote (proposal-id uint) (voter principal))
    (map-get? votes {proposal-id: proposal-id, voter: voter})
)

;; Get proposal results summary
(define-read-only (get-proposal-results (proposal-id uint))
    (match (map-get? proposals proposal-id)
        proposal-info (ok {
            proposal-id: proposal-id,
            status: (get status proposal-info),
            approve-votes: (get approve-votes proposal-info),
            reject-votes: (get reject-votes proposal-info),
            abstain-votes: (get abstain-votes proposal-info),
            total-eligible-voters: (get total-eligible-voters proposal-info),
            voting-end: (get voting-end proposal-info),
            finalized: (get finalized proposal-info)
        })
        ERR-PROPOSAL-NOT-FOUND
    )
)

;; Check if proposal has reached quorum
(define-read-only (check-quorum (proposal-id uint))
    (match (map-get? proposals proposal-id)
        proposal-info (let (
            (total-votes (+ (+ (get approve-votes proposal-info) (get reject-votes proposal-info)) (get abstain-votes proposal-info)))
            (required-quorum (/ (* (get total-eligible-voters proposal-info) (var-get quorum-percentage)) u100))
        )
            (ok (>= total-votes required-quorum))
        )
        ERR-PROPOSAL-NOT-FOUND
    )
)

;; Get active member count
(define-read-only (get-active-member-count)
    (var-get total-members) ;; Simplified - in production would iterate through members
)

;; Get cooperative settings
(define-read-only (get-cooperative-settings)
    {
        name: (var-get cooperative-name),
        total-members: (var-get total-members),
        quorum-percentage: (var-get quorum-percentage),
        approval-threshold: (var-get approval-threshold),
        next-proposal-id: (var-get next-proposal-id)
    }
)

;; Check if address is a member
(define-read-only (is-member (address principal))
    (match (map-get? members address)
        member-info (get active member-info)
        false
    )
)

;; Check if address is an admin
(define-read-only (is-admin (address principal))
    (match (map-get? members address)
        member-info (and (is-eq (get role member-info) ROLE-ADMIN) (get active member-info))
        false
    )
)

;; Get list of recent proposals (last 10)
(define-read-only (get-recent-proposals)
    (let (
        (current-id (var-get next-proposal-id))
        (start-id (if (> current-id u10) (- current-id u10) u1))
    )
        (ok {
            current-proposal-id: current-id,
            start-id: start-id,
            total-proposals: (- current-id u1)
        })
    )
)

;; =============================================================================
;; UTILITY FUNCTIONS
;; =============================================================================

;; Check if proposal voting period is still active
(define-read-only (is-voting-active (proposal-id uint))
    (match (map-get? proposals proposal-id)
        proposal-info (and 
            (is-eq (get status proposal-info) STATUS-ACTIVE)
            (<= stacks-block-height (get voting-end proposal-info))
        )
        false
    )
)

;; Calculate time remaining for voting
(define-read-only (get-voting-time-remaining (proposal-id uint))
    (match (map-get? proposals proposal-id)
        proposal-info (if (<= stacks-block-height (get voting-end proposal-info))
            (ok (- (get voting-end proposal-info) stacks-block-height))
            (ok u0)
        )
        ERR-PROPOSAL-NOT-FOUND
    )
)

;; Emergency function to pause voting (admin only)
(define-public (emergency-pause-proposal (proposal-id uint))
    (let (
        (caller-info (unwrap! (map-get? members tx-sender) ERR-MEMBER-NOT-FOUND))
        (proposal-info (unwrap! (map-get? proposals proposal-id) ERR-PROPOSAL-NOT-FOUND))
    )
        (asserts! (is-eq (get role caller-info) ROLE-ADMIN) ERR-UNAUTHORIZED)
        (asserts! (is-eq (get status proposal-info) STATUS-ACTIVE) ERR-PROPOSAL-NOT-ACTIVE)
        
        (map-set proposals proposal-id (merge proposal-info {
            status: STATUS-EXPIRED,
            finalized: true
        }))
        (ok true)
    )
)

;; title: farm-vote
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

