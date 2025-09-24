;; Medical Records Management Contract
;; This contract manages patient medical records and healthcare provider access on Stacks

;; Constants
(define-constant ERR-NOT-AUTHORIZED-PROVIDER (err u100))
(define-constant ERR-RECORD-NOT-FOUND (err u101))
(define-constant ERR-INVALID-CLEARANCE-LEVEL (err u102))
(define-constant ERR-RECORD-EXISTS (err u103))
(define-constant ERR-ACCESS-EXPIRED (err u104))
(define-constant ERR-INVALID-EXPIRY-TIME (err u105))
(define-constant ERR-INVALID-INPUT (err u106))
(define-constant ERR-INVALID-RECORD-ID (err u107))
(define-constant ERR-INVALID-RECORD-DATA (err u108))
(define-constant ERR-INVALID-SPECIALTY (err u109))

;; Medical clearance level constants
(define-constant CLEARANCE-NURSE "nurse")
(define-constant CLEARANCE-DOCTOR "doctor")
(define-constant CLEARANCE-SPECIALIST "specialist")
(define-constant CLEARANCE-NONE "none")

;; Medical action constants
(define-constant ACTION-REVIEW "review")
(define-constant ACTION-CREATE "create")
(define-constant ACTION-UPDATE "update")
(define-constant ACTION-ARCHIVE "archive")
(define-constant ACTION-AUTHORIZE "authorize")
(define-constant ACTION-REVOKE "revoke")
(define-constant ACTION-TRANSFER-REQ "transfer-req")

;; Data structures

;; Patient medical records
(define-map patient-records
  { patient: principal, record-id: (string-ascii 36) }
  { 
    medical-data: (string-ascii 1024),
    specialty-field: (string-ascii 64),
    is-confidential: bool,
    created-at: uint,
    last-updated: uint
  }
)

;; Healthcare provider access rights
(define-map provider-access
  { patient: principal, record-id: (string-ascii 36), provider: principal }
  {
    clearance-level: (string-ascii 10),
    access-expiry: uint,
    revocable: bool
  }
)

;; Medical access audit trail
(define-map audit-trail
  { patient: principal, record-id: (string-ascii 36), accessed-at: uint }
  {
    provider: principal,
    medical-action: (string-ascii 10)
  }
)

;; Patient healthcare preferences
(define-map healthcare-preferences
  { patient: principal }
  {
    default-clearance: (string-ascii 10),
    enable-audit: bool,
    confidential-by-default: bool
  }
)

;; Private functions

;; Validate clearance level
(define-private (is-valid-clearance-level (clearance-level (string-ascii 10)))
  (or 
    (is-eq clearance-level CLEARANCE-NURSE)
    (is-eq clearance-level CLEARANCE-DOCTOR)
    (is-eq clearance-level CLEARANCE-SPECIALIST)
    (is-eq clearance-level CLEARANCE-NONE)
  )
)

;; Validate record ID
(define-private (is-valid-record-id (record-id (string-ascii 36)))
  (> (len record-id) u0)
)

;; Check provider authorization
(define-private (has-provider-authorization (patient principal) (record-id (string-ascii 36)) (provider principal) (required-clearance (string-ascii 10)))
  (let (
    (access-data (map-get? provider-access { patient: patient, record-id: record-id, provider: provider }))
    (is-patient (is-eq patient provider))
  )
    (if is-patient
      true
      (if (is-none access-data)
        false
        (let (
          (clearance (get clearance-level (unwrap-panic access-data)))
          (expiry (get access-expiry (unwrap-panic access-data)))
          (current-height block-height)
        )
          (and
            (or (is-eq clearance CLEARANCE-SPECIALIST) (is-eq clearance required-clearance))
            (or (is-eq expiry u0) (> expiry current-height))
          )
        )
      )
    )
  )
)

;; Record medical access
(define-private (record-medical-access (patient principal) (record-id (string-ascii 36)) (provider principal) (medical-action (string-ascii 10)))
  (let (
    (preferences (default-to 
                    { default-clearance: CLEARANCE-NONE, enable-audit: true, confidential-by-default: false } 
                    (map-get? healthcare-preferences { patient: patient })))
    (should-audit (get enable-audit preferences))
  )
    (if should-audit
      (map-set audit-trail 
        { patient: patient, record-id: record-id, accessed-at: block-height }
        { provider: provider, medical-action: medical-action }
      )
      true
    )
  )
)

;; Public functions

;; Initialize healthcare preferences
(define-public (initialize-healthcare-preferences (default-clearance (string-ascii 10)) (enable-audit bool) (confidential-by-default bool))
  (let (
    (patient tx-sender)
    (existing-prefs (map-get? healthcare-preferences { patient: patient }))
  )
    (asserts! (is-valid-clearance-level default-clearance) ERR-INVALID-CLEARANCE-LEVEL)
    
    (map-set healthcare-preferences
      { patient: patient }
      { 
        default-clearance: default-clearance,
        enable-audit: enable-audit,
        confidential-by-default: confidential-by-default
      }
    )
    (ok true)
  )
)

;; Create medical record
(define-public (create-medical-record (record-id (string-ascii 36)) (medical-data (string-ascii 1024)) (specialty-field (string-ascii 64)) (is-confidential bool))
  (let (
    (patient tx-sender)
    (valid-record-id (is-valid-record-id record-id))
    (valid-data (> (len medical-data) u0))
    (valid-specialty (> (len specialty-field) u0))
  )
    (asserts! valid-record-id ERR-INVALID-RECORD-ID)
    (asserts! valid-data ERR-INVALID-RECORD-DATA)
    (asserts! valid-specialty ERR-INVALID-SPECIALTY)
    
    (let (
      (existing-record (map-get? patient-records { patient: patient, record-id: record-id }))
      (preferences (default-to 
                      { default-clearance: CLEARANCE-NONE, enable-audit: true, confidential-by-default: false } 
                      (map-get? healthcare-preferences { patient: patient })))
      (should-be-confidential (if is-confidential is-confidential (get confidential-by-default preferences)))
    )
      (if (is-some existing-record)
        (begin
          (map-set patient-records
            { patient: patient, record-id: record-id }
            { 
              medical-data: medical-data,
              specialty-field: specialty-field,
              is-confidential: should-be-confidential,
              created-at: (get created-at (unwrap-panic existing-record)),
              last-updated: block-height
            }
          )
          (record-medical-access patient record-id patient ACTION-UPDATE)
          (ok true)
        )
        (begin
          (map-set patient-records
            { patient: patient, record-id: record-id }
            { 
              medical-data: medical-data,
              specialty-field: specialty-field,
              is-confidential: should-be-confidential,
              created-at: block-height,
              last-updated: block-height
            }
          )
          (record-medical-access patient record-id patient ACTION-CREATE)
          (ok true)
        )
      )
    )
  )
)

;; Review medical record
(define-public (review-medical-record (patient principal) (record-id (string-ascii 36)))
  (let (
    (provider tx-sender)
    (valid-record-id (is-valid-record-id record-id))
  )
    (asserts! valid-record-id ERR-INVALID-RECORD-ID)
    
    (let (
      (medical-record (map-get? patient-records { patient: patient, record-id: record-id }))
    )
      (asserts! (is-some medical-record) ERR-RECORD-NOT-FOUND)
      (asserts! (has-provider-authorization patient record-id provider CLEARANCE-NURSE) ERR-NOT-AUTHORIZED-PROVIDER)
      
      (record-medical-access patient record-id provider ACTION-REVIEW)
      (ok (unwrap-panic medical-record))
    )
  )
)

;; Archive medical record
(define-public (archive-medical-record (record-id (string-ascii 36)))
  (let (
    (patient tx-sender)
    (valid-record-id (is-valid-record-id record-id))
  )
    (asserts! valid-record-id ERR-INVALID-RECORD-ID)
    
    (let (
      (medical-record (map-get? patient-records { patient: patient, record-id: record-id }))
    )
      (asserts! (is-some medical-record) ERR-RECORD-NOT-FOUND)
      
      (map-delete patient-records { patient: patient, record-id: record-id })
      (record-medical-access patient record-id patient ACTION-ARCHIVE)
      (ok true)
    )
  )
)

;; Authorize provider access
(define-public (authorize-provider-access (record-id (string-ascii 36)) (provider principal) (clearance-level (string-ascii 10)) (access-expiry uint) (revocable bool))
  (let (
    (patient tx-sender)
    (valid-record-id (is-valid-record-id record-id))
    (valid-clearance (is-valid-clearance-level clearance-level))
    (current-height block-height)
  )
    (asserts! valid-record-id ERR-INVALID-RECORD-ID)
    (asserts! valid-clearance ERR-INVALID-CLEARANCE-LEVEL)
    (asserts! (or (is-eq access-expiry u0) (> access-expiry current-height)) ERR-INVALID-EXPIRY-TIME)
    
    (let (
      (medical-record (map-get? patient-records { patient: patient, record-id: record-id }))
    )
      (asserts! (is-some medical-record) ERR-RECORD-NOT-FOUND)
      
      (map-set provider-access
        { patient: patient, record-id: record-id, provider: provider }
        {
          clearance-level: clearance-level,
          access-expiry: access-expiry,
          revocable: revocable
        }
      )
      
      (record-medical-access patient record-id patient ACTION-AUTHORIZE)
      (ok true)
    )
  )
)

;; Revoke provider access
(define-public (revoke-provider-access (record-id (string-ascii 36)) (provider principal))
  (let (
    (patient tx-sender)
    (valid-record-id (is-valid-record-id record-id))
  )
    (asserts! valid-record-id ERR-INVALID-RECORD-ID)
    
    (let (
      (access-data (map-get? provider-access { patient: patient, record-id: record-id, provider: provider }))
    )
      (asserts! (is-some access-data) ERR-RECORD-NOT-FOUND)
      (asserts! (get revocable (unwrap-panic access-data)) ERR-NOT-AUTHORIZED-PROVIDER)
      
      (map-delete provider-access { patient: patient, record-id: record-id, provider: provider })
      (record-medical-access patient record-id patient ACTION-REVOKE)
      (ok true)
    )
  )
)

;; Check provider clearance status
(define-public (check-provider-clearance (patient principal) (record-id (string-ascii 36)) (provider principal))
  (let (
    (caller tx-sender)
    (valid-record-id (is-valid-record-id record-id))
  )
    (asserts! valid-record-id ERR-INVALID-RECORD-ID)
    
    (let (
      (access-data (map-get? provider-access { patient: patient, record-id: record-id, provider: provider }))
    )
      (asserts! (or (is-eq caller patient) (is-eq caller provider)) ERR-NOT-AUTHORIZED-PROVIDER)
      
      (ok (if (is-some access-data)
           (let (
             (access (unwrap-panic access-data))
             (current-height block-height)
             (expiry (get access-expiry access))
             (is-expired (and (> expiry u0) (>= current-height expiry)))
           )
             (if is-expired
               { has-clearance: false, clearance-info: access }
               { has-clearance: true, clearance-info: access }
             )
           )
           { has-clearance: false, clearance-info: 
             {
               clearance-level: CLEARANCE-NONE,
               access-expiry: u0,
               revocable: false
             }
           }
         ))
    )
  )
)

;; Get audit trail
(define-public (get-audit-trail (record-id (string-ascii 36)) (start-block uint) (end-block uint))
  (let (
    (patient tx-sender)
    (valid-record-id (is-valid-record-id record-id))
    (valid-range (>= end-block start-block))
  )
    (asserts! valid-record-id ERR-INVALID-RECORD-ID)
    (asserts! valid-range ERR-INVALID-EXPIRY-TIME)
    
    (let (
      (medical-record (map-get? patient-records { patient: patient, record-id: record-id }))
    )
      (asserts! (is-some medical-record) ERR-NOT-AUTHORIZED-PROVIDER)
      (ok { patient: patient, record-id: record-id, start-block: start-block, end-block: end-block })
    )
  )
)

;; Get healthcare preferences
(define-public (get-healthcare-preferences)
  (let (
    (patient tx-sender)
    (preferences (map-get? healthcare-preferences { patient: patient }))
  )
    (if (is-some preferences)
      (ok (unwrap-panic preferences))
      (ok { default-clearance: CLEARANCE-NONE, enable-audit: true, confidential-by-default: false })
    )
  )
)
