package auth

import (
	"context"
	"crypto/hmac"
	"strconv"
	"time"
)

// DefaultClockSkew bounds how far a request's timestamp may drift from
// server time, in either direction, before it is rejected as
// stale/future. Must match Rails' Api::V1::Internal::BaseController::CLOCK_SKEW.
const DefaultClockSkew = 5 * time.Minute

// VerifyRequest validates the X-Internal-* signature headers against
// secret, rejecting missing headers, out-of-range timestamps, replayed
// nonces and bad signatures — in that order, mirroring
// Api::V1::Internal::BaseController#require_internal_signature! on the Rails
// side. path is the request target (r.URL.RequestURI(): escaped path plus
// query); body must be the exact bytes received on the wire.
func VerifyRequest(ctx context.Context, store NonceStore, secret, method, path, timestamp, nonce, signature string, body []byte) error {
	if timestamp == "" || nonce == "" || signature == "" {
		return ErrMissingHeaders
	}

	ts, err := strconv.ParseInt(timestamp, 10, 64)
	if err != nil {
		return ErrBadTimestamp
	}
	if absInt64(time.Now().Unix()-ts) > int64(DefaultClockSkew.Seconds()) {
		return ErrTimestampOutOfRange
	}

	claimed, err := store.Claim(ctx, nonce, DefaultClockSkew*2)
	if err != nil {
		return err
	}
	if !claimed {
		return ErrNonceReplayed
	}

	expected := computeSignature(secret, method, path, timestamp, nonce, body)
	if !hmac.Equal([]byte(signature), []byte(expected)) {
		return ErrBadSignature
	}
	return nil
}

func absInt64(n int64) int64 {
	if n < 0 {
		return -n
	}
	return n
}
