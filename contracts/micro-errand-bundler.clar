;; title: micro-errand-bundler
;; version: 1.0.0
;; summary: Groups 'takes 2 minutes' chores into a 2-hour odyssey
;; description: This contract bundles micro-tasks together and manages their execution

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u100))
(define-constant err-task-not-found (err u101))
(define-constant err-invalid-task (err u102))
(define-constant err-already-completed (err u103))
(define-constant err-bundle-full (err u104))
(define-constant err-insufficient-balance (err u105))
(define-constant err-invalid-priority (err u106))
(define-constant err-invalid-category (err u107))
(define-constant max-bundle-size u10)
(define-constant min-priority u1)
(define-constant max-priority u10)
(define-constant base-reward u100)

;; Data Variables
(define-data-var task-id-nonce uint u0)
(define-data-var bundle-id-nonce uint u0)
(define-data-var total-tasks-completed uint u0)
(define-data-var total-bundles-created uint u0)

;; Task Categories
(define-constant category-errands u1)
(define-constant category-admin u2)
(define-constant category-communication u3)
(define-constant category-household u4)
(define-constant category-personal u5)

;; Data Maps
(define-map tasks
  { task-id: uint }
  {
    creator: principal,
    title: (string-ascii 100),
    description: (string-ascii 500),
    priority: uint,
    category: uint,
    estimated-time: uint,
    completed: bool,
    bundle-id: (optional uint),
    created-at: uint,
    completed-at: (optional uint)
  }
)

(define-map bundles
  { bundle-id: uint }
  {
    creator: principal,
    task-count: uint,
    total-time: uint,
    category: uint,
    completed: bool,
    created-at: uint,
    completed-at: (optional uint)
  }
)

(define-map bundle-tasks
  { bundle-id: uint, task-index: uint }
  { task-id: uint }
)

(define-map user-stats
  { user: principal }
  {
    tasks-created: uint,
    tasks-completed: uint,
    bundles-created: uint,
    total-rewards: uint
  }
)

(define-map user-balances
  { user: principal }
  { balance: uint }
)

;; Private Functions
(define-private (is-valid-category (category uint))
  (and (>= category category-errands) (<= category category-personal))
)

(define-private (is-valid-priority (priority uint))
  (and (>= priority min-priority) (<= priority max-priority))
)

(define-private (calculate-reward (priority uint) (estimated-time uint))
  (+ base-reward (* priority estimated-time))
)

(define-private (update-user-stats (user principal) (stat-type (string-ascii 20)))
  (let
    (
      (stats (default-to
        { tasks-created: u0, tasks-completed: u0, bundles-created: u0, total-rewards: u0 }
        (map-get? user-stats { user: user })
      ))
    )
    (if (is-eq stat-type "task-created")
      (map-set user-stats { user: user }
        (merge stats { tasks-created: (+ (get tasks-created stats) u1) })
      )
      (if (is-eq stat-type "task-completed")
        (map-set user-stats { user: user }
          (merge stats { tasks-completed: (+ (get tasks-completed stats) u1) })
        )
        (if (is-eq stat-type "bundle-created")
          (map-set user-stats { user: user }
            (merge stats { bundles-created: (+ (get bundles-created stats) u1) })
          )
          false
        )
      )
    )
  )
)

(define-private (add-reward (user principal) (amount uint))
  (let
    (
      (current-balance (default-to { balance: u0 } (map-get? user-balances { user: user })))
      (current-stats (default-to
        { tasks-created: u0, tasks-completed: u0, bundles-created: u0, total-rewards: u0 }
        (map-get? user-stats { user: user })
      ))
    )
    (begin
      (map-set user-balances { user: user }
        { balance: (+ (get balance current-balance) amount) }
      )
      (map-set user-stats { user: user }
        (merge current-stats { total-rewards: (+ (get total-rewards current-stats) amount) })
      )
      (ok true)
    )
  )
)

;; Public Functions
(define-public (add-task (title (string-ascii 100)) (description (string-ascii 500)) (priority uint) (category uint) (estimated-time uint))
  (let
    (
      (new-task-id (+ (var-get task-id-nonce) u1))
    )
    (asserts! (is-valid-priority priority) err-invalid-priority)
    (asserts! (is-valid-category category) err-invalid-category)
    (asserts! (> estimated-time u0) err-invalid-task)
    (map-set tasks { task-id: new-task-id }
      {
        creator: tx-sender,
        title: title,
        description: description,
        priority: priority,
        category: category,
        estimated-time: estimated-time,
        completed: false,
        bundle-id: none,
        created-at: stacks-block-height,
        completed-at: none
      }
    )
    (var-set task-id-nonce new-task-id)
    (update-user-stats tx-sender "task-created")
    (ok new-task-id)
  )
)

(define-public (create-bundle (category uint) (task-ids (list 10 uint)))
  (let
    (
      (new-bundle-id (+ (var-get bundle-id-nonce) u1))
      (task-count (len task-ids))
    )
    (asserts! (is-valid-category category) err-invalid-category)
    (asserts! (and (> task-count u0) (<= task-count max-bundle-size)) err-invalid-task)
    (map-set bundles { bundle-id: new-bundle-id }
      {
        creator: tx-sender,
        task-count: task-count,
        total-time: u0,
        category: category,
        completed: false,
        created-at: stacks-block-height,
        completed-at: none
      }
    )
    (var-set bundle-id-nonce new-bundle-id)
    (var-set total-bundles-created (+ (var-get total-bundles-created) u1))
    (update-user-stats tx-sender "bundle-created")
    (ok new-bundle-id)
  )
)

(define-public (complete-task (task-id uint))
  (let
    (
      (task (unwrap! (map-get? tasks { task-id: task-id }) err-task-not-found))
    )
    (asserts! (is-eq (get creator task) tx-sender) err-owner-only)
    (asserts! (not (get completed task)) err-already-completed)
    (map-set tasks { task-id: task-id }
      (merge task { completed: true, completed-at: (some stacks-block-height) })
    )
    (var-set total-tasks-completed (+ (var-get total-tasks-completed) u1))
    (update-user-stats tx-sender "task-completed")
    (let
      (
        (reward (calculate-reward (get priority task) (get estimated-time task)))
      )
      (add-reward tx-sender reward)
    )
  )
)

(define-public (complete-bundle (bundle-id uint))
  (let
    (
      (bundle (unwrap! (map-get? bundles { bundle-id: bundle-id }) err-task-not-found))
    )
    (asserts! (is-eq (get creator bundle) tx-sender) err-owner-only)
    (asserts! (not (get completed bundle)) err-already-completed)
    (map-set bundles { bundle-id: bundle-id }
      (merge bundle { completed: true, completed-at: (some stacks-block-height) })
    )
    (let
      (
        (bonus-reward (* base-reward (get task-count bundle)))
      )
      (add-reward tx-sender bonus-reward)
    )
  )
)

(define-public (withdraw-rewards (amount uint))
  (let
    (
      (current-balance (default-to { balance: u0 } (map-get? user-balances { user: tx-sender })))
    )
    (asserts! (>= (get balance current-balance) amount) err-insufficient-balance)
    (map-set user-balances { user: tx-sender }
      { balance: (- (get balance current-balance) amount) }
    )
    (ok amount)
  )
)

;; Read-Only Functions
(define-read-only (get-task (task-id uint))
  (map-get? tasks { task-id: task-id })
)

(define-read-only (get-bundle (bundle-id uint))
  (map-get? bundles { bundle-id: bundle-id })
)

(define-read-only (get-user-stats (user principal))
  (default-to
    { tasks-created: u0, tasks-completed: u0, bundles-created: u0, total-rewards: u0 }
    (map-get? user-stats { user: user })
  )
)

(define-read-only (get-user-balance (user principal))
  (default-to { balance: u0 } (map-get? user-balances { user: user }))
)

(define-read-only (get-total-tasks-completed)
  (ok (var-get total-tasks-completed))
)

(define-read-only (get-total-bundles-created)
  (ok (var-get total-bundles-created))
)

(define-read-only (get-current-task-id)
  (ok (var-get task-id-nonce))
)

(define-read-only (get-current-bundle-id)
  (ok (var-get bundle-id-nonce))
)

