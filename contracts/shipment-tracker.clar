;; LogiChain - Shipment Tracker Contract
;; This contract manages shipment lifecycle, tracking status updates,
;; carrier verification, and milestone validation for the LogiChain ecosystem

;; Constants
(define-constant CONTRACT_OWNER tx-sender)
(define-constant ERR_UNAUTHORIZED (err u100))
(define-constant ERR_NOT_FOUND (err u101))
(define-constant ERR_ALREADY_EXISTS (err u102))
(define-constant ERR_INVALID_INPUT (err u103))
(define-constant ERR_SHIPMENT_COMPLETED (err u104))
(define-constant ERR_INVALID_STATUS (err u105))
(define-constant ERR_NOT_CARRIER (err u106))
(define-constant ERR_ALREADY_ASSIGNED (err u107))
(define-constant ERR_DELIVERY_OVERDUE (err u108))

;; Shipment statuses
(define-constant STATUS_CREATED "created")
(define-constant STATUS_ASSIGNED "assigned")
(define-constant STATUS_PICKED_UP "picked-up")
(define-constant STATUS_IN_TRANSIT "in-transit")
(define-constant STATUS_OUT_FOR_DELIVERY "out-for-delivery")
(define-constant STATUS_DELIVERED "delivered")
(define-constant STATUS_EXCEPTION "exception")
(define-constant STATUS_CANCELLED "cancelled")

;; Milestone types
(define-constant MILESTONE_PICKUP "pickup")
(define-constant MILESTONE_DEPARTURE "departure")
(define-constant MILESTONE_ARRIVAL "arrival")
(define-constant MILESTONE_DELIVERY "delivery")
(define-constant MILESTONE_EXCEPTION "exception")

;; Maximum delivery time (30 days in blocks)
(define-constant MAX_DELIVERY_TIME u43200)

;; Minimum staking requirement for carriers
(define-constant CARRIER_STAKE_REQUIREMENT u1000)

;; Data Variables
(define-data-var next-shipment-id uint u1)
(define-data-var next-milestone-id uint u1)
(define-data-var next-carrier-id uint u1)
(define-data-var total-shipments uint u0)
(define-data-var completed-shipments uint u0)
(define-data-var active-carriers uint u0)
(define-data-var contract-admin principal CONTRACT_OWNER)

;; Data Maps

;; Shipment records - maps shipment ID to shipment details
(define-map shipments
  uint
  {
    id: uint,
    shipper: principal,
    carrier: (optional principal),
    recipient: principal,
    origin: (string-ascii 100),
    destination: (string-ascii 100),
    contents: (string-ascii 200),
    value: uint,
    weight: uint,
    dimensions: (string-ascii 50),
    special-requirements: (string-ascii 100),
    created-at: uint,
    pickup-date: (optional uint),
    expected-delivery: uint,
    actual-delivery: (optional uint),
    status: (string-ascii 20),
    current-location: (string-ascii 100),
    milestones: (list 10 uint),
    total-rewards: uint,
    customer-rating: (optional uint),
    insurance-value: uint,
    priority-level: uint
  }
)

;; Carrier profiles - maps principal to carrier information
(define-map carriers
  principal
  {
    id: uint,
    name: (string-ascii 100),
    license-number: (string-ascii 50),
    vehicle-type: (string-ascii 30),
    capacity-kg: uint,
    service-areas: (list 10 (string-ascii 50)),
    staked-amount: uint,
    total-deliveries: uint,
    successful-deliveries: uint,
    failed-deliveries: uint,
    average-rating: uint,
    on-time-percentage: uint,
    active-since: uint,
    verification-level: uint,
    is-active: bool,
    current-shipments: (list 20 uint)
  }
)

;; Milestone events - maps milestone ID to event details
(define-map milestones
  uint
  {
    id: uint,
    shipment-id: uint,
    milestone-type: (string-ascii 30),
    location: (string-ascii 100),
    timestamp: uint,
    reporter: principal,
    verifier: (optional principal),
    photo-hash: (optional (string-ascii 64)),
    temperature: (optional int),
    humidity: (optional uint),
    notes: (string-ascii 200),
    verified: bool,
    verification-date: (optional uint)
  }
)

;; Exception reports - maps shipment ID to exception details
(define-map exceptions
  uint
  {
    shipment-id: uint,
    exception-type: (string-ascii 50),
    description: (string-ascii 300),
    reported-by: principal,
    reported-at: uint,
    severity-level: uint,
    resolution-status: (string-ascii 30),
    estimated-delay: (optional uint),
    resolution-notes: (string-ascii 200)
  }
)

;; Shipper profiles - maps principal to shipper information  
(define-map shippers
  principal
  {
    name: (string-ascii 100),
    company: (string-ascii 100),
    contact-info: (string-ascii 150),
    verification-level: uint,
    total-shipments: uint,
    registered-at: uint,
    preferred-carriers: (list 10 principal)
  }
)

;; Route tracking - maps origin-destination to shipment stats
(define-map route-stats
  { origin: (string-ascii 100), destination: (string-ascii 100) }
  {
    total-shipments: uint,
    average-delivery-time: uint,
    success-rate: uint,
    most-reliable-carrier: (optional principal)
  }
)

;; Helper Functions

;; Get current block height as timestamp
(define-private (get-current-time)
  stacks-block-height
)

;; Validate shipment status transition
(define-private (valid-status-transition (current-status (string-ascii 20)) (new-status (string-ascii 20)))
  (or
    ;; From created
    (and (is-eq current-status STATUS_CREATED) 
         (or (is-eq new-status STATUS_ASSIGNED) (is-eq new-status STATUS_CANCELLED)))
    ;; From assigned
    (and (is-eq current-status STATUS_ASSIGNED) 
         (or (is-eq new-status STATUS_PICKED_UP) (is-eq new-status STATUS_EXCEPTION)))
    ;; From picked up
    (and (is-eq current-status STATUS_PICKED_UP) 
         (or (is-eq new-status STATUS_IN_TRANSIT) (is-eq new-status STATUS_EXCEPTION)))
    ;; From in-transit
    (and (is-eq current-status STATUS_IN_TRANSIT) 
         (or (is-eq new-status STATUS_OUT_FOR_DELIVERY) (is-eq new-status STATUS_EXCEPTION)))
    ;; From out-for-delivery
    (and (is-eq current-status STATUS_OUT_FOR_DELIVERY) 
         (or (is-eq new-status STATUS_DELIVERED) (is-eq new-status STATUS_EXCEPTION)))
    ;; Exception can transition to any previous status for recovery
    (is-eq current-status STATUS_EXCEPTION)
  )
)

;; Calculate delivery score based on performance
(define-private (calculate-delivery-score (shipment-id uint))
  (match (map-get? shipments shipment-id)
    shipment-info (let (
      (on-time (if (is-some (get actual-delivery shipment-info))
        (<= (unwrap-panic (get actual-delivery shipment-info)) (get expected-delivery shipment-info))
        false
      ))
      (base-score u100)
      (time-penalty (if on-time u0 u20))
      (rating-bonus (if (is-some (get customer-rating shipment-info))
        (* (unwrap-panic (get customer-rating shipment-info)) u2)
        u0
      ))
    )
      (+ (- base-score time-penalty) rating-bonus)
    )
    u0
  )
)

;; Check if delivery is overdue
(define-private (is-delivery-overdue (expected-delivery uint))
  (> (get-current-time) (+ expected-delivery u1440)) ;; 1 day grace period
)

;; Update route statistics
(define-private (update-route-stats (origin (string-ascii 100)) (destination (string-ascii 100)) (delivery-time uint))
  (let (
    (route { origin: origin, destination: destination })
    (current-stats (default-to 
      { total-shipments: u0, average-delivery-time: u0, success-rate: u100, most-reliable-carrier: none }
      (map-get? route-stats route)
    ))
    (new-total (+ (get total-shipments current-stats) u1))
    (new-avg (/ (+ (* (get average-delivery-time current-stats) (get total-shipments current-stats)) delivery-time) new-total))
  )
    (map-set route-stats route (merge current-stats {
      total-shipments: new-total,
      average-delivery-time: new-avg
    }))
  )
)

;; Public Functions

;; Register shipper profile
(define-public (register-shipper 
  (name (string-ascii 100))
  (company (string-ascii 100))
  (contact-info (string-ascii 150))
)
  (let (
    (current-time (get-current-time))
  )
    ;; Check if shipper already exists
    (asserts! (is-none (map-get? shippers tx-sender)) ERR_ALREADY_EXISTS)
    
    ;; Validate input parameters
    (asserts! (and 
      (> (len name) u0)
      (> (len company) u0)
      (> (len contact-info) u0)
    ) ERR_INVALID_INPUT)
    
    ;; Register shipper
    (map-set shippers tx-sender {
      name: name,
      company: company,
      contact-info: contact-info,
      verification-level: u1,
      total-shipments: u0,
      registered-at: current-time,
      preferred-carriers: (list)
    })
    
    (ok true)
  )
)

;; Register carrier profile
(define-public (register-carrier 
  (name (string-ascii 100))
  (license-number (string-ascii 50))
  (vehicle-type (string-ascii 30))
  (capacity-kg uint)
  (service-areas (list 10 (string-ascii 50)))
  (stake-amount uint)
)
  (let (
    (carrier-id (var-get next-carrier-id))
    (current-time (get-current-time))
  )
    ;; Check if carrier already exists
    (asserts! (is-none (map-get? carriers tx-sender)) ERR_ALREADY_EXISTS)
    
    ;; Check minimum staking requirement
    (asserts! (>= stake-amount CARRIER_STAKE_REQUIREMENT) ERR_UNAUTHORIZED)
    
    ;; Validate input parameters
    (asserts! (and 
      (> (len name) u0)
      (> (len license-number) u0)
      (> capacity-kg u0)
    ) ERR_INVALID_INPUT)
    
    ;; Register carrier
    (map-set carriers tx-sender {
      id: carrier-id,
      name: name,
      license-number: license-number,
      vehicle-type: vehicle-type,
      capacity-kg: capacity-kg,
      service-areas: service-areas,
      staked-amount: stake-amount,
      total-deliveries: u0,
      successful-deliveries: u0,
      failed-deliveries: u0,
      average-rating: u0,
      on-time-percentage: u100,
      active-since: current-time,
      verification-level: u1,
      is-active: true,
      current-shipments: (list)
    })
    
    ;; Update counters
    (var-set next-carrier-id (+ carrier-id u1))
    (var-set active-carriers (+ (var-get active-carriers) u1))
    
    (ok carrier-id)
  )
)

;; Create new shipment
(define-public (create-shipment 
  (recipient principal)
  (origin (string-ascii 100))
  (destination (string-ascii 100))
  (contents (string-ascii 200))
  (value uint)
  (weight uint)
  (dimensions (string-ascii 50))
  (special-requirements (string-ascii 100))
  (expected-delivery uint)
  (insurance-value uint)
  (priority-level uint)
)
  (let (
    (shipment-id (var-get next-shipment-id))
    (current-time (get-current-time))
    (shipper-info (unwrap! (map-get? shippers tx-sender) ERR_UNAUTHORIZED))
  )
    ;; Validate input parameters
    (asserts! (and 
      (> (len origin) u0)
      (> (len destination) u0)
      (> (len contents) u0)
      (> value u0)
      (> weight u0)
      (> expected-delivery current-time)
      (<= priority-level u5)
    ) ERR_INVALID_INPUT)
    
    ;; Create shipment record
    (map-set shipments shipment-id {
      id: shipment-id,
      shipper: tx-sender,
      carrier: none,
      recipient: recipient,
      origin: origin,
      destination: destination,
      contents: contents,
      value: value,
      weight: weight,
      dimensions: dimensions,
      special-requirements: special-requirements,
      created-at: current-time,
      pickup-date: none,
      expected-delivery: expected-delivery,
      actual-delivery: none,
      status: STATUS_CREATED,
      current-location: origin,
      milestones: (list),
      total-rewards: u0,
      customer-rating: none,
      insurance-value: insurance-value,
      priority-level: priority-level
    })
    
    ;; Update shipper statistics
    (map-set shippers tx-sender (merge shipper-info {
      total-shipments: (+ (get total-shipments shipper-info) u1)
    }))
    
    ;; Update global counters
    (var-set next-shipment-id (+ shipment-id u1))
    (var-set total-shipments (+ (var-get total-shipments) u1))
    
    (ok shipment-id)
  )
)

;; Assign carrier to shipment
(define-public (assign-carrier (shipment-id uint) (carrier principal))
  (let (
    (shipment-info (unwrap! (map-get? shipments shipment-id) ERR_NOT_FOUND))
    (carrier-info (unwrap! (map-get? carriers carrier) ERR_NOT_FOUND))
  )
    ;; Check if caller is the shipper or admin
    (asserts! (or 
      (is-eq tx-sender (get shipper shipment-info))
      (is-eq tx-sender (var-get contract-admin))
    ) ERR_UNAUTHORIZED)
    
    ;; Check if shipment is not already assigned
    (asserts! (is-eq (get status shipment-info) STATUS_CREATED) ERR_ALREADY_ASSIGNED)
    
    ;; Check if carrier is active and verified
    (asserts! (get is-active carrier-info) ERR_NOT_CARRIER)
    
    ;; Update shipment with carrier assignment
    (map-set shipments shipment-id (merge shipment-info {
      carrier: (some carrier),
      status: STATUS_ASSIGNED
    }))
    
    ;; Update carrier's active shipments
    (let (
      (current-shipments (get current-shipments carrier-info))
      (updated-shipments (unwrap! (as-max-len? (append current-shipments shipment-id) u20) ERR_INVALID_INPUT))
    )
      (map-set carriers carrier (merge carrier-info {
        current-shipments: updated-shipments
      }))
    )
    
    (ok true)
  )
)

;; Update shipment status
(define-public (update-shipment-status 
  (shipment-id uint)
  (new-status (string-ascii 20))
  (location (string-ascii 100))
  (notes (string-ascii 200))
)
  (let (
    (shipment-info (unwrap! (map-get? shipments shipment-id) ERR_NOT_FOUND))
    (current-time (get-current-time))
  )
    ;; Check if caller is the assigned carrier or admin
    (asserts! (or 
      (is-eq (some tx-sender) (get carrier shipment-info))
      (is-eq tx-sender (var-get contract-admin))
    ) ERR_UNAUTHORIZED)
    
    ;; Validate status transition
    (asserts! (valid-status-transition (get status shipment-info) new-status) ERR_INVALID_STATUS)
    
    ;; Update shipment status and location
    (map-set shipments shipment-id (merge shipment-info {
      status: new-status,
      current-location: location,
      pickup-date: (if (is-eq new-status STATUS_PICKED_UP) (some current-time) (get pickup-date shipment-info)),
      actual-delivery: (if (is-eq new-status STATUS_DELIVERED) (some current-time) (get actual-delivery shipment-info))
    }))
    
    ;; Create milestone record
    (let (
      (milestone-id (var-get next-milestone-id))
    )
      (map-set milestones milestone-id {
        id: milestone-id,
        shipment-id: shipment-id,
        milestone-type: new-status,
        location: location,
        timestamp: current-time,
        reporter: tx-sender,
        verifier: none,
        photo-hash: none,
        temperature: none,
        humidity: none,
        notes: notes,
        verified: false,
        verification-date: none
      })
      
      ;; Update shipment milestones list
      (let (
        (current-milestones (get milestones shipment-info))
        (updated-milestones (unwrap! (as-max-len? (append current-milestones milestone-id) u10) ERR_INVALID_INPUT))
      )
        (map-set shipments shipment-id (merge shipment-info {
          milestones: updated-milestones
        }))
      )
      
      (var-set next-milestone-id (+ milestone-id u1))
    )
    
    ;; Update completion statistics if delivered
    (if (is-eq new-status STATUS_DELIVERED)
      (begin
        (var-set completed-shipments (+ (var-get completed-shipments) u1))
        ;; Update carrier success statistics
        (if (is-some (get carrier shipment-info))
          (let (
            (carrier (unwrap-panic (get carrier shipment-info)))
            (carrier-info (unwrap! (map-get? carriers carrier) ERR_NOT_FOUND))
          )
            (map-set carriers carrier (merge carrier-info {
              total-deliveries: (+ (get total-deliveries carrier-info) u1),
              successful-deliveries: (+ (get successful-deliveries carrier-info) u1)
            }))
          )
          true
        )
        ;; Update route statistics
        (let (
          (delivery-time (- current-time (get created-at shipment-info)))
        )
          (update-route-stats (get origin shipment-info) (get destination shipment-info) delivery-time)
        )
      )
      true
    )
    
    (ok true)
  )
)

;; Report exception or issue
(define-public (report-exception 
  (shipment-id uint)
  (exception-type (string-ascii 50))
  (description (string-ascii 300))
  (severity-level uint)
  (estimated-delay (optional uint))
)
  (let (
    (shipment-info (unwrap! (map-get? shipments shipment-id) ERR_NOT_FOUND))
    (current-time (get-current-time))
  )
    ;; Check if caller is involved in the shipment
    (asserts! (or 
      (is-eq tx-sender (get shipper shipment-info))
      (is-eq (some tx-sender) (get carrier shipment-info))
      (is-eq tx-sender (get recipient shipment-info))
    ) ERR_UNAUTHORIZED)
    
    ;; Create exception report
    (map-set exceptions shipment-id {
      shipment-id: shipment-id,
      exception-type: exception-type,
      description: description,
      reported-by: tx-sender,
      reported-at: current-time,
      severity-level: severity-level,
      resolution-status: "open",
      estimated-delay: estimated-delay,
      resolution-notes: ""
    })
    
    ;; Update shipment status to exception
    (map-set shipments shipment-id (merge shipment-info {
      status: STATUS_EXCEPTION
    }))
    
    (ok true)
  )
)

;; Confirm delivery and rate service
(define-public (confirm-delivery-and-rate 
  (shipment-id uint)
  (rating uint)
  (feedback (string-ascii 200))
)
  (let (
    (shipment-info (unwrap! (map-get? shipments shipment-id) ERR_NOT_FOUND))
  )
    ;; Check if caller is the recipient
    (asserts! (is-eq tx-sender (get recipient shipment-info)) ERR_UNAUTHORIZED)
    
    ;; Check if shipment is delivered
    (asserts! (is-eq (get status shipment-info) STATUS_DELIVERED) ERR_INVALID_STATUS)
    
    ;; Validate rating
    (asserts! (and (>= rating u1) (<= rating u5)) ERR_INVALID_INPUT)
    
    ;; Update shipment with rating
    (map-set shipments shipment-id (merge shipment-info {
      customer-rating: (some rating)
    }))
    
    ;; Update carrier rating if assigned
    (if (is-some (get carrier shipment-info))
      (let (
        (carrier (unwrap-panic (get carrier shipment-info)))
        (carrier-info (unwrap! (map-get? carriers carrier) ERR_NOT_FOUND))
        (total-deliveries (get total-deliveries carrier-info))
        (current-avg (get average-rating carrier-info))
        (new-avg (if (> total-deliveries u0)
          (/ (+ (* current-avg total-deliveries) rating) (+ total-deliveries u1))
          rating
        ))
      )
        (map-set carriers carrier (merge carrier-info {
          average-rating: new-avg
        }))
      )
      true
    )
    
    (ok true)
  )
)

;; Read-Only Functions

;; Get complete shipment details
(define-read-only (get-shipment-details (shipment-id uint))
  (map-get? shipments shipment-id)
)

;; Get carrier profile and performance
(define-read-only (get-carrier-profile (carrier principal))
  (map-get? carriers carrier)
)

;; Get shipper profile
(define-read-only (get-shipper-profile (shipper principal))
  (map-get? shippers shipper)
)

;; Get milestone details
(define-read-only (get-milestone-details (milestone-id uint))
  (map-get? milestones milestone-id)
)

;; Get exception report
(define-read-only (get-exception-report (shipment-id uint))
  (map-get? exceptions shipment-id)
)

;; Get route statistics
(define-read-only (get-route-stats (origin (string-ascii 100)) (destination (string-ascii 100)))
  (map-get? route-stats { origin: origin, destination: destination })
)

;; Calculate delivery performance score
(define-read-only (get-delivery-score (shipment-id uint))
  (calculate-delivery-score shipment-id)
)

;; Get system statistics
(define-read-only (get-system-stats)
  {
    total-shipments: (var-get total-shipments),
    completed-shipments: (var-get completed-shipments),
    active-carriers: (var-get active-carriers),
    completion-rate: (if (> (var-get total-shipments) u0)
      (/ (* (var-get completed-shipments) u100) (var-get total-shipments))
      u0
    )
  }
)

;; Check if user is registered carrier
(define-read-only (is-registered-carrier (user principal))
  (is-some (map-get? carriers user))
)

;; Check if user is registered shipper
(define-read-only (is-registered-shipper (user principal))
  (is-some (map-get? shippers user))
)

;; Get carrier performance metrics
(define-read-only (get-carrier-performance (carrier principal))
  (match (map-get? carriers carrier)
    carrier-info (ok {
      total-deliveries: (get total-deliveries carrier-info),
      successful-deliveries: (get successful-deliveries carrier-info),
      success-rate: (if (> (get total-deliveries carrier-info) u0)
        (/ (* (get successful-deliveries carrier-info) u100) (get total-deliveries carrier-info))
        u0
      ),
      average-rating: (get average-rating carrier-info),
      on-time-percentage: (get on-time-percentage carrier-info)
    })
    (err ERR_NOT_FOUND)
  )
)

;; title: shipment-tracker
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

