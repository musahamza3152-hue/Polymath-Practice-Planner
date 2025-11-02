;; Spaced Curriculum Scheduler Contract
;; Manages adaptive scheduling for mixed-modality practice sessions

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u100))
(define-constant err-not-found (err u101))
(define-constant err-already-exists (err u102))
(define-constant err-invalid-params (err u103))
(define-constant err-unauthorized (err u104))

;; Minimum and maximum spacing intervals (in blocks)
(define-constant min-spacing u10)
(define-constant max-spacing u10000)
(define-constant initial-spacing u100)

;; Data Variables
(define-data-var schedule-counter uint u0)
(define-data-var session-counter uint u0)

;; Data Maps

;; Schedule entries: tracks personalized practice schedules
(define-map schedules
  { schedule-id: uint }
  {
    user: principal,
    skill-id: uint,
    skill-name: (string-ascii 50),
    next-session-block: uint,
    spacing-interval: uint,
    completed-sessions: uint,
    retention-score: uint,
    difficulty-level: uint,
    created-at: uint,
    active: bool
  }
)

;; User schedule index: maps users to their schedule IDs
(define-map user-schedules
  { user: principal, skill-id: uint }
  { schedule-id: uint }
)

;; Session records: logs completed practice sessions
(define-map session-records
  { session-id: uint }
  {
    schedule-id: uint,
    user: principal,
    completed-at: uint,
    performance-score: uint,
    duration: uint,
    notes: (string-ascii 200)
  }
)

;; Schedule session index: tracks sessions for each schedule
(define-map schedule-sessions
  { schedule-id: uint, session-index: uint }
  { session-id: uint }
)

;; User statistics
(define-map user-stats
  { user: principal }
  {
    total-schedules: uint,
    total-sessions: uint,
    average-retention: uint,
    streak-count: uint,
    last-session-block: uint
  }
)

;; Read-only functions

(define-read-only (get-schedule (schedule-id uint))
  (ok (map-get? schedules { schedule-id: schedule-id }))
)

(define-read-only (get-user-schedule (user principal) (skill-id uint))
  (match (map-get? user-schedules { user: user, skill-id: skill-id })
    schedule-info (ok (map-get? schedules { schedule-id: (get schedule-id schedule-info) }))
    (err err-not-found)
  )
)

(define-read-only (get-session (session-id uint))
  (ok (map-get? session-records { session-id: session-id }))
)

(define-read-only (get-user-stats (user principal))
  (ok (map-get? user-stats { user: user }))
)

(define-read-only (get-next-session-info (schedule-id uint))
  (match (map-get? schedules { schedule-id: schedule-id })
    schedule
    (ok {
      next-block: (get next-session-block schedule),
      spacing: (get spacing-interval schedule),
      skill: (get skill-name schedule),
      difficulty: (get difficulty-level schedule)
    })
    (err err-not-found)
  )
)

(define-read-only (calculate-retention-decay (schedule-id uint) (current-block uint))
  (match (map-get? schedules { schedule-id: schedule-id })
    schedule
    (let
      (
        (blocks-since-session (- current-block (get next-session-block schedule)))
        (spacing (get spacing-interval schedule))
        (base-retention (get retention-score schedule))
        (decay-factor (if (> blocks-since-session spacing) 
                         (/ (* blocks-since-session u100) spacing)
                         u0))
        (decayed-score (if (> base-retention decay-factor)
                          (- base-retention decay-factor)
                          u0))
      )
      (ok decayed-score)
    )
    (err err-not-found)
  )
)

;; Public functions

(define-public (create-schedule (skill-id uint) (skill-name (string-ascii 50)))
  (let
    (
      (new-schedule-id (+ (var-get schedule-counter) u1))
      (current-block stacks-block-height)
    )
    ;; Check if schedule already exists for this user and skill
    (asserts! (is-none (map-get? user-schedules { user: tx-sender, skill-id: skill-id })) err-already-exists)
    
    ;; Create new schedule
    (map-set schedules
      { schedule-id: new-schedule-id }
      {
        user: tx-sender,
        skill-id: skill-id,
        skill-name: skill-name,
        next-session-block: (+ current-block initial-spacing),
        spacing-interval: initial-spacing,
        completed-sessions: u0,
        retention-score: u100,
        difficulty-level: u1,
        created-at: current-block,
        active: true
      }
    )
    
    ;; Link user to schedule
    (map-set user-schedules
      { user: tx-sender, skill-id: skill-id }
      { schedule-id: new-schedule-id }
    )
    
    ;; Update user stats
    (match (map-get? user-stats { user: tx-sender })
      existing-stats
      (map-set user-stats
        { user: tx-sender }
        (merge existing-stats { total-schedules: (+ (get total-schedules existing-stats) u1) })
      )
      (map-set user-stats
        { user: tx-sender }
        {
          total-schedules: u1,
          total-sessions: u0,
          average-retention: u100,
          streak-count: u0,
          last-session-block: u0
        }
      )
    )
    
    (var-set schedule-counter new-schedule-id)
    (ok new-schedule-id)
  )
)

(define-public (record-session 
  (schedule-id uint) 
  (performance-score uint) 
  (duration uint) 
  (notes (string-ascii 200))
)
  (let
    (
      (schedule (unwrap! (map-get? schedules { schedule-id: schedule-id }) err-not-found))
      (new-session-id (+ (var-get session-counter) u1))
      (current-block stacks-block-height)
      (session-index (get completed-sessions schedule))
    )
    ;; Verify caller is schedule owner
    (asserts! (is-eq tx-sender (get user schedule)) err-unauthorized)
    (asserts! (get active schedule) err-invalid-params)
    (asserts! (<= performance-score u100) err-invalid-params)
    
    ;; Record session
    (map-set session-records
      { session-id: new-session-id }
      {
        schedule-id: schedule-id,
        user: tx-sender,
        completed-at: current-block,
        performance-score: performance-score,
        duration: duration,
        notes: notes
      }
    )
    
    ;; Link session to schedule
    (map-set schedule-sessions
      { schedule-id: schedule-id, session-index: session-index }
      { session-id: new-session-id }
    )
    
    ;; Update schedule with new spacing
    (let
      (
        (new-spacing (calculate-new-spacing 
                       (get spacing-interval schedule) 
                       performance-score
                       (get retention-score schedule)))
        (new-retention (calculate-new-retention performance-score (get retention-score schedule)))
      )
      (map-set schedules
        { schedule-id: schedule-id }
        (merge schedule {
          next-session-block: (+ current-block new-spacing),
          spacing-interval: new-spacing,
          completed-sessions: (+ session-index u1),
          retention-score: new-retention
        })
      )
    )
    
    ;; Update user stats
    (unwrap! (match (map-get? user-stats { user: tx-sender })
      stats
      (ok (map-set user-stats
        { user: tx-sender }
        (merge stats {
          total-sessions: (+ (get total-sessions stats) u1),
          last-session-block: current-block,
          streak-count: (if (< (- current-block (get last-session-block stats)) u1000)
                           (+ (get streak-count stats) u1)
                           u1)
        })
      ))
      err-not-found
    ) err-not-found)
    
    (var-set session-counter new-session-id)
    (ok new-session-id)
  )
)

(define-public (update-schedule-difficulty (schedule-id uint) (new-difficulty uint))
  (let
    (
      (schedule (unwrap! (map-get? schedules { schedule-id: schedule-id }) err-not-found))
    )
    (asserts! (is-eq tx-sender (get user schedule)) err-unauthorized)
    (asserts! (<= new-difficulty u10) err-invalid-params)
    
    (map-set schedules
      { schedule-id: schedule-id }
      (merge schedule { difficulty-level: new-difficulty })
    )
    (ok true)
  )
)

(define-public (deactivate-schedule (schedule-id uint))
  (let
    (
      (schedule (unwrap! (map-get? schedules { schedule-id: schedule-id }) err-not-found))
    )
    (asserts! (is-eq tx-sender (get user schedule)) err-unauthorized)
    
    (map-set schedules
      { schedule-id: schedule-id }
      (merge schedule { active: false })
    )
    (ok true)
  )
)

;; Private functions

(define-private (calculate-new-spacing 
  (current-spacing uint) 
  (performance uint) 
  (retention uint)
)
  (let
    (
      (performance-factor (/ (* performance u100) u100))
      (retention-factor (/ (* retention u100) u100))
      (combined-factor (/ (+ performance-factor retention-factor) u2))
      (adjustment (if (>= combined-factor u80)
                     (/ (* current-spacing u150) u100)  ;; Increase by 50%
                     (if (>= combined-factor u60)
                         current-spacing  ;; Keep same
                         (/ (* current-spacing u75) u100))))  ;; Decrease by 25%
      (bounded-spacing (if (< adjustment min-spacing)
                          min-spacing
                          (if (> adjustment max-spacing)
                              max-spacing
                              adjustment)))
    )
    bounded-spacing
  )
)

(define-private (calculate-new-retention (performance uint) (old-retention uint))
  (let
    (
      (weighted-new (/ (+ (* performance u3) (* old-retention u7)) u10))
    )
    (if (<= weighted-new u100) weighted-new u100)
  )
)


;; read only functions
;;

;; private functions
;;

