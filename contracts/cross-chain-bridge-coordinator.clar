
;; Cross-Chain Bridge Coordinator Contract
;; Coordinate cross-chain asset transfers and communication, manage blockchain interoperability protocols,
;; verify transaction authenticity, ensure security standards, and enable seamless multi-chain interactions

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u100))
(define-constant err-not-found (err u101))
(define-constant err-unauthorized (err u102))
(define-constant err-invalid-input (err u103))
(define-constant err-already-exists (err u104))
(define-constant err-insufficient-balance (err u105))
(define-constant err-bridge-paused (err u106))
(define-constant err-invalid-proof (err u107))
(define-constant err-transfer-failed (err u108))
(define-constant err-unsupported-chain (err u109))

;; Data Variables
(define-data-var next-bridge-id uint u1)
(define-data-var next-transfer-id uint u1)
(define-data-var next-validator-id uint u1)
(define-data-var bridge-fee-rate uint u25) ;; 0.25%
(define-data-var emergency-pause bool false)

;; Data Maps
(define-map SupportedChains
    { chain-key: uint }
    {
        chain-name: (string-ascii 64),
        chain-type: (string-ascii 32), ;; "evm", "cosmos", "substrate", "bitcoin"
        bridge-address: (string-ascii 128),
        native-token: (string-ascii 16),
        block-time: uint, ;; seconds
        finality-blocks: uint,
        min-confirmations: uint,
        max-transfer-amount: uint,
        daily-transfer-limit: uint,
        is-active: bool,
        total-locked: uint,
        total-transferred: uint,
        added-at: uint
    }
)

(define-map AssetMappings
    { source-chain: uint, source-token: (string-ascii 64) }
    {
        target-chain: uint,
        target-token: (string-ascii 64),
        decimals-adjustment: int, ;; can be negative for decimal reduction
        conversion-rate: uint, ;; multiplier for rate conversion
        min-transfer: uint,
        max-transfer: uint,
        transfer-fee: uint,
        is-enabled: bool
    }
)

(define-map CrossChainTransfers
    { transfer-id: uint }
    {
        sender: principal,
        source-chain: uint,
        target-chain: uint,
        source-token: (string-ascii 64),
        target-token: (string-ascii 64),
        amount: uint,
        recipient-address: (string-ascii 128),
        bridge-fee: uint,
        status: (string-ascii 32), ;; "pending", "confirmed", "completed", "failed", "refunded"
        source-tx-hash: (optional (string-ascii 128)),
        target-tx-hash: (optional (string-ascii 128)),
        confirmations: uint,
        required-confirmations: uint,
        expiry-block: uint,
        created-at: uint,
        completed-at: (optional uint)
    }
)

(define-map BridgeValidators
    { validator-id: uint }
    {
        validator-address: principal,
        supported-chains: (list 10 uint),
        stake-amount: uint,
        reputation-score: uint, ;; 1-100
        total-validations: uint,
        successful-validations: uint,
        last-activity: uint,
        is-active: bool,
        slashed-amount: uint,
        joined-at: uint
    }
)

(define-map ValidationRequests
    { transfer-id: uint, validator-id: uint }
    {
        validation-hash: (string-ascii 128),
        submitted-height: uint,
        proof-data: (string-ascii 1024),
        signature: (string-ascii 128),
        validation-timestamp: uint,
        is-valid: bool
    }
)

(define-map ChainLiquidity
    { chain-ref: uint, token: (string-ascii 64) }
    {
        total-liquidity: uint,
        available-liquidity: uint,
        reserved-liquidity: uint,
        utilization-rate: uint, ;; percentage
        last-rebalance: uint,
        target-ratio: uint ;; target percentage of total liquidity
    }
)

(define-map BridgeOperations
    { operation-id: uint }
    {
        operation-type: (string-ascii 32), ;; "lock", "mint", "burn", "unlock"
        chain-ref: uint,
        token-address: (string-ascii 128),
        amount: uint,
        tx-hash: (string-ascii 128),
        block-number: uint,
        timestamp: uint,
        gas-used: uint,
        status: (string-ascii 16) ;; "success", "failed", "pending"
    }
)

;; Public Functions

;; Register new supported blockchain
(define-public (register-chain
    (chain-name (string-ascii 64))
    (chain-type (string-ascii 32))
    (bridge-address (string-ascii 128))
    (native-token (string-ascii 16))
    (block-time uint)
    (finality-blocks uint)
    (min-confirmations uint)
    (max-transfer-amount uint)
    (daily-transfer-limit uint)
  )
  (let (
    (new-chain-id (var-get next-bridge-id))
    (current-time (unwrap! (get-block-info? time u0) err-invalid-input))
  )
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (asserts! (> (len chain-name) u0) err-invalid-input)
    (asserts! (> block-time u0) err-invalid-input)
    (asserts! (> min-confirmations u0) err-invalid-input)
    
    (map-set SupportedChains
      { chain-key: new-chain-id }
      {
        chain-name: chain-name,
        chain-type: chain-type,
        bridge-address: bridge-address,
        native-token: native-token,
        block-time: block-time,
        finality-blocks: finality-blocks,
        min-confirmations: min-confirmations,
        max-transfer-amount: max-transfer-amount,
        daily-transfer-limit: daily-transfer-limit,
        is-active: true,
        total-locked: u0,
        total-transferred: u0,
        added-at: current-time
      }
    )
    
    (var-set next-bridge-id (+ new-chain-id u1))
    (ok new-chain-id)
  )
)

;; Create asset mapping between chains
(define-public (create-asset-mapping
    (source-chain uint)
    (source-token (string-ascii 64))
    (target-chain uint)
    (target-token (string-ascii 64))
    (decimals-adjustment int)
    (conversion-rate uint)
    (min-transfer uint)
    (max-transfer uint)
    (transfer-fee uint)
  )
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (asserts! (is-some (map-get? SupportedChains { chain-key: source-chain })) err-unsupported-chain)
    (asserts! (is-some (map-get? SupportedChains { chain-key: target-chain })) err-unsupported-chain)
    (asserts! (> conversion-rate u0) err-invalid-input)
    (asserts! (> max-transfer min-transfer) err-invalid-input)
    
    (map-set AssetMappings
      { source-chain: source-chain, source-token: source-token }
      {
        target-chain: target-chain,
        target-token: target-token,
        decimals-adjustment: decimals-adjustment,
        conversion-rate: conversion-rate,
        min-transfer: min-transfer,
        max-transfer: max-transfer,
        transfer-fee: transfer-fee,
        is-enabled: true
      }
    )
    
    (ok true)
  )
)

;; Initiate cross-chain transfer
(define-public (initiate-transfer
    (source-chain uint)
    (target-chain uint)
    (source-token (string-ascii 64))
    (amount uint)
    (recipient-address (string-ascii 128))
  )
  (let (
    (transfer-id (var-get next-transfer-id))
    (current-time (unwrap! (get-block-info? time u0) err-invalid-input))
    (current-height block-height)
    (asset-mapping (unwrap! (map-get? AssetMappings { source-chain: source-chain, source-token: source-token }) err-not-found))
    (source-chain-info (unwrap! (map-get? SupportedChains { chain-key: source-chain }) err-unsupported-chain))
    (target-chain-info (unwrap! (map-get? SupportedChains { chain-key: target-chain }) err-unsupported-chain))
    (bridge-fee (/ (* amount (var-get bridge-fee-rate)) u10000))
    (transfer-fee (get transfer-fee asset-mapping))
    (total-fee (+ bridge-fee transfer-fee))
    (net-amount (- amount total-fee))
  )
    (asserts! (not (var-get emergency-pause)) err-bridge-paused)
    (asserts! (get is-active source-chain-info) err-unsupported-chain)
    (asserts! (get is-active target-chain-info) err-unsupported-chain)
    (asserts! (get is-enabled asset-mapping) err-invalid-input)
    (asserts! (>= amount (get min-transfer asset-mapping)) err-invalid-input)
    (asserts! (<= amount (get max-transfer asset-mapping)) err-invalid-input)
    (asserts! (> (len recipient-address) u0) err-invalid-input)
    
    ;; Lock tokens (simplified - would integrate with actual token contracts)
    (try! (stx-transfer? amount tx-sender (as-contract tx-sender)))
    
    (map-set CrossChainTransfers
      { transfer-id: transfer-id }
      {
        sender: tx-sender,
        source-chain: source-chain,
        target-chain: target-chain,
        source-token: source-token,
        target-token: (get target-token asset-mapping),
        amount: net-amount,
        recipient-address: recipient-address,
        bridge-fee: bridge-fee,
        status: "pending",
        source-tx-hash: none,
        target-tx-hash: none,
        confirmations: u0,
        required-confirmations: (get min-confirmations source-chain-info),
        expiry-block: (+ current-height u1440), ;; ~24 hours at 1 min/block
        created-at: current-time,
        completed-at: none
      }
    )
    
    ;; Update chain statistics
    (map-set SupportedChains
      { chain-key: source-chain }
      (merge source-chain-info {
        total-locked: (+ (get total-locked source-chain-info) amount)
      })
    )
    
    (var-set next-transfer-id (+ transfer-id u1))
    (ok transfer-id)
  )
)

;; Register bridge validator
(define-public (register-validator
    (supported-chains (list 10 uint))
    (stake-amount uint)
  )
  (let (
    (validator-id (var-get next-validator-id))
    (current-time (unwrap! (get-block-info? time u0) err-invalid-input))
  )
    (asserts! (> stake-amount u0) err-invalid-input)
    (asserts! (> (len supported-chains) u0) err-invalid-input)
    
    ;; Transfer stake to contract
    (try! (stx-transfer? stake-amount tx-sender (as-contract tx-sender)))
    
    (map-set BridgeValidators
      { validator-id: validator-id }
      {
        validator-address: tx-sender,
        supported-chains: supported-chains,
        stake-amount: stake-amount,
        reputation-score: u75, ;; Starting reputation
        total-validations: u0,
        successful-validations: u0,
        last-activity: current-time,
        is-active: true,
        slashed-amount: u0,
        joined-at: current-time
      }
    )
    
    (var-set next-validator-id (+ validator-id u1))
    (ok validator-id)
  )
)

;; Submit validation for transfer
(define-public (submit-validation
    (transfer-id uint)
    (validator-id uint)
    (validation-hash (string-ascii 128))
    (submitted-block-height uint)
    (proof-data (string-ascii 1024))
    (signature (string-ascii 128))
  )
  (let (
    (transfer (unwrap! (map-get? CrossChainTransfers { transfer-id: transfer-id }) err-not-found))
    (validator (unwrap! (map-get? BridgeValidators { validator-id: validator-id }) err-not-found))
    (current-time (unwrap! (get-block-info? time u0) err-invalid-input))
  )
    (asserts! (is-eq tx-sender (get validator-address validator)) err-unauthorized)
    (asserts! (get is-active validator) err-unauthorized)
    (asserts! (is-eq (get status transfer) "pending") err-invalid-input)
    (asserts! (> (len validation-hash) u0) err-invalid-input)
    (asserts! (> (len proof-data) u0) err-invalid-input)
    
    ;; Check if validator supports the source chain
    (asserts! (is-some (index-of (get supported-chains validator) (get source-chain transfer))) err-unauthorized)
    
    (map-set ValidationRequests
      { transfer-id: transfer-id, validator-id: validator-id }
      {
        validation-hash: validation-hash,
        submitted-height: submitted-block-height,
        proof-data: proof-data,
        signature: signature,
        validation-timestamp: current-time,
        is-valid: true ;; Simplified - would implement proper validation logic
      }
    )
    
    ;; Update validator statistics
    (map-set BridgeValidators
      { validator-id: validator-id }
      (merge validator {
        total-validations: (+ (get total-validations validator) u1),
        successful-validations: (+ (get successful-validations validator) u1),
        last-activity: current-time
      })
    )
    
    ;; Update transfer confirmations
    (let ((new-confirmations (+ (get confirmations transfer) u1)))
      (map-set CrossChainTransfers
        { transfer-id: transfer-id }
        (merge transfer {
          confirmations: new-confirmations,
          status: (if (>= new-confirmations (get required-confirmations transfer)) "confirmed" "pending")
        })
      )
    )
    
    (ok true)
  )
)

;; Complete cross-chain transfer
(define-public (complete-transfer
    (transfer-id uint)
    (target-tx-hash (string-ascii 128))
  )
  (let (
    (transfer (unwrap! (map-get? CrossChainTransfers { transfer-id: transfer-id }) err-not-found))
    (current-time (unwrap! (get-block-info? time u0) err-invalid-input))
  )
    (asserts! (is-eq tx-sender contract-owner) err-owner-only) ;; Or authorized bridge operator
    (asserts! (is-eq (get status transfer) "confirmed") err-invalid-input)
    (asserts! (> (len target-tx-hash) u0) err-invalid-input)
    
    (map-set CrossChainTransfers
      { transfer-id: transfer-id }
      (merge transfer {
        status: "completed",
        target-tx-hash: (some target-tx-hash),
        completed-at: (some current-time)
      })
    )
    
    ;; Update target chain statistics
    (let ((target-chain-info (unwrap! (map-get? SupportedChains { chain-key: (get target-chain transfer) }) err-not-found)))
      (map-set SupportedChains
        { chain-key: (get target-chain transfer) }
        (merge target-chain-info {
          total-transferred: (+ (get total-transferred target-chain-info) (get amount transfer))
        })
      )
    )
    
    (ok true)
  )
)

;; Read-only functions

;; Get supported chain details
(define-read-only (get-chain-info (target-chain-key uint))
  (map-get? SupportedChains { chain-key: target-chain-key })
)

;; Get asset mapping details
(define-read-only (get-asset-mapping (source-chain uint) (source-token (string-ascii 64)))
  (map-get? AssetMappings { source-chain: source-chain, source-token: source-token })
)

;; Get transfer details
(define-read-only (get-transfer (transfer-id uint))
  (map-get? CrossChainTransfers { transfer-id: transfer-id })
)

;; Get validator details
(define-read-only (get-validator (validator-id uint))
  (map-get? BridgeValidators { validator-id: validator-id })
)

;; Calculate transfer fees
(define-read-only (calculate-transfer-cost
    (source-chain uint)
    (source-token (string-ascii 64))
    (amount uint)
  )
  (let (
    (asset-mapping (map-get? AssetMappings { source-chain: source-chain, source-token: source-token }))
    (bridge-fee (/ (* amount (var-get bridge-fee-rate)) u10000))
  )
    (match asset-mapping
      mapping
        {
          bridge-fee: bridge-fee,
          transfer-fee: (get transfer-fee mapping),
          total-fee: (+ bridge-fee (get transfer-fee mapping)),
          net-amount: (- amount (+ bridge-fee (get transfer-fee mapping)))
        }
      { bridge-fee: u0, transfer-fee: u0, total-fee: u0, net-amount: u0 }
    )
  )
)

;; Get bridge statistics
(define-read-only (get-bridge-stats)
  {
    total-chains: (- (var-get next-bridge-id) u1),
    total-transfers: (- (var-get next-transfer-id) u1),
    total-validators: (- (var-get next-validator-id) u1),
    bridge-fee-rate: (var-get bridge-fee-rate),
    emergency-pause: (var-get emergency-pause)
  }
)

;; Admin functions

;; Toggle emergency pause
(define-public (toggle-emergency-pause)
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (var-set emergency-pause (not (var-get emergency-pause)))
    (ok (var-get emergency-pause))
  )
)

;; Update bridge fee rate
(define-public (update-bridge-fee (new-rate uint))
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (asserts! (<= new-rate u500) err-invalid-input) ;; Max 5%
    (var-set bridge-fee-rate new-rate)
    (ok true)
  )
)

;; Update chain status
(define-public (update-chain-status (target-chain-id uint) (is-active bool))
  (let (
    (chain-info (unwrap! (map-get? SupportedChains { chain-key: target-chain-id }) err-not-found))
  )
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    
    (map-set SupportedChains
      { chain-key: target-chain-id }
      (merge chain-info { is-active: is-active })
    )
    
    (ok true)
  )
)

