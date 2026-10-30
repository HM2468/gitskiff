package auth

import "errors"

// Errors returned by VerifyRequest. Each maps to a distinct rejection
// reason mirroring Api::V1::Internal::BaseController#require_internal_signature!
// on the Rails side.
var (
	ErrMissingHeaders      = errors.New("internalauth: missing signature headers")
	ErrBadTimestamp        = errors.New("internalauth: bad timestamp")
	ErrTimestampOutOfRange = errors.New("internalauth: timestamp out of range")
	ErrNonceReplayed       = errors.New("internalauth: nonce already used")
	ErrBadSignature        = errors.New("internalauth: bad signature")
)
