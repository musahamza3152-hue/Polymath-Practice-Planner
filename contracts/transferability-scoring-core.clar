;; Transferability Scoring Core Contract
;; Analyzes and scores the transferability potential of skills and drills

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u200))
(define-constant err-not-found (err u201))
(define-constant err-already-exists (err u202))
(define-constant err-invalid-params (err u203))
(define-constant err-unauthorized (err u204))

;; Transfer score thresholds
(define-constant high-transfer-threshold u75)
(define-constant medium-transfer-threshold u50)
(define-constant low-transfer-threshold u25)

;; Maximum values
(define-constant max-transfer-score u100)
(define-constant max-priority-score u1000)

;; Data Variables
(define-data-var skill-counter uint u0)
(define-data-var relationship-counter uint u0)
(define-data-var drill-counter uint u0)

;; Data Maps

;; Skills: registered skills in the system
(define-map skills
  { skill-id: uint }
  {
    name: (string-ascii 50),
    category: (string-ascii 30),
    creator: principal,
    total-transfers: uint,
    base-difficulty: uint,
    created-at: uint,
    active: bool
  }
)

;; Skill name index
(define-map skill-names
  { name: (string-ascii 50) }
  { skill-id: uint }
)

;; Transfer relationships: defines how skills relate to each other
(define-map transfer-relationships
  { relationship-id: uint }
  {
    source-skill: uint,
    target-skill: uint,
    transfer-coefficient: uint,
    validated: bool,
    validation-count: uint,
    created-by: principal,
    created-at: uint
  }
)

;; Skill pair index for relationships
(define-map skill-pair-relationships
  { source-skill: uint, target-skill: uint }
  { relationship-id: uint }
)

;; Drills: practice activities for skills
(define-map drills
  { drill-id: uint }
  {
    name: (string-ascii 100),
    primary-skill: uint,
    secondary-skills: (list 5 uint),
    transfer-score: uint,
    priority-score: uint,
    difficulty: uint,
    creator: principal,
    completion-count: uint,
    created-at: uint,
    active: bool
  }
)

;; Skill drill index: maps skills to their drills
(define-map skill-drills
  { skill-id: uint, drill-index: uint }
  { drill-id: uint }
)

;; Ability unlocks: tracks cascading skill acquisitions
(define-map ability-unlocks
  { user: principal, skill-id: uint }
  {
    unlocked: bool,
    unlocked-at: uint,
    unlocked-by-skills: (list 10 uint),
    proficiency-level: uint
  }
)

;; User skill progress
(define-map user-skill-progress
  { user: principal, skill-id: uint }
  {
    practice-count: uint,
    mastery-level: uint,
    last-practiced: uint
  }
)

;; Read-only functions

(define-read-only (get-skill (skill-id uint))
  (ok (map-get? skills { skill-id: skill-id }))
)

(define-read-only (get-skill-by-name (name (string-ascii 50)))
  (match (map-get? skill-names { name: name })
    skill-info (ok (map-get? skills { skill-id: (get skill-id skill-info) }))
    (err err-not-found)
  )
)

(define-read-only (get-relationship (relationship-id uint))
  (ok (map-get? transfer-relationships { relationship-id: relationship-id }))
)

(define-read-only (get-skill-relationship (source uint) (target uint))
  (match (map-get? skill-pair-relationships { source-skill: source, target-skill: target })
    rel-info (ok (map-get? transfer-relationships { relationship-id: (get relationship-id rel-info) }))
    (err err-not-found)
  )
)

(define-read-only (get-drill (drill-id uint))
  (ok (map-get? drills { drill-id: drill-id }))
)

(define-read-only (get-ability-unlock (user principal) (skill-id uint))
  (ok (map-get? ability-unlocks { user: user, skill-id: skill-id }))
)

(define-read-only (get-user-skill-progress (user principal) (skill-id uint))
  (ok (map-get? user-skill-progress { user: user, skill-id: skill-id }))
)

(define-read-only (calculate-transfer-score (source-skill uint) (target-skill uint))
  (match (map-get? skill-pair-relationships { source-skill: source-skill, target-skill: target-skill })
    rel-info
    (match (map-get? transfer-relationships { relationship-id: (get relationship-id rel-info) })
      relationship
      (let
        (
          (base-coefficient (get transfer-coefficient relationship))
          (validation-bonus (if (get validated relationship) u10 u0))
          (validation-weight (/ (* (get validation-count relationship) u5) u1))
          (total-score (+ base-coefficient validation-bonus validation-weight))
          (capped-score (if (> total-score max-transfer-score) max-transfer-score total-score))
        )
        (ok capped-score)
      )
      (err err-not-found)
    )
    (err err-not-found)
  )
)

(define-read-only (prioritize-drill (drill-id uint))
  (match (map-get? drills { drill-id: drill-id })
    drill
    (let
      (
        (primary-skill-id (get primary-skill drill))
        (transfer-score (get transfer-score drill))
        (secondary-count (len (get secondary-skills drill)))
        (difficulty (get difficulty drill))
        (completion-factor (/ (get completion-count drill) u10))
        (base-priority (* transfer-score (+ u1 secondary-count)))
        (difficulty-adjustment (/ (* base-priority (- u11 difficulty)) u10))
        (completion-adjustment (if (> completion-factor u50) u50 completion-factor))
        (final-priority (+ difficulty-adjustment completion-adjustment))
        (capped-priority (if (> final-priority max-priority-score) max-priority-score final-priority))
      )
      (ok capped-priority)
    )
    (err err-not-found)
  )
)

;; Public functions

(define-public (register-skill (name (string-ascii 50)) (category (string-ascii 30)) (difficulty uint))
  (let
    (
      (new-skill-id (+ (var-get skill-counter) u1))
      (current-block stacks-block-height)
    )
    (asserts! (is-none (map-get? skill-names { name: name })) err-already-exists)
    (asserts! (<= difficulty u10) err-invalid-params)
    
    (map-set skills
      { skill-id: new-skill-id }
      {
        name: name,
        category: category,
        creator: tx-sender,
        total-transfers: u0,
        base-difficulty: difficulty,
        created-at: current-block,
        active: true
      }
    )
    
    (map-set skill-names
      { name: name }
      { skill-id: new-skill-id }
    )
    
    (var-set skill-counter new-skill-id)
    (ok new-skill-id)
  )
)

(define-public (define-transfer-relationship 
  (source-skill uint) 
  (target-skill uint) 
  (coefficient uint)
)
  (let
    (
      (new-rel-id (+ (var-get relationship-counter) u1))
      (current-block stacks-block-height)
      (source (unwrap! (map-get? skills { skill-id: source-skill }) err-not-found))
      (target (unwrap! (map-get? skills { skill-id: target-skill }) err-not-found))
    )
    (asserts! (not (is-eq source-skill target-skill)) err-invalid-params)
    (asserts! (<= coefficient max-transfer-score) err-invalid-params)
    (asserts! (is-none (map-get? skill-pair-relationships 
                         { source-skill: source-skill, target-skill: target-skill })) 
              err-already-exists)
    
    (map-set transfer-relationships
      { relationship-id: new-rel-id }
      {
        source-skill: source-skill,
        target-skill: target-skill,
        transfer-coefficient: coefficient,
        validated: false,
        validation-count: u0,
        created-by: tx-sender,
        created-at: current-block
      }
    )
    
    (map-set skill-pair-relationships
      { source-skill: source-skill, target-skill: target-skill }
      { relationship-id: new-rel-id }
    )
    
    ;; Update source skill transfer count
    (map-set skills
      { skill-id: source-skill }
      (merge source { total-transfers: (+ (get total-transfers source) u1) })
    )
    
    (var-set relationship-counter new-rel-id)
    (ok new-rel-id)
  )
)

(define-public (validate-transfer-relationship (relationship-id uint))
  (let
    (
      (relationship (unwrap! (map-get? transfer-relationships { relationship-id: relationship-id }) 
                            err-not-found))
    )
    (map-set transfer-relationships
      { relationship-id: relationship-id }
      (merge relationship {
        validated: true,
        validation-count: (+ (get validation-count relationship) u1)
      })
    )
    (ok true)
  )
)

(define-public (create-drill 
  (name (string-ascii 100))
  (primary-skill uint)
  (secondary-skills (list 5 uint))
  (difficulty uint)
)
  (let
    (
      (new-drill-id (+ (var-get drill-counter) u1))
      (current-block stacks-block-height)
      (primary (unwrap! (map-get? skills { skill-id: primary-skill }) err-not-found))
      (initial-transfer-score (calculate-drill-transfer-score primary-skill secondary-skills))
    )
    (asserts! (<= difficulty u10) err-invalid-params)
    (asserts! (<= (len secondary-skills) u5) err-invalid-params)
    
    (map-set drills
      { drill-id: new-drill-id }
      {
        name: name,
        primary-skill: primary-skill,
        secondary-skills: secondary-skills,
        transfer-score: initial-transfer-score,
        priority-score: u0,
        difficulty: difficulty,
        creator: tx-sender,
        completion-count: u0,
        created-at: current-block,
        active: true
      }
    )
    
    (var-set drill-counter new-drill-id)
    (ok new-drill-id)
  )
)

(define-public (track-ability-unlock (skill-id uint) (unlocked-by (list 10 uint)))
  (let
    (
      (skill (unwrap! (map-get? skills { skill-id: skill-id }) err-not-found))
      (current-block stacks-block-height)
    )
    (map-set ability-unlocks
      { user: tx-sender, skill-id: skill-id }
      {
        unlocked: true,
        unlocked-at: current-block,
        unlocked-by-skills: unlocked-by,
        proficiency-level: u1
      }
    )
    (ok true)
  )
)

(define-public (update-skill-progress (skill-id uint) (mastery-level uint))
  (let
    (
      (skill (unwrap! (map-get? skills { skill-id: skill-id }) err-not-found))
      (current-block stacks-block-height)
    )
    (asserts! (<= mastery-level u100) err-invalid-params)
    
    (match (map-get? user-skill-progress { user: tx-sender, skill-id: skill-id })
      existing
      (map-set user-skill-progress
        { user: tx-sender, skill-id: skill-id }
        (merge existing {
          practice-count: (+ (get practice-count existing) u1),
          mastery-level: mastery-level,
          last-practiced: current-block
        })
      )
      (map-set user-skill-progress
        { user: tx-sender, skill-id: skill-id }
        {
          practice-count: u1,
          mastery-level: mastery-level,
          last-practiced: current-block
        }
      )
    )
    (ok true)
  )
)

(define-public (complete-drill (drill-id uint))
  (let
    (
      (drill (unwrap! (map-get? drills { drill-id: drill-id }) err-not-found))
    )
    (map-set drills
      { drill-id: drill-id }
      (merge drill { completion-count: (+ (get completion-count drill) u1) })
    )
    (ok true)
  )
)

;; Private functions

(define-private (calculate-drill-transfer-score 
  (primary-skill uint) 
  (secondary-skills (list 5 uint))
)
  (let
    (
      (secondary-count (len secondary-skills))
      (base-score u50)
      (bonus-per-secondary u10)
      (total-score (+ base-score (* secondary-count bonus-per-secondary)))
    )
    (if (<= total-score max-transfer-score) total-score max-transfer-score)
  )
)

;; title: transferability-scoring-core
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

